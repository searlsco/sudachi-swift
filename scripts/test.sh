#!/usr/bin/env bash
# Run the Rust and Swift test suites.
#
# The Swift tests link build/Sudachi.xcframework, so run scripts/build-ios.sh
# first. Dictionary-dependent tests skip unless the core dictionary is at
# dictionaries/system_core.dic (scripts/fetch-dictionary.sh core) or
# SUDACHI_DICT_DIR points at one.

set -euo pipefail

if [ -f "$HOME/.cargo/env" ]; then
  # shellcheck source=/dev/null
  source "$HOME/.cargo/env"
fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

echo "==> cargo test"
cargo test -p sudachi-swift-uniffi

echo ""
echo "==> swift test"
cd swift/Sudachi
# Swift Build copies the binary-target framework into Products/Debug but only
# adds an rpath for Products/Debug/PackageFrameworks, so `swift test` can't
# dlopen the dynamic framework without this bridge. Safe to create before the
# build: the symlink dangles until Swift Build copies the framework.
mkdir -p .build/out/Products/Debug/PackageFrameworks
ln -sfn ../sudachi_swiftFFI.framework \
  .build/out/Products/Debug/PackageFrameworks/sudachi_swiftFFI.framework
swift test
