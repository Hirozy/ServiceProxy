#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
configuration="${1:-release}"
case "$configuration" in
    release) app_dir="$PWD/dist/Service Proxy.app" ;;
    debug) app_dir="$PWD/dist/debug/Service Proxy.app" ;;
    *) print -u2 "Usage: $0 [release|debug]"; exit 2 ;;
esac
sdk_path="$(xcrun --sdk macosx --show-sdk-path)"
sdk_version="$(xcrun --sdk macosx --show-sdk-version)"
minimum="$(plutil -extract LSMinimumSystemVersion raw scripts/Info.plist)"
# SwiftPM can pass the SDK to swiftc but omit Clang's link-time sysroot,
# causing the executable to opt into the deployment target's older UI.
build_args=(-c "$configuration" --sdk "$sdk_path")
if (( ${sdk_version%%.*} >= 26 )); then
    build_args+=(-Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$sdk_path")
fi
xcrun --sdk macosx swift build "${build_args[@]}"
binary_dir="$(xcrun --sdk macosx swift build "${build_args[@]}" --show-bin-path)"
versions="$(xcrun vtool -show-build "$binary_dir/ServiceProxy")"
if ! awk -v sdk="$sdk_version" -v minimum="$minimum" '
    $1 == "sdk" { linked = $2 }
    $1 == "minos" { target = $2 }
    END { exit !(linked == sdk && target == minimum) }
' <<< "$versions"; then
    print -u2 "Expected macOS SDK $sdk_version and minimum $minimum. Linked binary:"
    print -u2 "$versions"
    exit 1
fi
resources="$app_dir/Contents/Resources"
info="$app_dir/Contents/Info.plist"
mkdir -p "$app_dir/Contents/MacOS" "$resources"
cp "$binary_dir/ServiceProxy" "$app_dir/Contents/MacOS/ServiceProxy"
cp "$PWD/scripts/Info.plist" "$info"

# Clear generated icons when switching between Xcode and Command Line Tools.
rm -f "$resources/Assets.car" "$resources/ServiceProxy.icns"
if (( ${sdk_version%%.*} >= 26 )) && xcrun --find actool >/dev/null 2>&1; then
    icon_info=".build/icon-$configuration.plist"
    xcrun actool --compile "$resources" --platform macosx --target-device mac \
        --minimum-deployment-target "$minimum" \
        --app-icon ServiceProxy --standalone-icon-behavior all \
        --output-partial-info-plist "$icon_info" --output-format human-readable-text \
        "$PWD/Assets/ServiceProxy.icon"
    if [[ ! -s "$resources/Assets.car" || ! -s "$resources/ServiceProxy.icns" ]]; then
        print -u2 "actool did not produce both the asset catalog and the legacy app icon."
        exit 1
    fi
    /usr/libexec/PlistBuddy -c "Merge $icon_info" "$info"
else
    print "Using the PNG app icon (Icon Composer requires Xcode 26 or later)."
    iconset_dir="$PWD/.build/ServiceProxy.iconset"
    mkdir -p "$iconset_dir"
    for size in 16 32 128 256 512; do
        sips -z "$size" "$size" "$PWD/Assets/ServiceProxy-logo.png" --out "$iconset_dir/icon_${size}x${size}.png" >/dev/null
        retina_size=$((size * 2))
        sips -z "$retina_size" "$retina_size" "$PWD/Assets/ServiceProxy-logo.png" --out "$iconset_dir/icon_${size}x${size}@2x.png" >/dev/null
    done
    iconutil -c icns "$iconset_dir" -o "$resources/ServiceProxy.icns"
    plutil -insert CFBundleIconFile -string ServiceProxy.icns "$info"
fi
codesign --force --sign - "$app_dir"
print "App built: $app_dir"
