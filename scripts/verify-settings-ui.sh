#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
check_dir="$PWD/build/settings-ui-check"
check_app="$check_dir/RimSettingsCheck.app"
mkdir -p "$check_app/Contents/MacOS" build/ModuleCache
xcrun swiftc -swift-version 5 -module-cache-path build/ModuleCache \
  -framework AppKit -framework ServiceManagement \
  Sources/Core.swift Sources/SettingsWindow.swift Tests/SettingsWindow/main.swift \
  -o "$check_app/Contents/MacOS/RimSettingsCheck"
python3 - "$check_app/Contents/Info.plist" <<'PY'
import pathlib, plistlib, sys
info = plistlib.loads(pathlib.Path('Resources/Info.plist').read_bytes())
info.update(CFBundleExecutable='RimSettingsCheck', CFBundleIdentifier='local.rim.settings-check',
            CFBundleName='Rim Settings Check', CFBundleDisplayName='Rim Settings Check')
info.pop('CFBundleIconFile', None)
pathlib.Path(sys.argv[1]).write_bytes(plistlib.dumps(info))
PY
codesign --force --sign - "$check_app"
"$check_app/Contents/MacOS/RimSettingsCheck" "$@"
