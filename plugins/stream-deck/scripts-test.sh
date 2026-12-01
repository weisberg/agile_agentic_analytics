#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
shasum -a 256 -c bin/SHA256SUMS
shasum -a 256 -c bin/SOURCES.sha256
shasum -a 256 -c vendor/SHA256SUMS
codesign --verify --strict bin/stream-deck
test_dir=$(mktemp -d)
trap 'rm -rf "$test_dir"' EXIT
xcrun clang -isysroot "$(xcrun --sdk macosx --show-sdk-path)" -fobjc-arc -Wall -Wextra -Werror \
  tests/protocol.m src/protocol.m -framework Foundation -o "$test_dir/protocol"
"$test_dir/protocol"
xcrun clang -isysroot "$(xcrun --sdk macosx --show-sdk-path)" \
  -I vendor/hidapi/hidapi -I vendor/hidapi/mac -c vendor/hidapi/mac/hid.c -o "$test_dir/hid.o"
mkdir -p "$test_dir/bin" "$test_dir/profiles"
cp profiles/default.json "$test_dir/profiles/default.json"
xcrun clang -isysroot "$(xcrun --sdk macosx --show-sdk-path)" -fobjc-arc -Wall -Wextra -Werror \
  -I vendor/hidapi/hidapi -I vendor/hidapi/mac tests/permission-layout.m src/protocol.m "$test_dir/hid.o" \
  -framework Foundation -framework AppKit -framework IOKit -framework CoreFoundation -o "$test_dir/bin/layout"
"$test_dir/bin/layout"
python3 -m unittest discover -s tests -p 'test_*.py' -v
