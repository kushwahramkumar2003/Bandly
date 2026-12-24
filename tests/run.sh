#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
cargo test
cargo clippy --all-targets -- -D warnings
cargo build --release --locked
swiftc mac/Policy.swift mac/Hostnames.swift mac/Hosts.swift tests/main.swift -o build/policy-test
build/policy-test build/test-extension
sources=()
for file in mac/*.swift; do
  if [[ "$file" != mac/main.swift ]]; then sources+=("$file"); fi
done
swiftc -swift-version 5 -import-objc-header mac/Bandly.h "${sources[@]}" tests/Activity.swift target/release/libbandly.a -lsqlite3 -o build/activity-test
build/activity-test
python3 tests/browser.py
