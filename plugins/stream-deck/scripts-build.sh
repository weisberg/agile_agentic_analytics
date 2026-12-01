#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
build_dir=$(mktemp -d)
sdk_path=$(xcrun --sdk macosx --show-sdk-path)
trap 'rm -rf "$build_dir"' EXIT
for arch in arm64 x86_64; do
  xcrun clang -arch "$arch" -isysroot "$sdk_path" -mmacosx-version-min=12.0 -O2 \
    -I vendor/hidapi/hidapi -I vendor/hidapi/mac \
    -c vendor/hidapi/mac/hid.c -o "$build_dir/hid-$arch.o"
  xcrun clang -arch "$arch" -isysroot "$sdk_path" -mmacosx-version-min=12.0 -O2 -fobjc-arc \
    -Wall -Wextra -Werror -I vendor/hidapi/hidapi -I vendor/hidapi/mac \
    src/bridge.m src/protocol.m "$build_dir/hid-$arch.o" \
    -framework Foundation -framework AppKit -framework IOKit -framework CoreFoundation \
    -o "$build_dir/stream-deck-$arch"
done
xcrun lipo -create "$build_dir/stream-deck-arm64" "$build_dir/stream-deck-x86_64" -output bin/stream-deck
codesign --force --sign - bin/stream-deck
shasum -a 256 bin/stream-deck > bin/SHA256SUMS
shasum -a 256 src/bridge.m src/protocol.h src/protocol.m scripts-build.sh \
  vendor/hidapi/hidapi/hidapi.h vendor/hidapi/mac/hid.c vendor/hidapi/mac/hidapi_darwin.h > bin/SOURCES.sha256
