#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/ModuleCache
xcrun swiftc -swift-version 5 -module-cache-path build/ModuleCache Sources/Core.swift Tests/main.swift -o build/RimTests
build/RimTests
python3 -m unittest discover -s Tests -p 'test_*.py'
