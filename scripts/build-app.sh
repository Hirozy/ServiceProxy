#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
configuration="${1:-release}"
case "$configuration" in
    release) app_dir="$PWD/dist/Service Proxy.app" ;;
    debug) app_dir="$PWD/dist/debug/Service Proxy.app" ;;
    *) print -u2 "Usage: $0 [release|debug]"; exit 2 ;;
esac
swift build -c "$configuration"
binary_dir="$(swift build -c "$configuration" --show-bin-path)"
mkdir -p "$app_dir/Contents/MacOS" "$app_dir/Contents/Resources"
cp "$binary_dir/ServiceProxy" "$app_dir/Contents/MacOS/ServiceProxy"
cp "$PWD/scripts/Info.plist" "$app_dir/Contents/Info.plist"
iconset_dir="$PWD/.build/ServiceProxy.iconset"
mkdir -p "$iconset_dir"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$PWD/Assets/ServiceProxy-logo.png" --out "$iconset_dir/icon_${size}x${size}.png" >/dev/null
    retina_size=$((size * 2))
    sips -z "$retina_size" "$retina_size" "$PWD/Assets/ServiceProxy-logo.png" --out "$iconset_dir/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset_dir" -o "$app_dir/Contents/Resources/ServiceProxy.icns"
codesign --force --sign - "$app_dir"
print "App built: $app_dir"
