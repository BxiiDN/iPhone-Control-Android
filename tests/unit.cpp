#include <cassert>
#include <cstdio>
#include "../core/h264.h"
#include "../core/pcm_ring.h"
#include "../core/scrcpy.h"
using namespace idd;
#define CHECK(x) do { if (!(x)) { printf("GAGAL %s:%d %s\n", __FILE__, __LINE__, #x); return 1; } } while (0)
int main() {
    uint8_t s[] = {0,0,0,1,0x67,1,2,0,0,0,1,0x68,3,0,0,1,0x65,9,9,9};
    auto n = splitAnnexB(s, sizeof s);
    CHECK(n.size() == 3 && n[0].second == 3 && n[1].second == 2 && n[2].second == 4 && n[2].first[0] == 0x65);
    auto a = toAvcc(n);
    CHECK(a.size() == 8 && a[3] == 4 && a[4] == 0x65);
    CHECK(splitAnnexB(s, 0).empty());

    auto d = parseDeviceInfo("serial=ABC\nmodel=Pad 6\nsdk=34\n  USB powered: true\n  level: 81\n  mWakefulness=Asleep\n    isKeyguardShowing=true\n"
        "1: lo    inet 127.0.0.1/8 scope host lo\n24: wlan0    inet 192.168.1.7/24 brd 192.168.1.255 scope global wlan0\\ x\n"
        "30: tun0    inet 100.101.2.3/32 scope global tun0\n9: rmnet_data0    inet 10.2.3.4/29 scope global rmnet_data0\n");
    CHECK(d.model == "Pad 6" && d.battery == 81 && d.charging && !d.awake && d.locked && d.addresses.size() == 2);
    CHECK(d.addresses[0].second == "192.168.1.7" && isTailscaleIp(d.addresses[1].second) && !isTailscaleIp("100.63.0.1") && !isTailscaleIp("100.128.0.1"));
    CHECK(shellQuote("a'b") == "'a'\\''b'");

    PcmRing r; std::vector<int16_t> in(48 * 60 * 2, 7), out(48 * 10 * 2);
    r.read(out.data(), 480); CHECK(out[0] == 0);
    r.write(in.data(), 48 * 60); r.read(out.data(), 480); CHECK(out[0] == 7 && out[959] == 7);
    for (int i = 0; i < 100; i++) r.write(in.data(), 48 * 60);       // banjir: tidak boleh menimpa
    r.read(out.data(), 480); CHECK(out[0] == 7);
    for (int i = 0; i < 5; i++) r.read(out.data(), 480);             // latensi dipotong ke ~50 ms, lalu habis
    CHECK(out[959] == 0);
    puts("unit OK");
}
