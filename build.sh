#!/bin/zsh
# Builds the app and installs it to "/Applications/MXKey Mini.app".
# Usage: ./build.sh [--debug] [--open]
set -euo pipefail
here=${0:A:h}
name="MXKeyMini"
scratch="$HOME/Library/Developer/MXKeyMini/build"
config=release
[[ " $* " == *" --debug "* ]] && config=debug

# A stable signing identity keeps Input Monitoring / Accessibility grants across rebuilds.
identity="${SIGN_IDENTITY:-}"
if [[ -z "$identity" ]]; then
  identity=$(security find-identity -v -p codesigning 2>/dev/null | grep -m1 -o '"MXKey Mini Local Signing"' | tr -d '"' || true)
fi
[[ -n "$identity" ]] || identity=-

swift build -c $config --package-path "$here" --scratch-path "$scratch" --product $name 2>&1 | grep -E "error|warning:|Compiling|Build complete" | grep -v "^\[" || true
bin="$scratch/$config/$name"
[[ -x "$bin" ]] || { echo "build failed"; exit 1; }
stale=$(find "$here/Sources" -name '*.swift' -newer "$bin" | head -1)
if [[ -n "$stale" ]]; then
  echo "build failed: binary is older than $stale"
  swift build -c $config --package-path "$here" --scratch-path "$scratch" --product $name 2>&1 | grep -E "error" | head -20
  exit 1
fi

app="/Applications/MXKey Mini.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
icon="$here/Resources/AppIcon.icns"
if [[ "$here/Icon/AppIcon.svg" -nt "$icon" ]]; then
  swift "$here/tools/make_icon.swift" >/dev/null
fi
[[ -f "$icon" ]] && cp "$icon" "$app/Contents/Resources/AppIcon.icns"
cp "$bin" "$app/Contents/MacOS/$name"
[[ $config == release ]] && strip -x "$app/Contents/MacOS/$name"
sed -e "s/__BUILD__/$(date +%Y%m%d%H%M)/" "$here/Info.plist.in" > "$app/Contents/Info.plist"
xattr -cr "$app"
codesign --force --sign "$identity" --identifier com.huytam.mxkeymini "$app" 2>&1 | grep -v "replacing existing signature" || true
echo "installed $app (signed: ${identity})"

if [[ " $* " == *" --open "* ]]; then
  pkill -x "$name" 2>/dev/null || true
  sleep 0.5
  open "$app"
fi
