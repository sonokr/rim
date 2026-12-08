#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/ModuleCache
xcrun swiftc -swift-version 5 -module-cache-path build/ModuleCache Sources/Core.swift Tests/main.swift -o build/RimTests
build/RimTests
xcrun swiftc -swift-version 5 -module-cache-path build/ModuleCache -target "$(uname -m)-apple-macos14.0" \
  -framework AppKit -framework ServiceManagement \
  Sources/Core.swift Sources/StatusMenu.swift Tests/StatusMenu/main.swift -o build/RimMenuCheck
build/RimMenuCheck
python3 -m unittest discover -s Tests -p 'test_*.py'
