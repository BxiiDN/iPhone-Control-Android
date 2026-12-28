#!/bin/bash
# Uji klien terhadap Android sungguhan di emulator. usage: android.sh <api> <cli> <outdir>   (butuh KVM dan ANDROID_HOME)
cd "$(dirname "$0")/.."; api=$1; cli=$2; out=$3; mkdir -p "$out"
sdk=$ANDROID_HOME; export ANDROID_AVD_HOME=$HOME/avd; mkdir -p "$ANDROID_AVD_HOME"; export PATH=$sdk/platform-tools:$sdk/emulator:$(ls -d $sdk/cmdline-tools/*/bin | tail -1):$PATH
img="system-images;android-$api;google_apis;x86_64"
yes | sdkmanager --install "$img" emulator platform-tools >/dev/null 2>&1
echo no | avdmanager create avd -f -n t -k "$img" -d pixel_6 >/dev/null
emulator -avd t -no-window -no-audio -no-boot-anim -no-snapshot -gpu swiftshader_indirect -memory 3072 > "$out/emulator.log" 2>&1 & emu=$!
trap 'adb emu kill >/dev/null 2>&1; kill $emu 2>/dev/null' EXIT
timeout 300 adb wait-for-device shell 'while [ "$(getprop sys.boot_completed)" != 1 ]; do sleep 1; done' || { echo "GAGAL boot"; tail -20 "$out/emulator.log"; exit 1; }
sleep 15; adb shell 'svc power stayon true; wm dismiss-keyguard'
# Sebagian citra emulator tidak membuka port 5555 sendiri.
if ! adb shell 'cat /proc/net/tcp /proc/net/tcp6' | grep -qi ':15B3 .* 0A '; then echo "(adb tcpip 5555)"; adb tcpip 5555; sleep 5; timeout 60 adb wait-for-device; fi
adb forward tcp:15555 tcp:5555
C() { APPROVE_MS=5000 timeout 60 "$cli" "$out/key" 127.0.0.1 15555 "$@"; }
fail=0; check() { if grep -qE "$2" <<<"$3"; then echo "LULUS  $1"; else echo "GAGAL  $1 :: $(tail -4 <<<"$3" | tr '\n' ' ' | cut -c1-400)"; fail=1; fi; }
png() { ffmpeg -v error -y -sseof -1 -i "$1" -update 1 "$2" 2>/dev/null || ffmpeg -v error -y -i "$1" -update 1 "$2"; }

if ! C info >/dev/null 2>&1; then
  echo "== diagnosis"; C info; adb shell 'getprop | grep -iE "adb|build.type"; cat /proc/net/tcp /proc/net/tcp6 | grep " 0A "'
  adb connect 127.0.0.1:15555; adb devices -l; adb logcat -d | grep -i adbd | tail -40
fi
check "info device" "sdk $api\|.*awake 1" "$(C info 2>&1)"
check "daftar aplikasi + ikon" "com.android.settings" "$(C apps res/helper.jar 2>&1)"
r=$(IDD_LOG=1 C run res/scrcpy-server.jar "$out/mirror.h264" mirror 14 "wait 1500;app com.android.settings;wait 4000;swipe 500 1500 500 700;wait 1500;clip halo dari iPhone;wait 1000" 2>&1)
check "cermin: gambar" "frames=[1-9]" "$r"; check "cermin: papan klip" "clipboard: halo dari iPhone" "$r"; check "cermin: suara" "audioFrames=[1-9]" "$r"
png "$out/mirror.h264" "$out/mirror.png"
r=$(IDD_LOG=1 SIZE=1170x2532/480 C run res/scrcpy-server.jar "$out/new.h264" new 14 "app com.android.settings;wait 5000;resize 2532 1170;wait 3000" 2>&1)
check "layar baru: gambar" "frames=[1-9]" "$r"; check "layar baru: putar" "size 2532x1170" "$r"; check "layar baru: tanpa kesalahan aplikasi" "." "$(grep -c 'No known display' <<<"$r" | grep -x 0)"
png "$out/new.h264" "$out/new.png"
SIZE=393x852/160 C run res/scrcpy-server.jar "$out/video.rec" new 8 "app com.android.settings;wait 5000" >/dev/null 2>&1
adb shell 'svc power stayon false; locksettings set-pin 2468; input keyevent 223'; sleep 3
check "layar padam terbaca" "awake 0 locked 1" "$(C info 2>&1)"
check "layar baru saat ponsel terkunci dan padam" "frames=[1-9]" "$(SIZE=1170x2532/480 C run res/scrcpy-server.jar "$out/locked.h264" new 8 "app com.android.settings;wait 5000" 2>&1)"
png "$out/locked.h264" "$out/locked.png"
adb shell input keyevent 223; sleep 3
check "PIN benar langsung" "unlocked=1" "$(C unlock 2468 2>&1)"
adb shell input keyevent 223; sleep 3
check "tanpa PIN tetap terkunci" "unlocked=0" "$(C unlock "" 2>&1)"
check "PIN salah ditolak" "unlocked=0" "$(C unlock 1111 2>&1)"
check "PIN benar membuka" "unlocked=1" "$(C unlock 2468 2>&1)"
adb shell 'uiautomator dump /sdcard/u.xml >/dev/null; cat /sdcard/u.xml; rm /sdcard/u.xml' > "$out/setelah-pin.xml"; adb logcat -d | grep -iE 'keyguard|bouncer|LockSettings' | tail -150 > "$out/keyguard.log"
check "status sesudah dibuka" "awake 1 locked 0" "$(C info 2>&1)"
check "tidak ada sisa di Android" "^bersih" "$(adb shell 'ls /data/local/tmp/idedroid* 2>/dev/null; ps -A -o ARGS | grep -E "scrcpy|idedroid" | grep -v grep; echo bersih' | tr -d '\r' | head -1)"
exit $fail
