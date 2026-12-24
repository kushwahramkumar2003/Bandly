#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export MACOSX_DEPLOYMENT_TARGET=14.0
cargo build --release --locked
app=build/Bandly.app
mkdir -p "$app/Contents/MacOS"
cp mac/Info.plist "$app/Contents/"
mkdir -p "$app/Contents/Resources"
cp assets/Bandly.icns "$app/Contents/Resources/"
swiftc -O -swift-version 5 -import-objc-header mac/Bandly.h mac/*.swift target/release/libbandly.a -lsqlite3 -framework CoreFoundation -framework Security -o "$app/Contents/MacOS/Bandly"
codesign --force --sign - "$app"
