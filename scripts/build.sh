#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="${SCREENBAR_BUILD_DIR:-build}"
arch_list="${SCREENBAR_ARCHS:-$(uname -m)}"
sign_identity="${SCREENBAR_SIGN_IDENTITY:--}"
app_dir="$build_dir/Rim.app"
mkdir -p "$app_dir/Contents/MacOS" "$app_dir/Contents/Resources" "$build_dir/ModuleCache" "$build_dir/bin"
binaries=()
for architecture in $arch_list; do
  case "$architecture" in
    arm64|x86_64) ;;
    *) printf 'Unsupported architecture: %s\n' "$architecture" >&2; exit 1 ;;
  esac
  binary="$build_dir/bin/Rim-$architecture"
  xcrun swiftc -swift-version 5 -O -module-cache-path "$build_dir/ModuleCache" \
    -target "$architecture-apple-macos14.0" -framework AppKit -framework ServiceManagement \
    Sources/Core.swift Sources/SkyLight.swift Sources/Brand.swift Sources/DisplayMenuRow.swift Sources/SettingsWindow.swift Sources/Runtime.swift Sources/main.swift \
    -o "$binary"
  binaries+=("$binary")
done
if [ "${#binaries[@]}" -eq 0 ]; then
  printf '%s\n' 'No architectures requested.' >&2; exit 1
elif [ "${#binaries[@]}" -eq 1 ]; then
  cp "${binaries[0]}" "$app_dir/Contents/MacOS/Rim"
else
  xcrun lipo -create "${binaries[@]}" -output "$app_dir/Contents/MacOS/Rim"
fi
cp Resources/Info.plist "$app_dir/Contents/Info.plist"
if [ ! -f Resources/AppIcon.icns ] || [ scripts/make-icon.swift -nt Resources/AppIcon.icns ] || [ Sources/Brand.swift -nt Resources/AppIcon.icns ]; then
  xcrun swiftc -swift-version 5 -O -module-cache-path "$build_dir/ModuleCache" -framework AppKit \
    Sources/Brand.swift scripts/make-icon.swift -o "$build_dir/MakeIcon"
  "$build_dir/MakeIcon" "$build_dir/AppIcon.iconset"
  python3 scripts/pack-icon.py "$build_dir/AppIcon.iconset" Resources/AppIcon.icns
  mkdir -p docs/assets
  cp "$build_dir/AppIcon.iconset/icon_128x128@2x.png" docs/assets/icon.png
fi
cp Resources/AppIcon.icns "$app_dir/Contents/Resources/"
cp LICENSE "$app_dir/Contents/Resources/LICENSE"
if [ "$sign_identity" = '-' ]; then
  codesign --force --sign - "$app_dir"
else
  codesign --force --options runtime --timestamp --sign "$sign_identity" "$app_dir"
fi
codesign --verify --strict --all-architectures "$app_dir"
printf '%s\n' "$app_dir"
