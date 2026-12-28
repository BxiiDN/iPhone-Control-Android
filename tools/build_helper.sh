#!/bin/bash
# usage: build_helper.sh <android.jar> <d8.jar> <out.jar>
set -e
export JAVA_TOOL_OPTIONS=
src=$(cd "$(dirname "$0")/../helper" && pwd); t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
javac -nowarn -source 8 -target 8 -bootclasspath "$1" -d "$t/c" "$src/idedroid/Helper.java" 2>&1 | grep -v 'warning\|^Note' || true
java -cp "$2" com.android.tools.r8.D8 --release --min-api 21 --lib "$1" --output "$t" "$t"/c/idedroid/*.class
(cd "$t" && python3 -c "import zipfile;z=zipfile.ZipFile('o.jar','w',8);z.write('classes.dex');z.close()")
cp "$t/o.jar" "$3"
