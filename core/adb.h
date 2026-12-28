// Klien ADB mandiri: bicara langsung ke adbd di Android lewat TCP, tanpa program `adb` dan tanpa app di Android.
#pragma once
#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>

typedef struct ssl_st SSL;
typedef struct evp_pkey_st EVP_PKEY;

namespace idd {

enum class Err { Network, Timeout, NotPaired, Rejected, Protocol, WrongCode, Closed, Cancelled };

struct Error : std::runtime_error {
    Err kind;
    Error(Err k, const std::string &m) : std::runtime_error(m), kind(k) {}
};

using CancelFlag = std::shared_ptr<std::atomic<bool>>;

// Kunci RSA-2048 milik iPhone ini. Android mengingatnya setelah pairing.
class AdbKey {
public:
    static std::shared_ptr<AdbKey> loadOrCreate(const std::string &path);
    ~AdbKey();
    std::string signToken(const std::string &token) const;
    std::string publicKey() const;  // format baris adb_keys
    void useOn(SSL *ssl) const;     // pasang sebagai sertifikat klien TLS
private:
    EVP_PKEY *pkey_ = nullptr;
};

// Soket TCP dengan TLS opsional. Satu pembaca dan banyak penulis boleh berjalan bersamaan.
class Channel {
public:
    Channel(const std::string &host, int port, int timeoutMs, CancelFlag cancel = nullptr);
    ~Channel();
    void startTls(const AdbKey &key, int timeoutMs);
    void read(void *buf, size_t n, int timeoutMs);  // timeoutMs < 0: tunggu terus
    void write(const void *buf, size_t n);
    std::string exportKey(const char *label, size_t labelLen, size_t outLen);
    void shutdown();
private:
    void wait(short events, int64_t deadline);
    int fd_ = -1;
    SSL *ssl_ = nullptr;
    std::mutex sslMu_, writeMu_;
    std::atomic<bool> dead_{false};
    CancelFlag cancel_;
};

// Pairing "Wireless debugging" (Android 11+). `code` = 6 digit, atau sandi dari QR.
void pair(const std::string &host, int port, const std::string &code, const AdbKey &key, CancelFlag cancel = nullptr);

class AdbConnection;

class AdbStream {
public:
    size_t read(void *buf, size_t max);      // 0 = stream berakhir
    bool readFully(void *buf, size_t n);     // false = berakhir sebelum lengkap
    void write(const void *buf, size_t n);
    std::string readAll(int timeoutMs, size_t limit = 8 << 20);
    void close();
private:
    friend class AdbConnection;
    std::weak_ptr<AdbConnection> conn_;
    uint32_t local_ = 0, remote_ = 0;
    std::mutex mu_;
    std::condition_variable cv_;
    std::string buf_;
    size_t pos_ = 0;
    bool open_ = false, closed_ = false, canWrite_ = false, ackPending_ = false;
};

class AdbConnection : public std::enable_shared_from_this<AdbConnection> {
public:
    struct Options {
        int timeoutMs = 8000;
        int approvalTimeoutMs = 60000;          // menunggu pengguna menekan "Izinkan" di Android
        std::function<void()> onNeedsApproval;  // dialog sidik jari RSA sedang tampil di Android
        CancelFlag cancel;
    };
    static std::shared_ptr<AdbConnection> connect(const std::string &host, int port, std::shared_ptr<AdbKey> key, Options opt);
    ~AdbConnection();
    std::shared_ptr<AdbStream> open(const std::string &service, int timeoutMs = 10000);
    std::string shell(const std::string &cmd, int timeoutMs = 15000);
    void push(const std::string &data, const std::string &remotePath);
    std::string prop(const std::string &name) const;  // dari banner, mis. ro.product.model
    bool alive() const { return !closed_; }
    bool secure() const { return tls_; }
    void close();
private:
    friend class AdbStream;
    struct Packet { uint32_t cmd, a0, a1; std::string data; };
    AdbConnection() = default;
    static std::shared_ptr<AdbConnection> connectOnce(const std::string &host, int port, std::shared_ptr<AdbKey> key, const Options &opt);
    void send(uint32_t cmd, uint32_t a0, uint32_t a1, const std::string &data = {});
    Packet recv(int timeoutMs);
    void loop();
    std::unique_ptr<Channel> ch_;
    std::thread reader_;
    std::mutex mu_;
    std::map<uint32_t, std::shared_ptr<AdbStream>> streams_;
    std::map<std::string, std::string> props_;
    uint32_t nextId_ = 1, maxData_ = 4096;
    bool tls_ = false;
    std::atomic<bool> closed_{false};
};

std::string shellQuote(const std::string &s);

}  // namespace idd
