#!/bin/bash
# usage: tests/build.sh <boringssl> <libbssl.a host> <outdir>   (tes unit dan klien CLI, versi ASan/UBSan dan TSan)
set -e
cd "$(dirname "$0")/.."
for f in cli unit; do for s in address,undefined thread; do
  g++ -std=c++17 -Wall -g -O1 -fsanitize=$s -I$1/include tests/$f.cpp core/adb.cpp core/scrcpy.cpp $2 -lpthread -o $3/$f-${s%%,*} &
  pids="$pids $!"
done; done
for p in $pids; do wait $p; done
