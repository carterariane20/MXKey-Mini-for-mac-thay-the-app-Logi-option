#!/bin/zsh
# Packs "/Applications/MXKey Mini.app" (run ./build.sh first) into dist/MXKey-Mini.dmg.
set -euo pipefail
here=${0:A:h:h}
app="/Applications/MXKey Mini.app"
[[ -d "$app" ]] || { echo "missing $app: run ./build.sh"; exit 1; }
stage=$(mktemp -d)
cp -R "$app" "$stage/"
ln -s /Applications "$stage/Applications"
mkdir -p "$here/dist"
rm -f "$here/dist/MXKey-Mini.dmg"
hdiutil create -volname "MXKey Mini" -srcfolder "$stage" -format UDZO -ov "$here/dist/MXKey-Mini.dmg" >/dev/null
rm -rf "$stage"
echo "$here/dist/MXKey-Mini.dmg"
