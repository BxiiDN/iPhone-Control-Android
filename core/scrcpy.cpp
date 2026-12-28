#include "scrcpy.h"

#include <string.h>

#include <algorithm>
#include <chrono>
#include <random>
#include <sstream>

namespace idd {

static const char kVersion[] = "5.2";
static const char kRemoteJar[] = "/data/local/tmp/idedroid-server.jar";

static void be16(std::string &s, uint32_t v) { s += char(v >> 8); s += char(v); }
static void be32(std::string &s, uint32_t v) { be16(s, v >> 16); be16(s, v & 0xffff); }
static void be64(std::string &s, uint64_t v) { be32(s, uint32_t(v >> 32)); be32(s, uint32_t(v)); }
static uint32_t rd32(const uint8_t *p) { return (uint32_t)p[0] << 24 | p[1] << 16 | p[2] << 8 | p[3]; }

static std::string serverCmd(const std::string &args) {
    return std::string("CLASSPATH=") + kRemoteJar + " app_process / com.genymobile.scrcpy.Server " + kVersion + " " + args;
}

ScrcpySession::ScrcpySession(std::shared_ptr<AdbConnection> c, ScrcpyConfig cfg, ScrcpyCallbacks cb)
    : conn_(std::move(c)), cfg_(cfg), cb_(std::move(cb)) {}

ScrcpySession::~ScrcpySession() { stop(); }

std::shared_ptr<AdbStream> ScrcpySession::openSocket(const std::string &name, bool first) {
    // Server Java butuh waktu untuk mulai mendengarkan; coba lagi selama prosesnya masih hidup.
    auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(first ? 60 : 10);
    for (;;) {
        if (stopping_) throw Error(Err::Cancelled, "Dibatalkan");
        try {
            auto s = conn_->open("localabstract:" + name);
            uint8_t dummy;
            if (!first || s->readFully(&dummy, 1)) return s;
        } catch (Error &e) {
            if (e.kind != Err::Rejected) throw;
        }
        {
            std::lock_guard<std::mutex> l(mu_);
            if (logDone_) throw Error(Err::Protocol, lastError_.empty() ? "Server di Android berhenti" : lastError_);
        }
        if (std::chrono::steady_clock::now() > deadline) throw Error(Err::Timeout, "Server di Android tidak merespons");
        std::this_thread::sleep_for(std::chrono::milliseconds(100));
    }
}

void ScrcpySession::start(const std::string &jar) {
    conn_->push(jar, kRemoteJar);
    char name[32], scid[16];
    snprintf(scid, sizeof scid, "%08x", (unsigned)(std::random_device{}() & 0x7fffffff));
    snprintf(name, sizeof name, "scrcpy_%s", scid);

    std::ostringstream a;
    a << "scid=" << scid << " log_level=info tunnel_forward=true video_codec=h264"
      << " video_bit_rate=" << cfg_.bitRate << " max_fps=" << cfg_.maxFps << " keep_active=true"
      << " power_off_on_close=" << (cfg_.lockOnClose ? "true" : "false");
    // PCM mentah: 1,5 Mbps, tanpa latensi codec.
    if (cfg_.audio) a << " audio_codec=raw"; else a << " audio=false";
    if (cfg_.newDisplay)
        a << " new_display=" << cfg_.width << "x" << cfg_.height << "/" << cfg_.dpi << " flex_display=true vd_name=iDeDroid";
    else if (cfg_.maxSize)
        a << " max_size=" << cfg_.maxSize;
    shell_ = conn_->open("shell:" + serverCmd(a.str()));
    threads_.emplace_back([this] { logLoop(); });

    video_ = openSocket(name, true);
    if (cfg_.audio) audio_ = openSocket(name, false);
    control_ = openSocket(name, false);
    char deviceName[64];
    if (!video_->readFully(deviceName, sizeof deviceName)) throw Error(Err::Closed, "Server di Android berhenti");

    threads_.emplace_back([this] { videoLoop(); });
    if (audio_) threads_.emplace_back([this] { audioLoop(); });
    threads_.emplace_back([this] { controlReadLoop(); });
    threads_.emplace_back([this] { controlWriteLoop(); });
    if (cfg_.screenOff) setDisplayPower(false);
}

void ScrcpySession::stop() {
    stopping_ = true;
    { std::lock_guard<std::mutex> l(mu_); cv_.notify_all(); }
    // Menutup soket membuat server berhenti sendiri dan memulihkan setelan Android (CleanUp).
    for (auto *s : {&video_, &audio_, &control_})
        if (*s) (*s)->close();
    if (shell_) {
        // Beri server kesempatan keluar normal sebelum shell-nya ditutup.
        std::unique_lock<std::mutex> l(mu_);
        cv_.wait_for(l, std::chrono::milliseconds(1500), [&] { return logDone_; });
        l.unlock();
        shell_->close();
    }
    for (auto &t : threads_) if (t.joinable()) t.join();
    threads_.clear();
}

void ScrcpySession::finish(const std::string &reason) {
    if (stopping_ || ended_.exchange(true)) return;
    std::string r = reason;
    {
        // Baris ERROR dari server lebih menjelaskan daripada "stream berakhir".
        std::unique_lock<std::mutex> l(mu_);
        if (conn_->alive()) cv_.wait_for(l, std::chrono::milliseconds(500), [&] { return logDone_ || stopping_; });
        if (!lastError_.empty()) r = lastError_;
    }
    if (!stopping_ && cb_.onEnd) cb_.onEnd(r);
}

void ScrcpySession::logLoop() {
    std::string line;
    char b[4096];
    while (size_t n = shell_->read(b, sizeof b)) {
        for (size_t i = 0; i < n; i++) {
            if (b[i] != '\n') { line += b[i]; continue; }
            size_t p = line.find("ERROR: ");
            if (p != std::string::npos) {
                std::lock_guard<std::mutex> l(mu_);
                lastError_ = line.substr(p + 7);
                while (!lastError_.empty() && lastError_.back() == '\r') lastError_.pop_back();
            }
            if (getenv("IDD_LOG")) fprintf(stderr, "[server] %s\n", line.c_str());
            line.clear();
        }
    }
    std::lock_guard<std::mutex> l(mu_);
    logDone_ = true;
    cv_.notify_all();
}

void ScrcpySession::videoLoop() {
    uint8_t h[12];
    std::string pkt;
    if (video_->readFully(h, 4) && rd32(h) > 1) {
        while (video_->readFully(h, 12)) {
            if (h[0] & 0x80) {  // paket sesi: ukuran video baru
                h_ = (int)rd32(h + 8);
                w_ = (int)rd32(h + 4);
                std::string app;
                { std::lock_guard<std::mutex> l(mu_); app.swap(pendingApp_); }
                if (!app.empty()) startApp(app);
                if (cb_.onVideoSize) cb_.onVideoSize(w_, h_);
                continue;
            }
            uint32_t n = rd32(h + 8);
            if (n > (32u << 20)) break;
            pkt.resize(n);
            if (!video_->readFully(&pkt[0], n)) break;
            if (cb_.onVideo) cb_.onVideo((const uint8_t *)pkt.data(), n, h[0] & 0x40, h[0] & 0x20);
        }
    }
    finish(conn_->alive() ? "Sesi berakhir di sisi Android" : "Koneksi terputus");
}

void ScrcpySession::audioLoop() {
    uint8_t h[12];
    std::vector<int16_t> pcm;
    if (!audio_->readFully(h, 4)) return;
    if (rd32(h) <= 1) {  // Android < 11, atau perekaman ditolak
        if (cb_.onAudioUnavailable) cb_.onAudioUnavailable();
        return;
    }
    while (audio_->readFully(h, 12)) {
        uint32_t n = rd32(h + 8);
        if (n > (4u << 20)) return;
        pcm.resize((n + 1) / 2);
        if (!audio_->readFully(pcm.data(), n)) return;
        if (!(h[0] & 0x40) && cb_.onAudio) cb_.onAudio(pcm.data(), n / 4);
    }
}

void ScrcpySession::controlReadLoop() {
    uint8_t type, b[8];
    while (control_->readFully(&type, 1)) {
        if (type == 0) {
            if (!control_->readFully(b, 4)) return;
            uint32_t n = rd32(b);
            if (n > (1u << 20)) return;
            std::string t(n, 0);
            if (!control_->readFully(&t[0], n)) return;
            if (cb_.onClipboard) cb_.onClipboard(t);
        } else if (type == 1) {
            if (!control_->readFully(b, 8)) return;
        } else if (type == 2) {
            if (!control_->readFully(b, 4)) return;
            std::string skip(b[2] << 8 | b[3], 0);
            if (!control_->readFully(&skip[0], skip.size())) return;
        } else {
            return;
        }
    }
}

void ScrcpySession::controlWriteLoop() {
    try {
        for (;;) {
            std::string out;
            {
                std::unique_lock<std::mutex> l(mu_);
                cv_.wait(l, [&] { return stopping_ || !queue_.empty(); });
                if (stopping_) return;
                // Gabungkan semua yang menumpuk selama menunggu balasan: satu kali kirim, satu RTT.
                for (auto &m : queue_) out += m.bytes;
                queue_.clear();
            }
            control_->write(out.data(), out.size());
        }
    } catch (Error &) {
    }
}

void ScrcpySession::post(std::string bytes, int64_t movePointer) {
    std::lock_guard<std::mutex> l(mu_);
    if (stopping_) return;
    if (movePointer >= 0) {
        // Di jaringan lambat cukup posisi terakhir tiap jari. Berhenti di pesan bukan-MOVE agar urutan terjaga.
        for (auto i = queue_.rbegin(); i != queue_.rend() && i->movePointer >= 0; ++i)
            if (i->movePointer == movePointer) { i->bytes = std::move(bytes); return; }
    }
    queue_.push_back({std::move(bytes), movePointer});
    cv_.notify_all();
}

void ScrcpySession::position(std::string &m, int x, int y) {
    int w = w_, h = h_;
    be32(m, std::max(0, std::min(x, w - 1)));
    be32(m, std::max(0, std::min(y, h - 1)));
    be16(m, w);
    be16(m, h);
}

void ScrcpySession::touch(Touch action, int64_t pointer, int x, int y) {
    if (!w_) return;
    std::string m{char(2), char(action)};
    be64(m, (uint64_t)pointer);
    position(m, x, y);
    be16(m, action == Touch::Up ? 0 : 0xffff);
    be32(m, 0);
    be32(m, 0);
    post(m, action == Touch::Move ? pointer : -1);
}

void ScrcpySession::scroll(int x, int y, float h, float v) {
    if (!w_) return;
    std::string m{char(3)};
    position(m, x, y);
    for (float f : {h, v}) be16(m, (uint16_t)(int16_t)(std::max(-1.f, std::min(f / 16, 1.f)) * 0x7fff));
    be32(m, 0);
    post(m);
}

void ScrcpySession::keyEvent(bool down, int keycode, int meta) {
    std::string m{char(0), char(down ? 0 : 1)};
    be32(m, keycode);
    be32(m, 0);
    be32(m, meta);
    post(m);
}

void ScrcpySession::key(int keycode, int meta) {
    keyEvent(true, keycode, meta);
    keyEvent(false, keycode, meta);
}

void ScrcpySession::text(const std::string &t) {
    if (t.empty()) return;
    // Android hanya bisa "mengetik" karakter yang ada di keyboard virtualnya; sisanya (emoji, dll.) ditempel.
    bool ascii = std::all_of(t.begin(), t.end(), [](char c) { return c >= 0x20 && c < 0x7f; });
    if (!ascii || t.size() > 300) return setClipboard(t, true);
    std::string m{char(1)};
    be32(m, (uint32_t)t.size());
    post(m + t);
}

void ScrcpySession::setClipboard(const std::string &t, bool paste) {
    std::string m{char(9)};
    size_t n = std::min<size_t>(t.size(), 200000);
    while (n < t.size() && n && (t[n] & 0xC0) == 0x80) n--;  // jangan memotong di tengah karakter UTF-8
    std::string body = t.substr(0, n);
    { std::lock_guard<std::mutex> l(mu_); be64(m, (uint64_t)++clipSeq_); }
    m += char(paste);
    be32(m, (uint32_t)body.size());
    post(m + body);
}

void ScrcpySession::backOrScreenOn() { post({4, 0}); post({4, 1}); }
void ScrcpySession::expandNotifications() { post({5}); }
void ScrcpySession::expandSettings() { post({6}); }
void ScrcpySession::copy() { post({8, 1}); }
void ScrcpySession::setDisplayPower(bool on) { post({10, char(on)}); }
void ScrcpySession::rotate() { post({11}); }
void ScrcpySession::resetVideo() { post({17}); }

void ScrcpySession::startApp(const std::string &p) {
    if (p.size() > 255) return;
    {
        // Server menolak membuka aplikasi sebelum layar virtualnya ada; tunggu paket ukuran pertama.
        std::lock_guard<std::mutex> l(mu_);
        if (!w_) { pendingApp_ = p; return; }
    }
    post(std::string{char(16), char(p.size())} + p);
}

void ScrcpySession::resizeDisplay(int w, int h) {
    if (!cfg_.newDisplay) return;
    std::string m{char(21)};
    be16(m, w);
    be16(m, h);
    post(m);
}

// ---------------------------------------------------------------- Info device

static std::string trim(const std::string &s) {
    size_t a = s.find_first_not_of(" \t\r\n"), b = s.find_last_not_of(" \t\r\n");
    return a == std::string::npos ? "" : s.substr(a, b - a + 1);
}

static const char kHelperJar[] = "/data/local/tmp/idedroid-helper.jar";

LauncherClient::LauncherClient(std::shared_ptr<AdbConnection> c, const std::string &jar) {
    c->push(jar, kHelperJar);
    // "exec:" = tanpa terminal, jadi byte biner utuh di dua arah.
    s_ = c->open(std::string("exec:CLASSPATH=") + kHelperJar + " app_process / idedroid.Helper " + kHelperJar + " 2>/dev/null");
}

LauncherClient::~LauncherClient() { s_->close(); }

char LauncherClient::record(std::string &body) {
    uint8_t h[5];
    if (!s_->readFully(h, 5)) throw Error(Err::Closed, "Helper di Android berhenti");
    uint32_t n = rd32(h + 1);
    if (n > (8u << 20)) throw Error(Err::Protocol, "Data launcher tidak valid");
    body.resize(n);
    if (n && !s_->readFully(&body[0], n)) throw Error(Err::Closed, "Helper di Android berhenti");
    return (char)h[0];
}

namespace {
struct Reader {
    const std::string &s;
    size_t p = 0;
    const uint8_t *take(size_t n) {
        if (n > s.size() - p) throw Error(Err::Protocol, "Data launcher terpotong");
        p += n;
        return (const uint8_t *)s.data() + p - n;
    }
    uint32_t u32() { return rd32(take(4)); }
    // DataOutputStream.writeUTF: karakter di luar BMP ditulis sebagai sepasang surrogate 3-byte.
    std::string utf() {
        const uint8_t *l = take(2);
        size_t n = l[0] << 8 | l[1];
        const uint8_t *d = take(n);
        std::string o;
        for (size_t i = 0; i < n;) {
            if (i + 5 < n && d[i] == 0xED && (d[i + 1] & 0xF0) == 0xA0 && d[i + 3] == 0xED && (d[i + 4] & 0xF0) == 0xB0) {
                uint32_t c = 0x10000 + ((d[i + 1] & 15) << 16 | (d[i + 2] & 63) << 10 | (d[i + 4] & 15) << 6 | (d[i + 5] & 63));
                o += char(0xF0 | c >> 18); o += char(0x80 | (c >> 12 & 63)); o += char(0x80 | (c >> 6 & 63)); o += char(0x80 | (c & 63));
                i += 6;
            } else o += (char)d[i++];
        }
        return o;
    }
};
}  // namespace

LauncherInfo LauncherClient::load() {
    uint32_t magic = 0;
    for (size_t i = 0; magic != 0x49444431; i++) {
        uint8_t b;
        if (i > 65536 || !s_->readFully(&b, 1)) throw Error(Err::Protocol, "Helper tidak bisa dijalankan di Android ini");
        magic = magic << 8 | b;
    }
    LauncherInfo r;
    std::string body;
    while (char t = record(body)) {
        Reader d{body};
        if (t == 'E') break;
        if (t == 'T') {
            r.dark = d.u32();
            for (uint32_t n = d.u32(); n--;) r.colors.push_back(d.u32());
        } else if (t == 'A') {
            LauncherApp a;
            a.updated = (int64_t)((uint64_t)d.u32() << 32);
            a.updated |= d.u32();
            a.system = *d.take(1);
            a.package = d.utf();
            a.name = d.utf();
            r.apps.push_back(a);
        }
    }
    return r;
}

void LauncherClient::icons(const std::vector<std::string> &pkgs,
                           const std::function<void(const std::string &, bool, const std::string &)> &cb) {
    std::string req, body;
    for (auto &p : pkgs) req += p + "\n";
    s_->write((req + "\n").data(), req.size() + 1);
    for (size_t i = 0; i < pkgs.size(); i++) {
        if (record(body) != 'I') throw Error(Err::Protocol, "Data ikon tidak valid");
        Reader d{body};
        std::string pkg = d.utf();
        bool adaptive = *d.take(1);
        cb(pkg, adaptive, body.substr(d.p));
    }
}

static const char kInfoCmd[] =
    "echo serial=$(getprop ro.serialno); echo model=$(getprop ro.product.model); echo brand=$(getprop ro.product.brand);"
    "echo rel=$(getprop ro.build.version.release); echo sdk=$(getprop ro.build.version.sdk);"
    "dumpsys battery | grep -E '^ *(level|AC powered|USB powered|Wireless powered):';"
    "dumpsys power | grep -m1 mWakefulness=; dumpsys window | grep -m1 -oE '(isKeyguardShowing|mShowingLockscreen|mDreamingLockscreen)=(true|false)';"
    "ip -o -4 addr show";

DeviceInfo parseDeviceInfo(const std::string &out) {
    DeviceInfo d;
    std::istringstream in(out);
    std::string line;
    while (std::getline(in, line)) {
        line = trim(line);
        auto after = [&](const char *k) { return trim(line.substr(strlen(k))); };
        auto starts = [&](const char *k) { return line.compare(0, strlen(k), k) == 0; };
        if (starts("serial=")) d.serial = after("serial=");
        else if (starts("model=")) d.model = after("model=");
        else if (starts("brand=")) d.brand = after("brand=");
        else if (starts("rel=")) d.androidVersion = after("rel=");
        else if (starts("sdk=")) d.sdk = atoi(after("sdk=").c_str());
        else if (starts("level:")) d.battery = atoi(after("level:").c_str());
        else if (line.find(" powered: true") != std::string::npos) d.charging = true;
        else if (starts("mWakefulness=")) d.awake = after("mWakefulness=") == "Awake";
        else if (starts("isKeyguardShowing=") || starts("mShowingLockscreen=") || starts("mDreamingLockscreen="))
            d.locked = line.find("=true") != std::string::npos;
        else if (size_t p = line.find(" inet "); p != std::string::npos) {
            // "24: wlan0    inet 192.168.1.7/24 brd ..."
            std::istringstream f(line);
            std::string idx, ifc, inet, ip;
            f >> idx >> ifc >> inet >> ip;
            ip = ip.substr(0, ip.find('/'));
            if (ifc != "lo" && ifc.compare(0, 5, "rmnet") && ifc.compare(0, 5, "ccmni") && ifc.compare(0, 5, "dummy"))
                d.addresses.push_back({ifc, ip});
        }
    }
    return d;
}

DeviceInfo queryDevice(AdbConnection &c) { return parseDeviceInfo(c.shell(kInfoCmd, 15000)); }

static bool keyguardShowing(AdbConnection &c) {
    return c.shell("dumpsys window | grep -m1 -oE '(isKeyguardShowing|mShowingLockscreen|mDreamingLockscreen)=(true|false)'")
               .find("=true") != std::string::npos;
}

bool wakeAndUnlock(AdbConnection &c, const std::string &pin) {
    using namespace std::chrono;
    auto t0 = steady_clock::now();
    // Setelah PIN salah, layar kunci (mis. Android 14) kehilangan fokus dan mengabaikan ketikan berikutnya.
    // Memadamkan lalu membangunkan layar memberi kolom PIN yang baru.
    if (!pin.empty() && keyguardShowing(c)) c.shell("input keyevent 223; sleep 0.5", 30000);
    c.shell("input keyevent 224; wm dismiss-keyguard", 30000);  // `input` menyalakan proses Java: lambat di ponsel tua
    // Kolom PIN muncul dengan animasi. Ponsel yang lambat menjalankan perintah di atas juga lambat menampilkannya.
    int64_t settle = duration_cast<milliseconds>(steady_clock::now() - t0).count();
    settle = std::min<int64_t>(5000, std::max<int64_t>(1000, settle * 2));
    // Tidak ada percobaan ulang otomatis: PIN yang salah ketik menghabiskan jatah percobaan di Android.
    if (!pin.empty() && keyguardShowing(c))
        c.shell("sleep " + std::to_string(settle / 1000.0) + "; input keyevent 67 67 67 67 67 67 67 67; input text " + shellQuote(pin) + "; input keyevent 66", 30000);
    for (int i = 0; i < 10; i++) {
        if (!keyguardShowing(c)) return true;
        std::this_thread::sleep_for(std::chrono::milliseconds(200));
    }
    return false;
}

void enableFixedPort(AdbConnection &c, int port) {
    try {
        std::string r = c.open("tcpip:" + std::to_string(port))->readAll(5000);
        if (r.find("restarting") == std::string::npos && !r.empty()) throw Error(Err::Rejected, trim(r));
    } catch (Error &e) {
        if (e.kind != Err::Closed) throw;  // adbd boleh memutus koneksi sebelum sempat membalas
    }
}

bool isTailscaleIp(const std::string &ip) {
    unsigned a = 0, b = 0;
    return sscanf(ip.c_str(), "%u.%u.", &a, &b) == 2 && a == 100 && b >= 64 && b < 128;
}

}  // namespace idd
