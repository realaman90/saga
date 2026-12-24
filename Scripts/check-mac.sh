#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/cache
sources=()
for swift in Sources/Saga/*.swift; do
  [[ "$swift" == Sources/Saga/Runner.swift ]] || sources+=("$swift")
done
# SAGA_TESTS makes the tests stop before they open the real notes or keys (RealData.swift).
xcrun swiftc -D SAGA_TESTS -j 2 -swift-version 5 -enable-bare-slash-regex -parse-as-library \
  -target "$(uname -m)-apple-macos14.0" -module-cache-path .build/cache \
  "${sources[@]}" Tests/*.swift -o .build/saga-tests
NSUnbufferedIO=YES .build/saga-tests "$@"
