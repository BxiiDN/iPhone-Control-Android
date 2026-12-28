// Sesi scrcpy: kirim server ke Android, buka stream video/audio/kontrol lewat koneksi ADB.
#pragma once
#include <deque>

#include "adb.h"

namespace idd {

struct ScrcpyConfig {
    bool newDisplay = false;           // layar virtual terpisah ("device baru"), bukan cermin layar fisik
    int width = 0, height = 0, dpi = 0;  // ukuran layar virtual
    int maxSize = 0;                   // batas sisi terpanjang saat mirror
    int bitRate = 8000000, maxFps = 60;
    bool audio = true;
    bool screenOff = false;            // padamkan panel fisik selama dikontrol
    bool lockOnClose = false;          // matikan layar Android saat sesi selesai
};

struct ScrcpyCallbacks {               // dipanggil dari thread latar
    std::function<void(int w, int h)> onVideoSize;
    std::function<void(const uint8_t *data, size_t n, bool config, bool key)> onVideo;  // H.264 Annex-B
    std::function<void(const int16_t *pcm, size_t frames)> onAudio;                      // 48 kHz stereo
    std::function<void()> onAudioUnavailable;
    std::function<void(const std::string &)> onClipboard;
    std::function<void(const std::string &reason)> onEnd;                                // tepat sekali, kecuali stop() lebih dulu
};

enum class Touch : uint8_t { Down = 0, Up = 1, Move = 2 };

class ScrcpySession {
public:
    ScrcpySession(std::shared_ptr<AdbConnection> c, ScrcpyConfig cfg, ScrcpyCallbacks cb);
    ~ScrcpySession();
    void start(const std::string &serverJar);  // melempar Error bila gagal
    void cancel() { stopping_ = true; }  // tidak memblokir: hentikan start() yang masih menunggu, lalu panggil stop()
    void stop();                               // jangan dipanggil dari dalam callback

    // Aman dipanggil dari thread mana pun, tidak memblokir.
    void touch(Touch action, int64_t pointer, int x, int y);
    void scroll(int x, int y, float h, float v);
    void key(int keycode, int meta = 0);
    void keyEvent(bool down, int keycode, int meta = 0);
    void text(const std::string &utf8);
    void backOrScreenOn();
    void expandNotifications();
    void expandSettings();
    void rotate();
    void setDisplayPower(bool on);
    void setClipboard(const std::string &utf8, bool paste);
    void copy();  // tekan "salin" di Android; hasilnya datang lewat onClipboard
    void startApp(const std::string &package);
    void resizeDisplay(int w, int h);
    void resetVideo();

private:
    struct Msg { std::string bytes; int64_t movePointer; };
    void post(std::string bytes, int64_t movePointer = -1);
    void position(std::string &m, int x, int y);
    std::shared_ptr<AdbStream> openSocket(const std::string &name, bool first);
    void videoLoop();
    void audioLoop();
    void controlReadLoop();
    void controlWriteLoop();
    void logLoop();
    void finish(const std::string &reason);

    std::shared_ptr<AdbConnection> conn_;
    ScrcpyConfig cfg_;
    ScrcpyCallbacks cb_;
    std::shared_ptr<AdbStream> shell_, video_, audio_, control_;
    std::vector<std::thread> threads_;
    std::mutex mu_;
    std::condition_variable cv_;
    std::deque<Msg> queue_;
    std::string lastError_, pendingApp_;
    bool logDone_ = false;
    std::atomic<bool> stopping_{false}, ended_{false};
    std::atomic<int> w_{0}, h_{0};
    int64_t clipSeq_ = 0;
};

// Isi launcher: daftar aplikasi, ikon, dan warna wallpaper, lewat helper sementara (helper/idedroid/Helper.java).
struct LauncherApp { std::string package, name; int64_t updated; bool system; };
struct LauncherInfo { bool dark = false; std::vector<uint32_t> colors; std::vector<LauncherApp> apps; };
class LauncherClient {
public:
    LauncherClient(std::shared_ptr<AdbConnection> c, const std::string &helperJar);
    ~LauncherClient();
    LauncherInfo load();
    // Ikon dikirim satu per satu lewat `cb`. PNG kosong = aplikasi tidak punya ikon yang bisa digambar.
    void icons(const std::vector<std::string> &packages,
               const std::function<void(const std::string &pkg, bool adaptive, const std::string &png)> &cb);
private:
    char record(std::string &body);
    std::shared_ptr<AdbStream> s_;
};

struct DeviceInfo {
    std::string serial, model, brand, androidVersion;
    int sdk = 0, battery = -1;
    bool charging = false, awake = false, locked = false;
    std::vector<std::pair<std::string, std::string>> addresses;  // {antarmuka, IPv4}, tanpa loopback/seluler
};
DeviceInfo parseDeviceInfo(const std::string &shellOutput);
DeviceInfo queryDevice(AdbConnection &c);

// Bangunkan layar, lalu isi PIN/sandi bila diberikan. Mengembalikan true bila kunci layar sudah terbuka.
bool wakeAndUnlock(AdbConnection &c, const std::string &pin);

// Pindahkan adbd ke port tetap (berlaku sampai Android di-restart). Koneksi ini akan putus.
void enableFixedPort(AdbConnection &c, int port);

bool isTailscaleIp(const std::string &ipv4);  // 100.64.0.0/10

}  // namespace idd
