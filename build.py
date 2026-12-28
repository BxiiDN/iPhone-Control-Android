#!/usr/bin/env python3
"""Bangun iDeDroid.app dan IPA di macOS (Xcode) maupun Linux (clang + lld + SDK iOS).

  build.py --boringssl DIR [--sdk DIR] [--simulator] [--version X] [--out build]

Tanpa --sdk, SDK diambil dari Xcode lewat xcrun.
"""
import argparse, json, os, plistlib, re, shutil, subprocess, sys, zipfile
root = os.path.dirname(os.path.abspath(__file__))
p = argparse.ArgumentParser()
p.add_argument('--boringssl', required=True); p.add_argument('--sdk'); p.add_argument('--simulator', action='store_true')
p.add_argument('--version', default='1.0.0'); p.add_argument('--build', default='1'); p.add_argument('--out', default=f'{root}/build')
a = p.parse_args()
mac = sys.platform == 'darwin'
plat = 'iphonesimulator' if a.simulator else 'iphoneos'
sdk = os.path.abspath(a.sdk) if a.sdk else subprocess.check_output(['xcrun', '--sdk', plat, '--show-sdk-path'], text=True).strip()
bssl, out = os.path.abspath(a.boringssl), os.path.abspath(a.out) + '/' + plat
os.makedirs(out, exist_ok=True)

common = f"-target arm64-apple-ios14.0{'-simulator' if a.simulator else ''} -isysroot {sdk} -O2 -fvisibility=hidden -ffunction-sections -fdata-sections"
cxxinc = '' if mac else f'-nostdinc++ -isystem {sdk}/usr/include/c++/v1'
d = json.load(open(f'{bssl}/gen/sources.json'))
asm = [f for f in d['bcm']['asm'] + d['crypto']['asm']
       if ('armv8' in f and f.endswith('-apple.S')) or not f.startswith('gen/')]
app = [f'{root}/core/adb.cpp', f'{root}/core/scrcpy.cpp'] + sorted(f'{root}/ios/{f}' for f in os.listdir(f'{root}/ios') if f.endswith('.mm'))
if not mac: app.append(f'{root}/tools/availability_shim.mm')
n = [f"""rule bcc
 command = clang++ {common} {cxxinc} -w -std=c++17 -fno-exceptions -fno-rtti -DBORINGSSL_IMPLEMENTATION -I{bssl}/include -I{bssl} -MMD -MF $out.d -c $in -o $out
 depfile = $out.d
 deps = gcc
rule as
 command = clang {common} -I{bssl}/include -I{bssl} -c $in -o $out
rule app
 command = clang++ {common} {cxxinc} -std=c++17 -Wall -Wno-deprecated-declarations -Wunguarded-availability -Werror=unguarded-availability -Werror=return-type -fobjc-arc -I{bssl}/include -MMD -MF $out.d -c $in -o $out
 depfile = $out.d
 deps = gcc
rule link
 command = clang++ {common} {'' if mac else '-fuse-ld=lld -Wl,-adhoc_codesign'} -Wl,-dead_strip -Wl,-x @$out.rsp -o $out -lobjc -lc++ {' '.join('-framework ' + f for f in 'UIKit Foundation CoreGraphics QuartzCore AVFoundation AudioToolbox CoreMedia CoreImage CoreVideo'.split())} -weak_framework PhotosUI
 rspfile = $out.rsp
 rspfile_content = $in
"""]
objs = []
for rule, files in (('bcc', d['bcm']['srcs'] + d['crypto']['srcs'] + d['ssl']['srcs']), ('as', asm)):
    for f in files:
        objs.append('obj/' + f.replace('/', '_') + '.o'); n.append(f'build {objs[-1]}: {rule} {bssl}/{f}\n')
for f in app:
    objs.append('obj/app_' + os.path.basename(f) + '.o'); n.append(f'build {objs[-1]}: app {f}\n')
n.append('build iDeDroid: link ' + ' '.join(objs) + '\ndefault iDeDroid\n')
open(f'{out}/build.ninja', 'w').write(''.join(n))
subprocess.check_call(['ninja', '-C', out] + ([] if os.environ.get('VERBOSE') else ['--quiet']))

bundle = f'{out}/Payload/iDeDroid.app'
shutil.rmtree(f'{out}/Payload', ignore_errors=True); os.makedirs(bundle)
shutil.copy(f'{out}/iDeDroid', bundle)
plist = open(f'{root}/ios/Info.plist').read()
for k, v in {'VERSION': a.version, 'BUILD': a.build, 'PLATFORM': 'iPhoneSimulator' if a.simulator else 'iPhoneOS'}.items():
    plist = plist.replace(f'@{k}@', v)
pl = plistlib.loads(plist.encode())
pl['DTPlatformName'] = plat
plistlib.dump(pl, open(f'{bundle}/Info.plist', 'wb'), fmt=plistlib.FMT_BINARY)
for f in ('scrcpy-server.jar', 'helper.jar'): shutil.copy(f'{root}/res/{f}', bundle)
for f in os.listdir(f'{root}/res/icon'):
    if f.startswith('AppIcon'): shutil.copy(f'{root}/res/icon/{f}', bundle)
shutil.copy(f'{root}/THIRD_PARTY.md', bundle)
shutil.copytree(f'{root}/LICENSES', f'{bundle}/LICENSES')
if mac:  # tanda tangan ad hoc; AltStore/Sideloadly/ESign menggantinya dengan milik pengguna
    subprocess.check_call(['codesign', '--force', '--sign', '-', '--timestamp=none', bundle])
if not a.simulator:
    ipa = f'{os.path.abspath(a.out)}/iDeDroid-{a.version}.ipa'
    if os.path.exists(ipa): os.remove(ipa)
    with zipfile.ZipFile(ipa, 'w', zipfile.ZIP_DEFLATED) as z:
        for dp, _, fs in os.walk(f'{out}/Payload'):
            for f in sorted(fs):
                full = os.path.join(dp, f); i = zipfile.ZipInfo.from_file(full, os.path.relpath(full, out))
                i.external_attr = (0o100755 if f == 'iDeDroid' else 0o100644) << 16; i.compress_type = zipfile.ZIP_DEFLATED
                z.writestr(i, open(full, 'rb').read())
    print(ipa, os.path.getsize(ipa))
