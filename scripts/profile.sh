#!/bin/zsh
# Times writing on optimised code. "speed" times each piece of work, "lag" follows the pen all the way to
# the screen in a large window, "erase" the eraser and whatever else moves, "paper" compares writing on a
# PDF with writing on plain paper. Under a minute once built.
# Usage: scripts/profile.sh <output folder> [speed|lag|erase|paper]
set -euo pipefail
cd "${0:A:h}/.."
out=${1:?output folder}
mkdir -p $out
swift build -c release --product Foolscap --scratch-path .build/profile -Xswiftc -DDEBUG 2>&1 | grep -E "error|complete"
app=$out/Foolscap-profile.app
mkdir -p $app/Contents/MacOS
cp scripts/Info.plist $app/Contents/
plutil -replace CFBundleIdentifier -string local.foolscap.debug $app/Contents/Info.plist
cp .build/profile/release/Foolscap $app/Contents/MacOS/
for i in 0 1; do plutil -replace CFBundleDocumentTypes.$i.LSHandlerRank -string Alternate $app/Contents/Info.plist; done
codesign --force --sign - $app 2>/dev/null
FOOLSCAP_HARNESS_MODE=${2:-speed} FOOLSCAP_HARNESS=$out $app/Contents/MacOS/Foolscap >$out/app.log 2>&1 &
pid=$!
for _ in {1..130}; do kill -0 $pid 2>/dev/null || break; sleep 0.5; done
kill $pid 2>/dev/null || true
grep -vE "^ok" $out/report.txt
