#include "adb.h"

#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <chrono>

#include <openssl/aead.h>
#include <openssl/base64.h>
#include <openssl/bn.h>
#include <openssl/curve25519.h>
#include <openssl/digest.h>
#include <openssl/err.h>
#include <openssl/evp.h>
#include <openssl/hkdf.h>
#include <openssl/mem.h>
#include <openssl/pem.h>
#include <openssl/rsa.h>
#include <openssl/ssl.h>
#include <openssl/x509.h>

namespace idd {

static int64_t nowMs() {
    using namespace std::chrono;
    return duration_cast<milliseconds>(steady_clock::now().time_since_epoch()).count();
}

static std::string sslError() {
    char b[160] = "TLS";
    if (uint32_t e = ERR_get_error()) ERR_error_string_n(e, b, sizeof b);
    ERR_clear_error();
    return b;
}

std::string shellQuote(const std::string &s) {
    std::string o = "'";
    for (char c : s) o += c == '\'' ? std::string("'\\''") : std::string(1, c);
    return o + "'";
}

// ---------------------------------------------------------------- AdbKey

std::shared_ptr<AdbKey> AdbKey::loadOrCreate(const std::string &path) {
    auto k = std::shared_ptr<AdbKey>(new AdbKey);
    if (FILE *f = fopen(path.c_str(), "r")) {
        k->pkey_ = PEM_read_PrivateKey(f, nullptr, nullptr, nullptr);
        fclose(f);
        if (k->pkey_) return k;
    }
    bssl::UniquePtr<BIGNUM> e(BN_new());
    bssl::UniquePtr<RSA> rsa(RSA_new());
    if (!BN_set_word(e.get(), RSA_F4) || !RSA_generate_key_ex(rsa.get(), 2048, e.get(), nullptr))
        throw Error(Err::Protocol, "Gagal membuat kunci RSA");
    k->pkey_ = EVP_PKEY_new();
    EVP_PKEY_set1_RSA(k->pkey_, rsa.get());
    int fd = ::open(path.c_str(), O_WRONLY | O_CREAT | O_TRUNC, 0600);
    FILE *f = fd < 0 ? nullptr : fdopen(fd, "w");
    bool ok = f && PEM_write_PKCS8PrivateKey(f, k->pkey_, nullptr, nullptr, 0, nullptr, nullptr);
    if (f) ok = fclose(f) == 0 && ok;
    if (!ok) throw Error(Err::Protocol, "Gagal menyimpan kunci");
    return k;
}

AdbKey::~AdbKey() { EVP_PKEY_free(pkey_); }

std::string AdbKey::signToken(const std::string &token) const {
    if (token.size() != SHA_DIGEST_LENGTH) throw Error(Err::Protocol, "Token ADB tidak valid");
    RSA *rsa = EVP_PKEY_get0_RSA(pkey_);
    std::string sig(RSA_size(rsa), 0);
    unsigned len = 0;
    if (!RSA_sign(NID_sha1, (const uint8_t *)token.data(), token.size(), (uint8_t *)&sig[0], &len, rsa))
        throw Error(Err::Protocol, "Gagal menandatangani token");
    sig.resize(len);
    return sig;
}

std::string AdbKey::publicKey() const {
    // struct RSAPublicKey milik Android (mincrypt): little-endian, dengan konstanta Montgomery.
    constexpr size_t N = 256;
    const RSA *rsa = EVP_PKEY_get0_RSA(pkey_);
    const BIGNUM *n = RSA_get0_n(rsa);
    bssl::UniquePtr<BN_CTX> ctx(BN_CTX_new());
    bssl::UniquePtr<BIGNUM> r32(BN_new()), rr(BN_new()), n0(BN_new());
    BN_set_bit(r32.get(), 32);
    BN_mod(n0.get(), n, r32.get(), ctx.get());
    BN_mod_inverse(n0.get(), n0.get(), r32.get(), ctx.get());
    BN_sub(n0.get(), r32.get(), n0.get());
    BN_set_bit(rr.get(), N * 8);
    BN_mod_sqr(rr.get(), rr.get(), n, ctx.get());

    std::string raw;
    auto put32 = [&](uint32_t v) { for (int i = 0; i < 4; i++) raw += char(v >> (8 * i)); };
    auto putBn = [&](const BIGNUM *b) {
        uint8_t t[N];
        BN_bn2le_padded(t, N, b);
        raw.append((char *)t, N);
    };
    put32(N / 4);
    put32((uint32_t)BN_get_word(n0.get()));
    putBn(n);
    putBn(rr.get());
    put32((uint32_t)BN_get_word(RSA_get0_e(rsa)));

    std::string b64(raw.size() * 4 / 3 + 8, 0);
    b64.resize(EVP_EncodeBlock((uint8_t *)&b64[0], (const uint8_t *)raw.data(), raw.size()));
    return b64 + " iDeDroid@iPhone";
}

void AdbKey::useOn(SSL *ssl) const {
    bssl::UniquePtr<X509> x(X509_new());
    X509_set_version(x.get(), 2);
    ASN1_INTEGER_set(X509_get_serialNumber(x.get()), 1);
    X509_gmtime_adj(X509_getm_notBefore(x.get()), -86400);
    X509_gmtime_adj(X509_getm_notAfter(x.get()), 10L * 365 * 86400);
    X509_set_pubkey(x.get(), pkey_);
    X509_NAME *name = X509_get_subject_name(x.get());
    X509_NAME_add_entry_by_txt(name, "C", MBSTRING_ASC, (const uint8_t *)"US", -1, -1, 0);
    X509_NAME_add_entry_by_txt(name, "O", MBSTRING_ASC, (const uint8_t *)"Android", -1, -1, 0);
    X509_NAME_add_entry_by_txt(name, "CN", MBSTRING_ASC, (const uint8_t *)"Adb", -1, -1, 0);
    X509_set_issuer_name(x.get(), name);
    if (!X509_sign(x.get(), pkey_, EVP_sha256()) || !SSL_use_certificate(ssl, x.get()) || !SSL_use_PrivateKey(ssl, pkey_))
        throw Error(Err::Protocol, "Gagal membuat sertifikat: " + sslError());
}

// ---------------------------------------------------------------- Channel

static void setOpt(int fd, int level, int name, int v) { setsockopt(fd, level, name, &v, sizeof v); }

Channel::Channel(const std::string &host, int port, int timeoutMs, CancelFlag cancel) : cancel_(std::move(cancel)) {
    addrinfo hints{}, *res = nullptr;
    hints.ai_socktype = SOCK_STREAM;
    if (getaddrinfo(host.c_str(), std::to_string(port).c_str(), &hints, &res) || !res)
        throw Error(Err::Network, "Alamat tidak ditemukan: " + host);
    std::unique_ptr<addrinfo, void (*)(addrinfo *)> guard(res, freeaddrinfo);
    int64_t deadline = nowMs() + timeoutMs;
    int lastErr = 0;
    bool timedOut = false;
    for (addrinfo *a = res; a; a = a->ai_next) {
        fd_ = socket(a->ai_family, SOCK_STREAM, 0);
        if (fd_ < 0) { lastErr = errno; continue; }
        fcntl(fd_, F_SETFL, fcntl(fd_, F_GETFL) | O_NONBLOCK);
        fcntl(fd_, F_SETFD, FD_CLOEXEC);
        setOpt(fd_, IPPROTO_TCP, TCP_NODELAY, 1);
        setOpt(fd_, SOL_SOCKET, SO_KEEPALIVE, 1);
#ifdef __APPLE__
        setOpt(fd_, SOL_SOCKET, SO_NOSIGPIPE, 1);
        setOpt(fd_, IPPROTO_TCP, TCP_KEEPALIVE, 5);
#else
        setOpt(fd_, IPPROTO_TCP, TCP_KEEPIDLE, 5);
#endif
        setOpt(fd_, IPPROTO_TCP, TCP_KEEPINTVL, 3);
        setOpt(fd_, IPPROTO_TCP, TCP_KEEPCNT, 3);
        try {
            if (::connect(fd_, a->ai_addr, a->ai_addrlen) == 0) return;
            if (errno == EINPROGRESS) {
                wait(POLLOUT, deadline);
                int e = 0;
                socklen_t l = sizeof e;
                getsockopt(fd_, SOL_SOCKET, SO_ERROR, &e, &l);
                if (!e) return;
                lastErr = e;
            } else {
                lastErr = errno;
            }
        } catch (Error &e) {
            if (e.kind == Err::Cancelled) { ::close(fd_); fd_ = -1; throw; }
            timedOut = true;
        }
        ::close(fd_);
        fd_ = -1;
    }
    if (timedOut) throw Error(Err::Timeout, "Tidak ada jawaban dari " + host + ":" + std::to_string(port));
    throw Error(Err::Network, "Tidak bisa terhubung ke " + host + ":" + std::to_string(port) + " (" + strerror(lastErr) + ")");
}

Channel::~Channel() {
    if (ssl_) SSL_free(ssl_);
    if (fd_ >= 0) ::close(fd_);
}

void Channel::shutdown() {
    dead_ = true;
    if (fd_ >= 0) ::shutdown(fd_, SHUT_RDWR);
}

void Channel::wait(short events, int64_t deadline) {
    for (;;) {
        if (cancel_ && *cancel_) throw Error(Err::Cancelled, "Dibatalkan");
        if (dead_) throw Error(Err::Closed, "Koneksi ditutup");
        int64_t left = deadline < 0 ? 500 : deadline - nowMs();
        if (left <= 0) throw Error(Err::Timeout, "Android tidak menjawab");
        pollfd p{fd_, events, 0};
        int r = poll(&p, 1, (int)std::min<int64_t>(left, cancel_ ? 100 : 500));
        if (r > 0) return;  // termasuk POLLERR/POLLHUP: read/write berikutnya yang melaporkan
        if (r < 0 && errno != EINTR) throw Error(Err::Network, strerror(errno));
    }
}

void Channel::read(void *out, size_t n, int timeoutMs) {
    auto *p = (uint8_t *)out;
    int64_t deadline = timeoutMs < 0 ? -1 : nowMs() + timeoutMs;
    while (n) {
        ssize_t r;
        short want = POLLIN;
        if (ssl_) {
            std::lock_guard<std::mutex> l(sslMu_);
            r = SSL_read(ssl_, p, (int)std::min<size_t>(n, 1 << 20));
            if (r <= 0) {
                int e = SSL_get_error(ssl_, (int)r);
                if (e == SSL_ERROR_WANT_READ) r = -2;
                else if (e == SSL_ERROR_WANT_WRITE) r = -2, want = POLLOUT;
                // TLS 1.3: penolakan sertifikat klien baru terlihat di read pertama setelah handshake.
                else if (e == SSL_ERROR_SSL) throw Error(Err::NotPaired, "Android menolak kunci iPhone ini. Pasangkan ulang. (" + sslError() + ")");
                else throw Error(Err::Closed, "Koneksi terputus");
            }
        } else {
            r = ::recv(fd_, p, n, 0);
            if (r < 0 && (errno == EAGAIN || errno == EINTR)) r = -2;
            else if (r <= 0) throw Error(Err::Closed, "Koneksi terputus");
        }
        if (r == -2) { wait(want, deadline); continue; }
        p += r;
        n -= r;
    }
}

void Channel::write(const void *buf, size_t n) {
    auto *p = (const uint8_t *)buf;
    std::lock_guard<std::mutex> w(writeMu_);
    int64_t deadline = nowMs() + 15000;
    while (n) {
        ssize_t r;
        short want = POLLOUT;
        if (ssl_) {
            std::lock_guard<std::mutex> l(sslMu_);
            r = SSL_write(ssl_, p, (int)std::min<size_t>(n, 1 << 20));
            if (r <= 0) {
                int e = SSL_get_error(ssl_, (int)r);
                if (e == SSL_ERROR_WANT_WRITE) r = -2;
                else if (e == SSL_ERROR_WANT_READ) r = -2, want = POLLIN;
                else { ERR_clear_error(); throw Error(Err::Closed, "Koneksi terputus"); }
            }
        } else {
#ifdef __APPLE__
            r = ::send(fd_, p, n, 0);
#else
            r = ::send(fd_, p, n, MSG_NOSIGNAL);
#endif
            if (r < 0 && (errno == EAGAIN || errno == EINTR)) r = -2;
            else if (r <= 0) throw Error(Err::Closed, "Koneksi terputus");
        }
        if (r == -2) { wait(want, deadline); continue; }
        p += r;
        n -= r;
        deadline = nowMs() + 15000;
    }
}

void Channel::startTls(const AdbKey &key, int timeoutMs) {
    static SSL_CTX *ctx = [] {
        SSL_CTX *c = SSL_CTX_new(TLS_method());
        SSL_CTX_set_min_proto_version(c, TLS1_3_VERSION);
        SSL_CTX_set_max_proto_version(c, TLS1_3_VERSION);
        // Sertifikat adbd dibuat sendiri dan tidak punya CA; `adb` resmi juga menerimanya apa adanya.
        // Saat pairing, keasliannya dijamin oleh SPAKE2 yang mengikat kode ke sesi TLS.
        SSL_CTX_set_custom_verify(c, SSL_VERIFY_PEER, [](SSL *, uint8_t *) { return ssl_verify_ok; });
        SSL_CTX_set_mode(c, SSL_MODE_ENABLE_PARTIAL_WRITE | SSL_MODE_ACCEPT_MOVING_WRITE_BUFFER);
        return c;
    }();
    ssl_ = SSL_new(ctx);
    key.useOn(ssl_);
    SSL_set_fd(ssl_, fd_);
    int64_t deadline = nowMs() + timeoutMs;
    for (;;) {
        int r = SSL_connect(ssl_);
        if (r == 1) return;
        int e = SSL_get_error(ssl_, r);
        if (e == SSL_ERROR_WANT_READ) wait(POLLIN, deadline);
        else if (e == SSL_ERROR_WANT_WRITE) wait(POLLOUT, deadline);
        else throw Error(e == SSL_ERROR_SSL ? Err::Network : Err::Closed, "Handshake TLS gagal: " + sslError());
    }
}

std::string Channel::exportKey(const char *label, size_t labelLen, size_t outLen) {
    std::string out(outLen, 0);
    if (!SSL_export_keying_material(ssl_, (uint8_t *)&out[0], outLen, label, labelLen, nullptr, 0, 0))
        throw Error(Err::Protocol, "Ekspor kunci TLS gagal");
    return out;
}

// ---------------------------------------------------------------- Pairing

namespace {
class PairCipher {
public:
    explicit PairCipher(const std::string &secret) {
        static const char info[] = "adb pairing_auth aes-128-gcm key";
        uint8_t key[16];
        HKDF(key, sizeof key, EVP_sha256(), (const uint8_t *)secret.data(), secret.size(), nullptr, 0,
             (const uint8_t *)info, sizeof info - 1);
        EVP_AEAD_CTX_init(ctx_.get(), EVP_aead_aes_128_gcm(), key, sizeof key, EVP_AEAD_DEFAULT_TAG_LENGTH, nullptr);
    }
    std::string seal(const std::string &in) {
        std::string out(in.size() + 16, 0);
        size_t n = 0;
        auto nc = nonce(enc_++);
        if (!EVP_AEAD_CTX_seal(ctx_.get(), (uint8_t *)&out[0], &n, out.size(), nc.data(), nc.size(),
                               (const uint8_t *)in.data(), in.size(), nullptr, 0))
            throw Error(Err::Protocol, "Enkripsi pairing gagal");
        out.resize(n);
        return out;
    }
    std::string unseal(const std::string &in) {
        std::string out(in.size(), 0);
        size_t n = 0;
        auto nc = nonce(dec_++);
        if (!EVP_AEAD_CTX_open(ctx_.get(), (uint8_t *)&out[0], &n, out.size(), nc.data(), nc.size(),
                               (const uint8_t *)in.data(), in.size(), nullptr, 0))
            throw Error(Err::WrongCode, "Kode pairing salah");
        out.resize(n);
        return out;
    }
private:
    static std::vector<uint8_t> nonce(uint64_t c) {
        std::vector<uint8_t> v(12, 0);
        for (int i = 0; i < 8; i++) v[i] = uint8_t(c >> (8 * i));
        return v;
    }
    bssl::ScopedEVP_AEAD_CTX ctx_;
    uint64_t enc_ = 0, dec_ = 0;
};

enum { kSpake2Msg = 0, kPeerInfo = 1 };

void sendPairPacket(Channel &c, int type, const std::string &d) {
    uint32_t n = htonl((uint32_t)d.size());
    std::string p{char(1), char(type)};
    p.append((char *)&n, 4);
    c.write((p + d).data(), 6 + d.size());
}

std::string recvPairPacket(Channel &c, int type) {
    uint8_t h[6];
    c.read(h, 6, 10000);
    uint32_t n;
    memcpy(&n, h + 2, 4);
    n = ntohl(n);
    if (h[0] != 1 || h[1] != type || n == 0 || n > 16384) throw Error(Err::Protocol, "Balasan pairing tidak dikenal");
    std::string d(n, 0);
    c.read(&d[0], n, 10000);
    return d;
}
}  // namespace

void pair(const std::string &host, int port, const std::string &code, const AdbKey &key, CancelFlag cancel) {
    Channel c(host, port, 8000, std::move(cancel));
    c.startTls(key, 8000);

    static const char label[] = "adb-label", me[] = "adb pair client", them[] = "adb pair server";
    // sizeof memang menyertakan NUL penutup: begitu pula di AOSP.
    std::string password = code + c.exportKey(label, sizeof label, 64);
    bssl::UniquePtr<SPAKE2_CTX> spake(SPAKE2_CTX_new(spake2_role_alice, (const uint8_t *)me, sizeof me,
                                                     (const uint8_t *)them, sizeof them));
    std::string msg(SPAKE2_MAX_MSG_SIZE, 0);
    size_t n = 0;
    if (!SPAKE2_generate_msg(spake.get(), (uint8_t *)&msg[0], &n, msg.size(), (const uint8_t *)password.data(), password.size()))
        throw Error(Err::Protocol, "SPAKE2 gagal");
    msg.resize(n);
    sendPairPacket(c, kSpake2Msg, msg);
    std::string peer = recvPairPacket(c, kSpake2Msg);
    std::string secret(SPAKE2_MAX_KEY_SIZE, 0);
    if (!SPAKE2_process_msg(spake.get(), (uint8_t *)&secret[0], &n, secret.size(), (const uint8_t *)peer.data(), peer.size()))
        throw Error(Err::WrongCode, "Kode pairing salah");
    secret.resize(n);

    PairCipher cipher(secret);
    std::string info(8192, 0);  // PeerInfo: 1 byte tipe (0 = kunci publik RSA) + data
    std::string pub = key.publicKey();
    memcpy(&info[1], pub.data(), pub.size());
    sendPairPacket(c, kPeerInfo, cipher.seal(info));
    std::string reply;
    try {
        reply = recvPairPacket(c, kPeerInfo);
    } catch (Error &e) {
        // Dengan kode yang salah, Android memutus koneksi begitu gagal mendekripsi.
        if (e.kind == Err::Closed || e.kind == Err::NotPaired) throw Error(Err::WrongCode, "Kode pairing salah");
        throw;
    }
    if (cipher.unseal(reply).size() != 8192) throw Error(Err::Protocol, "PeerInfo tidak valid");
}

// ---------------------------------------------------------------- AdbConnection

enum : uint32_t {
    A_CNXN = 0x4e584e43, A_AUTH = 0x48545541, A_OPEN = 0x4e45504f, A_OKAY = 0x59414b4f,
    A_CLSE = 0x45534c43, A_WRTE = 0x45545257, A_STLS = 0x534c5453,
};
static constexpr uint32_t kVersion = 0x01000001, kMaxData = 1 << 20;
static constexpr size_t kHighWater = 4 << 20;

static void putLe(std::string &s, uint32_t v) { for (int i = 0; i < 4; i++) s += char(v >> (8 * i)); }
static uint32_t getLe(const uint8_t *p) { return p[0] | p[1] << 8 | p[2] << 16 | (uint32_t)p[3] << 24; }

void AdbConnection::send(uint32_t cmd, uint32_t a0, uint32_t a1, const std::string &data) {
    uint32_t sum = 0;
    for (uint8_t b : data) sum += b;
    std::string p;
    p.reserve(24 + data.size());
    putLe(p, cmd); putLe(p, a0); putLe(p, a1);
    putLe(p, (uint32_t)data.size()); putLe(p, sum); putLe(p, ~cmd);
    p += data;
    ch_->write(p.data(), p.size());
}

AdbConnection::Packet AdbConnection::recv(int timeoutMs) {
    uint8_t h[24];
    ch_->read(h, 24, timeoutMs);
    Packet p{getLe(h), getLe(h + 4), getLe(h + 8), {}};
    uint32_t n = getLe(h + 12);
    if (getLe(h + 20) != ~p.cmd || n > kMaxData) throw Error(Err::Protocol, "Ini bukan port ADB");
    p.data.resize(n);
    if (n) ch_->read(&p.data[0], n, timeoutMs < 0 ? 30000 : timeoutMs);
    return p;
}

std::shared_ptr<AdbConnection> AdbConnection::connect(const std::string &host, int port, std::shared_ptr<AdbKey> key, Options opt) {
    // adbd memutus koneksi baru yang datang saat sesi sebelumnya masih dibereskan (mis. app baru kembali dari
    // latar belakang). Itu terlihat sebagai koneksi yang ditutup di tengah handshake; coba lagi sebentar kemudian.
    for (int attempt = 0;; attempt++) {
        try {
            return connectOnce(host, port, key, opt);
        } catch (Error &e) {
            if (e.kind != Err::Closed || attempt == 3) throw;
        }
        for (int i = 0; i < 3 << attempt; i++) {
            if (opt.cancel && *opt.cancel) throw Error(Err::Cancelled, "Dibatalkan");
            std::this_thread::sleep_for(std::chrono::milliseconds(100));
        }
    }
}

std::shared_ptr<AdbConnection> AdbConnection::connectOnce(const std::string &host, int port, std::shared_ptr<AdbKey> key, const Options &opt) {
    auto c = std::shared_ptr<AdbConnection>(new AdbConnection);
    c->ch_.reset(new Channel(host, port, opt.timeoutMs, opt.cancel));
    c->send(A_CNXN, kVersion, kMaxData, "host::features=shell_v2,cmd,stat_v2,ls_v2,fixed_push_mkdir");
    bool signedOnce = false;
    int timeout = opt.timeoutMs;
    for (;;) {
        Packet p;
        try {
            p = c->recv(timeout);
        } catch (Error &e) {
            if (e.kind == Err::Timeout && timeout != opt.timeoutMs)
                throw Error(Err::Rejected, "Izin belum diberikan di layar Android");
            throw;
        }
        if (p.cmd == A_STLS && !c->tls_) {
            c->send(A_STLS, 0x01000000, 0);
            c->ch_->startTls(*key, opt.timeoutMs);
            c->tls_ = true;
        } else if (p.cmd == A_AUTH && p.a0 == 1) {
            if (!signedOnce) {
                signedOnce = true;
                c->send(A_AUTH, 2, 0, key->signToken(p.data));
            } else {
                c->send(A_AUTH, 3, 0, key->publicKey() + std::string(1, '\0'));
                timeout = opt.approvalTimeoutMs;
                if (opt.onNeedsApproval) opt.onNeedsApproval();
            }
        } else if (p.cmd == A_CNXN) {
            c->maxData_ = std::min(p.a1, kMaxData);
            size_t i = p.data.find("::");
            if (p.data.compare(0, 6, "device") || i == std::string::npos)
                throw Error(Err::Protocol, "Android belum siap (" + p.data.substr(0, i) + ")");
            for (i += 2; i < p.data.size();) {
                size_t j = std::min(p.data.find(';', i), p.data.size()), eq = p.data.find('=', i);
                if (eq < j) c->props_[p.data.substr(i, eq - i)] = p.data.substr(eq + 1, j - eq - 1);
                i = j + 1;
            }
            break;
        } else {
            throw Error(Err::Protocol, "Balasan ADB tidak dikenal");
        }
    }
    // Thread memegang pointer mentah; close()/destruktor selalu menunggu thread ini selesai.
    c->reader_ = std::thread([raw = c.get()] { raw->loop(); });
    return c;
}

AdbConnection::~AdbConnection() {
    close();
    if (reader_.joinable()) reader_.join();
}

void AdbConnection::close() {
    closed_ = true;
    if (ch_) ch_->shutdown();
}

std::string AdbConnection::prop(const std::string &name) const {
    auto i = props_.find(name);
    return i == props_.end() ? "" : i->second;
}

void AdbConnection::loop() {
    try {
        for (;;) {
            Packet p = recv(-1);
            std::shared_ptr<AdbStream> s;
            {
                std::lock_guard<std::mutex> l(mu_);
                auto i = streams_.find(p.a1);
                if (i != streams_.end()) s = i->second;
                if (p.cmd == A_CLSE && s) streams_.erase(i);
            }
            if (!s) {
                if (p.cmd == A_WRTE) send(A_CLSE, 0, p.a0);
                continue;
            }
            bool ack = false;
            {
                std::lock_guard<std::mutex> l(s->mu_);
                if (p.cmd == A_OKAY) {
                    s->remote_ = p.a0;
                    s->open_ = s->canWrite_ = true;
                } else if (p.cmd == A_CLSE) {
                    s->closed_ = true;
                } else if (p.cmd == A_WRTE) {
                    // Lawan bicara wajib menunggu OKAY; tanpa batas ini perangkat jahat bisa menghabiskan memori iPhone.
                    if (s->ackPending_) throw Error(Err::Protocol, "Android melanggar kendali alir ADB");
                    s->buf_ += p.data;
                    // OKAY segera supaya latensi rendah; ditahan hanya bila pembaca tertinggal jauh.
                    ack = s->buf_.size() - s->pos_ < kHighWater;
                    s->ackPending_ = !ack;
                }
                s->cv_.notify_all();
            }
            if (ack) send(A_OKAY, p.a1, p.a0);
        }
    } catch (std::exception &) {
    }
    closed_ = true;
    std::lock_guard<std::mutex> l(mu_);
    for (auto &e : streams_) {
        std::lock_guard<std::mutex> sl(e.second->mu_);
        e.second->closed_ = true;
        e.second->cv_.notify_all();
    }
    streams_.clear();
}

std::shared_ptr<AdbStream> AdbConnection::open(const std::string &service, int timeoutMs) {
    auto s = std::make_shared<AdbStream>();
    s->conn_ = shared_from_this();
    {
        std::lock_guard<std::mutex> l(mu_);
        if (closed_) throw Error(Err::Closed, "Koneksi terputus");
        s->local_ = nextId_++;
        streams_[s->local_] = s;
    }
    send(A_OPEN, s->local_, 0, service + std::string(1, '\0'));
    std::unique_lock<std::mutex> l(s->mu_);
    bool ok = s->cv_.wait_for(l, std::chrono::milliseconds(timeoutMs), [&] { return s->open_ || s->closed_; });
    if (s->open_) return s;
    l.unlock();
    {
        std::lock_guard<std::mutex> m(mu_);
        streams_.erase(s->local_);
    }
    if (closed_) throw Error(Err::Closed, "Koneksi terputus");
    throw Error(ok ? Err::Rejected : Err::Timeout, "Layanan tidak bisa dibuka: " + service.substr(0, 40));
}

std::string AdbConnection::shell(const std::string &cmd, int timeoutMs) {
    return open("shell:" + cmd)->readAll(timeoutMs);
}

void AdbConnection::push(const std::string &data, const std::string &remotePath) {
    auto s = open("sync:");
    std::string head = remotePath + ",33188", out = "SEND";  // 0100644
    putLe(out, (uint32_t)head.size());
    out += head;
    for (size_t i = 0; i < data.size(); i += 65536) {
        size_t n = std::min<size_t>(65536, data.size() - i);
        out += "DATA";
        putLe(out, (uint32_t)n);
        out.append(data, i, n);
    }
    out += "DONE";
    putLe(out, (uint32_t)time(nullptr));
    s->write(out.data(), out.size());
    uint8_t r[8];
    if (!s->readFully(r, 8)) throw Error(Err::Closed, "Pengiriman file terputus");
    if (memcmp(r, "OKAY", 4)) {
        std::string m(std::min<uint32_t>(getLe(r + 4), 1024), 0);
        s->readFully(&m[0], m.size());
        throw Error(Err::Rejected, "Gagal mengirim file: " + m);
    }
    s->write("QUIT\0\0\0\0", 8);
    s->close();
}

// ---------------------------------------------------------------- AdbStream

size_t AdbStream::read(void *out, size_t max) {
    std::unique_lock<std::mutex> l(mu_);
    cv_.wait(l, [&] { return pos_ < buf_.size() || closed_; });
    size_t n = std::min(max, buf_.size() - pos_);
    memcpy(out, buf_.data() + pos_, n);
    pos_ += n;
    if (pos_ == buf_.size()) { buf_.clear(); pos_ = 0; }
    else if (pos_ > (1 << 20)) { buf_.erase(0, pos_); pos_ = 0; }
    bool ack = ackPending_ && !closed_ && buf_.size() - pos_ < kHighWater / 2;
    if (ack) ackPending_ = false;
    l.unlock();
    if (ack)
        if (auto c = conn_.lock()) try { c->send(A_OKAY, local_, remote_); } catch (Error &) {}
    return n;
}

bool AdbStream::readFully(void *out, size_t n) {
    auto *p = (char *)out;
    while (n) {
        size_t r = read(p, n);
        if (!r) return false;
        p += r;
        n -= r;
    }
    return true;
}

void AdbStream::write(const void *buf, size_t n) {
    auto *p = (const char *)buf;
    while (n) {
        auto c = conn_.lock();
        if (!c) throw Error(Err::Closed, "Koneksi terputus");
        {
            std::unique_lock<std::mutex> l(mu_);
            cv_.wait(l, [&] { return canWrite_ || closed_; });
            if (closed_) throw Error(Err::Closed, "Stream tertutup");
            canWrite_ = false;
        }
        size_t k = std::min<size_t>(n, c->maxData_);
        c->send(A_WRTE, local_, remote_, std::string(p, k));
        p += k;
        n -= k;
    }
}

std::string AdbStream::readAll(int timeoutMs, size_t limit) {
    std::unique_lock<std::mutex> l(mu_);
    bool done = cv_.wait_for(l, std::chrono::milliseconds(timeoutMs), [&] { return closed_ || buf_.size() > limit; });
    std::string r = buf_.substr(pos_);
    l.unlock();
    if (!done) { close(); throw Error(Err::Timeout, "Perintah terlalu lama"); }
    close();
    return r;
}

void AdbStream::close() {
    {
        std::lock_guard<std::mutex> l(mu_);
        if (closed_) return;
        closed_ = true;
        cv_.notify_all();
    }
    if (auto c = conn_.lock()) {
        { std::lock_guard<std::mutex> l(c->mu_); c->streams_.erase(local_); }
        try { c->send(A_CLSE, local_, remote_); } catch (Error &) {}
    }
}

}  // namespace idd
