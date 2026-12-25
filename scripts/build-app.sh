#!/bin/zsh
# Builds Foolscap.app into build/. Pass "debug" for a debug build (in build/debug/).
set -euo pipefail
cd "${0:A:h}/.."
config=${1:-release}
out=build
[[ $config == debug ]] && out=build/debug

swift build -c $config --product Foolscap
# Assembled to one side and swapped in when finished. Overwriting a signed app in place can kill a
# copy that is running, so the old one is moved out of the way. Later builds clear it up once it's closed.
final=$out/Foolscap.app
app=$out/.staging/Foolscap.app
rm -rf $out/.staging
mkdir -p $app/Contents/MacOS $app/Contents/Resources
cp scripts/Info.plist $app/Contents/Info.plist
# Debug builds get their own identity, so trying things out never touches your real preferences.
# They also never offer to open your files from Finder.
if [[ $config == debug ]]; then
  plutil -replace CFBundleIdentifier -string local.foolscap.debug $app/Contents/Info.plist
  for i in 0 1; do plutil -replace CFBundleDocumentTypes.$i.LSHandlerRank -string Alternate $app/Contents/Info.plist; done
fi
cp "$(swift build -c $config --show-bin-path)/Foolscap" $app/Contents/MacOS/Foolscap

icon=build/AppIcon.icns
if [[ ! -f $icon || scripts/make-icon.swift -nt $icon ]]; then
  swift scripts/make-icon.swift build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o $icon
fi
cp $icon $app/Contents/Resources/AppIcon.icns
codesign --force --sign - $app
if [[ -e $final ]]; then
  previous=$out/.previous
  for binary in $previous/**/Foolscap.app/Contents/MacOS/Foolscap(N); do
    lsof -t $binary >/dev/null 2>&1 || rm -rf ${binary%/Contents/MacOS/Foolscap}
  done
  for folder in $previous/*(N/); do rmdir $folder 2>/dev/null || true; done
  aside=$previous/$(date +%s)
  mkdir -p $aside
  mv $final $aside/
fi
mv $app $final
rmdir $out/.staging
echo "Built $final"
