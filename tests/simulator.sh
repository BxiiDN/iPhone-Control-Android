#!/bin/bash
# Jalankan app di simulator terhadap fake_adbd.py dan ambil tangkapan layar. usage: simulator.sh <iDeDroid.app> <outdir>
set -x
cd "$(dirname "$0")/.."; app=$1; out=$2; id=com.bxiidn.idedroid; mkdir -p "$out"; out=$(cd "$out" && pwd)
python3 tests/fake_adbd.py 15555 tests/fixtures "$out/adbd.log" & fake=$!
trap 'kill $fake' EXIT
udid=$(xcrun simctl list devices available -j | python3 -c "
import json,sys
d=json.load(sys.stdin)['devices']
c=[(k,x) for k in sorted(d) if 'iOS' in k for x in d[k] if x['name'].startswith('iPhone') and 'Pro' in x['name'] and 'Max' not in x['name']]
print(c[-1][1]['udid']); print(c[-1][0],c[-1][1]['name'],file=sys.stderr)")
xcrun simctl boot "$udid"; xcrun simctl bootstatus "$udid" -b >/dev/null
xcrun simctl status_bar "$udid" override --time 9:41 --batteryState charged --batteryLevel 100
xcrun simctl install "$udid" "$app"
shot() { # nama detik argumen...
  local name=$1 t=$2; shift 2
  xcrun simctl launch --terminate-running-process --stdout="$out/$name.txt" --stderr="$out/$name.txt" "$udid" $id "$@"
  sleep "$t"; xcrun simctl io "$udid" screenshot "$out/$name.png"
  xcrun simctl spawn "$udid" launchctl list | grep -q $id || echo "MATI: $name" >> "$out/gagal.txt"
}
xcrun simctl launch "$udid" $id || {
  xcrun simctl spawn "$udid" log show --last 2m --style compact --predicate 'eventMessage CONTAINS "idedroid"' | tail -80 > "$out/springboard.txt"
  codesign -dvvv "$app"; file "$app/iDeDroid"; plutil -p "$app/Info.plist"; exit 1; }
shot welcome 6
dev='<array><dict><key>name</key><string>Pixel</string><key>hosts</key><array><string>127.0.0.1</string></array><key>port</key><integer>15555</integer></dict></array>'
D=(-devices "$dev")
shot launcher 9 "${D[@]}"
shot launcher-senja 7 "${D[@]}" -theme 2 -shape 1
shot launcher-gelap 7 "${D[@]}" -theme 3 -appearance 2 -columns 5
shot theme 7 "${D[@]}" -route theme
shot pair 6 "${D[@]}" -route pair
shot pair-kode 6 "${D[@]}" -route pair -pairTab 1
shot mirror 12 "${D[@]}" -route mirror
shot app 12 "${D[@]}" -route app:com.android.settings
# iPad: cukup launcher
pad=$(xcrun simctl list devices available -j | python3 -c "import json,sys; d=json.load(sys.stdin)['devices']; print([x['udid'] for k in sorted(d) if 'iOS' in k for x in d[k] if 'iPad' in x['name']][-1])")
phone=$udid; xcrun simctl shutdown "$phone"; udid=$pad
xcrun simctl boot "$udid"; xcrun simctl bootstatus "$udid" -b >/dev/null; xcrun simctl install "$udid" "$app"
shot ipad 12 "${D[@]}"
udid=$phone
find ~/Library/Logs/DiagnosticReports "$HOME/Library/Developer/CoreSimulator/Devices/$udid" -name 'iDeDroid*.ips' -exec cp {} "$out/" \; 2>/dev/null
ls "$out"; test ! -e "$out/gagal.txt" && ! ls "$out"/*.ips 2>/dev/null
