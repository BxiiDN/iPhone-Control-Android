#!/usr/bin/env python3
"""Tulis build.ninja BoringSSL untuk tes di Linux x86_64 (libbssl.a). usage: gen_boringssl.py <boringssl> <outdir>
Untuk iOS, build.py mengompilasi BoringSSL sendiri."""
import json, os, sys
src, out = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2])
d = json.load(open(f'{src}/gen/sources.json'))
flags = f'-O2 -fPIC -fvisibility=hidden -DBORINGSSL_IMPLEMENTATION -I{src}/include -I{src} -w'
os.makedirs(out, exist_ok=True)
files = d['bcm']['srcs'] + d['crypto']['srcs'] + d['ssl']['srcs']
files += [a for a in d['bcm']['asm'] + d['crypto']['asm'] if not a.startswith('gen/') or (a.endswith('-linux.S') and 'arm' not in a)]
with open(f'{out}/build.ninja', 'w') as f:
    f.write(f'rule cc\n command = clang++ {flags} -std=c++17 -fno-exceptions -fno-rtti -MMD -MF $out.d -c $in -o $out\n depfile = $out.d\n deps = gcc\n')
    f.write(f'rule as\n command = clang {flags} -c $in -o $out\nrule ar\n command = rm -f $out && ar rcs $out $in\n')
    objs = []
    for s in files:
        objs.append('obj/' + s.replace('/', '_') + '.o')
        f.write(f"build {objs[-1]}: {'as' if s.endswith('.S') else 'cc'} {src}/{s}\n")
    f.write('build libbssl.a: ar ' + ' '.join(objs) + '\ndefault libbssl.a\n')
