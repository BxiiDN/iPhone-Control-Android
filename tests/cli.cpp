// Alat uji di Linux/macOS untuk inti yang sama dengan yang dipakai app iOS.
#include <signal.h>
#include <fstream>
#include <iostream>
#include <iterator>
#include <sstream>
#include "../core/h264.h"
#include "../core/scrcpy.h"
using namespace idd;

static std::string slurp(const char *p) { std::ifstream f(p, std::ios::binary); return {std::istreambuf_iterator<char>(f), {}}; }

int main(int argc, char **argv) {
    signal(SIGPIPE, SIG_IGN);
    if (argc < 5) { std::cerr << "cli <kunci> <host> <port> pair <kode> | info | shell <cmd> | unlock <pin> | tcpip <port> | apps <helper.jar> [dir] | run <jar> <out.h264> <new|mirror> <detik> [skrip]\n"; return 2; }
    auto t0 = std::chrono::steady_clock::now();
    auto ms = [&] { return std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now() - t0).count(); };
    try {
        auto key = AdbKey::loadOrCreate(argv[1]);
        std::string host = argv[2], cmd = argv[4];
        int port = atoi(argv[3]);
        if (cmd == "pair") { pair(host, port, argv[5], *key); std::cout << "PAIRED\n"; return 0; }
        AdbConnection::Options o;
        o.timeoutMs = 20000;
        o.onNeedsApproval = [] { std::cout << "NEEDS_APPROVAL\n" << std::flush; };
        if (getenv("APPROVE_MS")) o.approvalTimeoutMs = atoi(getenv("APPROVE_MS"));
        auto c = AdbConnection::connect(host, port, key, o);
        std::cout << "connected model=" << c->prop("ro.product.model") << " tls=" << c->secure() << " " << ms() << "ms\n";
        if (cmd == "info") {
            auto d = queryDevice(*c);
            std::cout << d.serial << "|" << d.model << "|" << d.brand << "|Android " << d.androidVersion << " sdk " << d.sdk << "|bat " << d.battery
                      << " chg " << d.charging << "|awake " << d.awake << " locked " << d.locked << "\n";
            for (auto &a : d.addresses) std::cout << "  " << a.first << " " << a.second << (isTailscaleIp(a.second) ? " (tailscale)" : "") << "\n";
        } else if (cmd == "shell") std::cout << c->shell(argv[5], 60000);
        else if (cmd == "unlock") std::cout << "unlocked=" << wakeAndUnlock(*c, argc > 5 ? argv[5] : "") << "\n";
        else if (cmd == "tcpip") { enableFixedPort(*c, atoi(argv[5])); std::cout << "ok\n"; }
        else if (cmd == "apps") {
            LauncherClient lc(c, slurp(argv[5]));
            auto r = lc.load();
            std::cout << ms() << "ms dark=" << r.dark << " colors=" << std::hex; for (auto x : r.colors) std::cout << x << " "; std::cout << std::dec << "\n";
            std::vector<std::string> p;
            for (auto &a : r.apps) { std::cout << (a.system ? "* " : "- ") << a.name << " => " << a.package << " @" << a.updated << "\n"; p.push_back(a.package); }
            p.push_back("tidak.ada");
            lc.icons(p, [&](const std::string &k, bool ad, const std::string &png) { std::cout << "icon " << k << " adaptive=" << ad << " " << png.size() << "\n"; if (argc > 6) std::ofstream(std::string(argv[6]) + "/" + k + ".png", std::ios::binary) << png; });
            std::cout << ms() << "ms done\n";
        }
        else if (cmd == "run") {
            std::ofstream out(argv[6], std::ios::binary);
            ScrcpyConfig cfg;
            cfg.newDisplay = std::string(argv[7]) == "new";
            cfg.width = 390; cfg.height = 844; cfg.dpi = 160;
            if (const char *z = getenv("SIZE")) sscanf(z, "%dx%d/%d", &cfg.width, &cfg.height, &cfg.dpi);
            // Berkas .rec menyimpan pembingkaian scrcpy, supaya bisa diputar ulang oleh fake_adbd.py.
            bool rec = std::string(argv[6]).find(".rec") != std::string::npos;
            auto put32 = [&](uint32_t v) { char b[4] = {char(v >> 24), char(v >> 16), char(v >> 8), char(v)}; out.write(b, 4); };
            cfg.maxFps = 30;
            cfg.audio = !getenv("NOAUDIO");
            cfg.screenOff = getenv("SCREENOFF");
            std::atomic<int> frames{0}, w{0}, h{0}; std::atomic<long> audio{0}, bytes{0}, nonzero{0};
            ScrcpyCallbacks cb;
            cb.onVideoSize = [&](int a, int b) { w = a; h = b; if (rec) { put32(0x80000000); put32(a); put32(b); } std::cout << ms() << "ms size " << a << "x" << b << std::endl; };
            cb.onVideo = [&](const uint8_t *d, size_t n, bool conf, bool key) {
                if (rec) { put32(conf ? 0x40000000 : key ? 0x20000000 : 0); put32(0); put32((uint32_t)n); }
                out.write((const char *)d, n); bytes += n;
                if (conf) { auto v = splitAnnexB(d, n); std::cout << ms() << "ms config nals:"; for (auto &x : v) std::cout << " t" << (x.first[0] & 31) << "/" << x.second; std::cout << std::endl; }
                else if (!frames++) std::cout << ms() << "ms first frame avcc=" << toAvcc(splitAnnexB(d, n)).size() << std::endl;
            };
            cb.onAudio = [&](const int16_t *p, size_t f) { audio += f; for (size_t i = 0; i < f * 2; i++) if (p[i]) { nonzero++; } };
            cb.onAudioUnavailable = [] { std::cout << "audio unavailable\n"; };
            cb.onClipboard = [](const std::string &s) { std::cout << "clipboard: " << s << std::endl; };
            cb.onEnd = [](const std::string &r) { std::cout << "END: " << r << std::endl; };
            ScrcpySession s(c, cfg, cb);
            s.start(slurp(argv[5]));
            std::cout << ms() << "ms session up\n";
            int64_t end = ms() + atoi(argv[8]) * 1000;
            // skrip: "wait 2000;tap 100 200;swipe x y x y;key 4;text halo;app pkg;resize w h;clip teks;copy;off;notif;rotate"
            std::istringstream sc(argc > 9 ? argv[9] : "");
            std::string line;
            while (std::getline(sc, line, ';')) {
                std::istringstream l(line); std::string op; l >> op; int a = 0, b = 0, x = 0, y = 0;
                auto rest = [&] { std::string r; std::getline(l >> std::ws, r); return r; };
                if (op == "wait") { l >> a; std::this_thread::sleep_for(std::chrono::milliseconds(a)); }
                else if (op == "tap") { l >> a >> b; s.touch(Touch::Down, 1, a, b); std::this_thread::sleep_for(std::chrono::milliseconds(60)); s.touch(Touch::Up, 1, a, b); }
                else if (op == "swipe") { l >> a >> b >> x >> y; s.touch(Touch::Down, 1, a, b); for (int i = 1; i <= 20; i++) { s.touch(Touch::Move, 1, a + (x - a) * i / 20, b + (y - b) * i / 20); std::this_thread::sleep_for(std::chrono::milliseconds(16)); } s.touch(Touch::Up, 1, x, y); }
                else if (op == "key") { l >> a; s.key(a); }
                else if (op == "text") s.text(rest());
                else if (op == "app") s.startApp(rest());
                else if (op == "clip") s.setClipboard(rest(), false);
                else if (op == "copy") s.copy();
                else if (op == "resize") { l >> a >> b; s.resizeDisplay(a, b); }
                else if (op == "off") s.setDisplayPower(false);
                else if (op == "notif") s.expandNotifications();
                else if (op == "rotate") s.rotate();
                std::cout << ms() << "ms did " << line << std::endl;
            }
            while (ms() < end && c->alive()) std::this_thread::sleep_for(std::chrono::milliseconds(50));
            auto t = ms(); s.stop();
            std::cout << "stop took " << ms() - t << "ms; frames=" << frames << " bytes=" << bytes << " audioFrames=" << audio << " nonzero=" << nonzero << "\n";
        }
    } catch (Error &e) { std::cout << "ERROR kind=" << (int)e.kind << " " << e.what() << "\n"; return 1; }
}
