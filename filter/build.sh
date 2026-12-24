#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=14.0
cargo build --release --locked
mkdir -p build/signed/Bandly.app/Contents/MacOS
mkdir -p build/signed/Bandly.app/Contents/Resources
cp assets/Bandly.icns build/signed/Bandly.app/Contents/Resources/
swiftc -swift-version 5 -O -module-name BandlyFilter -import-objc-header filter/Token.h mac/Policy.swift filter/main.swift -o build/BandlyFilter
swiftc -swift-version 5 -O -D SIGNED_FILTER -import-objc-header mac/Bandly.h mac/*.swift target/release/libbandly.a -lsqlite3 -framework CoreFoundation -framework Security -o build/signed/Bandly.app/Contents/MacOS/Bandly
if [[ "${1:-}" == --compile-only ]]; then exit 0; fi
python3 filter/package.py
