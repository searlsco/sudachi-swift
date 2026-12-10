#!/usr/bin/env bash
# Build Sudachi.xcframework from the Rust workspace (Apple Silicon only).
#
# Outputs:
#   build/Sudachi.xcframework  — binary target for SPM (carries per-slice dSYMs)
#   build/generated/sudachi_swiftFFI.{h,modulemap}  — C header + modulemap
#   swift/Sudachi/Sources/Sudachi/Sudachi.swift — Swift bindings
#
# Requires: rustup and Xcode CLT. The stable toolchain and its targets come from
# rust-toolchain.toml; the tvOS slices build on the pinned TVOS_NIGHTLY. Both are
# installed on first run.

set -euo pipefail

# Ensure cargo is on PATH even when invoked from non-interactive shells.
if [ -f "$HOME/.cargo/env" ]; then
  # shellcheck source=/dev/null
  source "$HOME/.cargo/env"
fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/build"
LIB_NAME="sudachi_swift"
cd "$ROOT"
mkdir -p "$BUILD"

# Every slice of the xcframework, one row each:
#   triple  slice-dir  plist-platform  minimum-OS  Mach-O-platform  toolchain
# Apple Silicon only. The x86_64 (Intel) slices are intentionally dropped: it
# roughly halves the artifact, and Intel Macs can build from source if needed.
# Mach-O platform numbers are LC_BUILD_VERSION's (<mach-o/loader.h>).
SLICES=(
  "aarch64-apple-ios          ios          iphoneos         17.0  2  stable"
  "aarch64-apple-ios-sim      sim          iphonesimulator  17.0  7  stable"
  "aarch64-apple-darwin       macos        macosx           14.0  1  stable"
  "aarch64-apple-ios-macabi   catalyst     maccatalyst      14.0  6  stable"
  "aarch64-apple-tvos         tvos         appletvos        17.0  3  nightly"
  "aarch64-apple-tvos-sim     tvos-sim     appletvsimulator 17.0  8  nightly"
  "aarch64-apple-visionos     visionos     xros             1.0   11 stable"
  "aarch64-apple-visionos-sim visionos-sim xrsimulator      1.0   12 stable"
)

# Prefer the rustup-managed toolchain: a Homebrew `rust` install can shadow it
# on PATH, and that rustc has no iOS targets.
rustup toolchain install --no-self-update > /dev/null
STABLE_BIN="$(dirname "$(rustup which rustc)")"

# tvOS is a tier-3 Rust target with no prebuilt std, so its slices build std
# from source (-Zbuild-std, which needs rust-src) on a nightly pinned by date
# so a rebuild reproduces the same toolchain. Each toolchain's bin directory
# goes first on PATH for its builds: `cargo +toolchain` and `rustup run` would
# both still reach whichever rustc is already on PATH.
TVOS_NIGHTLY="nightly-2026-09-25"
if ! rustup toolchain list | grep "^${TVOS_NIGHTLY}-" > /dev/null; then
  rustup toolchain install "$TVOS_NIGHTLY" --profile minimal --component rust-src
fi
NIGHTLY_BIN="$(dirname "$(rustup which --toolchain "$TVOS_NIGHTLY" rustc)")"
PATH="$STABLE_BIN:$PATH"

# The deployment-target variable rustc reads for a platform, if it needs one
# set; the others keep rustc's default floor.
deployment_target_var() {
  case "$1" in
    appletvos | appletvsimulator) echo "TVOS_DEPLOYMENT_TARGET" ;;
    xros | xrsimulator)           echo "XROS_DEPLOYMENT_TARGET" ;;
  esac
}

echo "==> Building Rust dylibs for Apple targets (arm64)"
for row in "${SLICES[@]}"; do
  read -r triple _ platform min_os _ toolchain <<< "$row"
  var="$(deployment_target_var "$platform")"
  if [ "$toolchain" = "nightly" ]; then
    echo "    [$triple] ($TVOS_NIGHTLY, build-std)"
    env ${var:+"$var=$min_os"} PATH="$NIGHTLY_BIN:$PATH" \
      cargo build -p sudachi-swift-uniffi --release --target "$triple" \
      -Zbuild-std=std,panic_abort
  else
    echo "    [$triple]"
    env ${var:+"$var=$min_os"} \
      cargo build -p sudachi-swift-uniffi --release --target "$triple"
  fi
done

echo "==> Generating Swift bindings"
cargo run --features cli --bin uniffi-bindgen --release -- generate \
  "$ROOT/crates/sudachi-swift-uniffi/src/${LIB_NAME}.udl" \
  --language swift \
  --out-dir "$BUILD/generated"

# UniFFI generates: <lib>.swift, <lib>FFI.h, <lib>FFI.modulemap
# The .modulemap must be named "module.modulemap" inside the framework headers dir.
SWIFT_OUT="$ROOT/swift/Sudachi/Sources/Sudachi"
mkdir -p "$SWIFT_OUT"
cp "$BUILD/generated/${LIB_NAME}.swift" "$SWIFT_OUT/Sudachi.swift"

HEADERS_DIR="$BUILD/headers"
rm -rf "$HEADERS_DIR"
mkdir -p "$HEADERS_DIR"
cp "$BUILD/generated/${LIB_NAME}FFI.h" "$HEADERS_DIR/${LIB_NAME}FFI.h"
# Rename modulemap to canonical name expected by xcframework
cp "$BUILD/generated/${LIB_NAME}FFI.modulemap" "$HEADERS_DIR/module.modulemap"

# Package each arm64 dylib as a proper framework. Dynamic (not static) is
# load-bearing: Xcode 27's previews JIT (XOJIT) cannot materialize symbols out
# of static archive members, so any preview whose JIT'd object references the
# FFI symbols dies with "Symbols not found". XOJIT loads dylibs fine.
#
# The framework (and its module) is named after the FFI module the generated
# Swift bindings import, so clang's framework-module lookup resolves it.
FW_NAME="${LIB_NAME}FFI"
FRAMEWORKS_DIR="$BUILD/frameworks"
rm -rf "$FRAMEWORKS_DIR"

write_framework_modulemap() {  # <modules-dir>
  cat > "$1/module.modulemap" <<EOF
framework module ${FW_NAME} {
    umbrella header "${FW_NAME}.h"
    export *
    use "Darwin"
    use "_Builtin_stdbool"
    use "_Builtin_stdint"
}
EOF
}

write_info_plist() {  # <plist-path> <platform> <minimum-OS>
  local min_key platform="$2" min_value="$3"
  case "$platform" in
    # Mac Catalyst frameworks are macOS-family bundles.
    macosx | maccatalyst) min_key="LSMinimumSystemVersion" ;;
    *)                    min_key="MinimumOSVersion" ;;
  esac
  cat > "$1" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>co.searlsco.sudachi-swift.ffi</string>
    <key>CFBundleExecutable</key><string>${FW_NAME}</string>
    <key>CFBundleName</key><string>${FW_NAME}</string>
    <key>CFBundlePackageType</key><string>FMWK</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>CFBundleSupportedPlatforms</key><array><string>$(supported_platform_name "$platform")</string></array>
    <key>${min_key}</key><string>${min_value}</string>
</dict>
</plist>
EOF
}

supported_platform_name() {
  case "$1" in
    iphoneos)             echo "iPhoneOS" ;;
    iphonesimulator)      echo "iPhoneSimulator" ;;
    appletvos)            echo "AppleTVOS" ;;
    appletvsimulator)     echo "AppleTVSimulator" ;;
    xros)                 echo "XROS" ;;
    xrsimulator)          echo "XRSimulator" ;;
    macosx | maccatalyst) echo "MacOSX" ;;
  esac
}

build_framework() {  # <target-triple> <slice-dir-name> <platform> <minimum-OS>
  local triple="$1" slice="$2" platform="$3" min_os="$4"
  local src="$ROOT/target/$triple/release/lib${LIB_NAME}.dylib"
  local fw="$FRAMEWORKS_DIR/$slice/${FW_NAME}.framework"
  local binary headers modules plist
  if [ "$platform" = "macosx" ] || [ "$platform" = "maccatalyst" ]; then
    # macOS-family frameworks (Catalyst included) are versioned bundles;
    # flat layouts fail codesign.
    mkdir -p "$fw/Versions/A/Headers" "$fw/Versions/A/Modules" "$fw/Versions/A/Resources"
    binary="$fw/Versions/A/${FW_NAME}"
    headers="$fw/Versions/A/Headers"
    modules="$fw/Versions/A/Modules"
    plist="$fw/Versions/A/Resources/Info.plist"
    ln -s A "$fw/Versions/Current"
    ln -s "Versions/Current/${FW_NAME}" "$fw/${FW_NAME}"
    ln -s Versions/Current/Headers "$fw/Headers"
    ln -s Versions/Current/Modules "$fw/Modules"
    ln -s Versions/Current/Resources "$fw/Resources"
    install_name_tool_id="@rpath/${FW_NAME}.framework/Versions/A/${FW_NAME}"
  else
    mkdir -p "$fw/Headers" "$fw/Modules"
    binary="$fw/${FW_NAME}"
    headers="$fw/Headers"
    modules="$fw/Modules"
    plist="$fw/Info.plist"
    install_name_tool_id="@rpath/${FW_NAME}.framework/${FW_NAME}"
  fi
  cp "$src" "$binary"
  chmod +w "$binary"
  install_name_tool -id "$install_name_tool_id" "$binary"
  # Lift the .dSYM before stripping, and after install_name_tool so it is
  # keyed to the UUID of the binary that actually ships. Without it the
  # xcframework carries no symbols, every consuming app's TestFlight upload
  # warns "Upload Symbols Failed", and Rust frames never symbolicate.
  dsymutil "$binary" -o "$fw.dSYM"
  strip -S -x "$binary"
  cp "$HEADERS_DIR/${LIB_NAME}FFI.h" "$headers/${FW_NAME}.h"
  write_framework_modulemap "$modules"
  write_info_plist "$plist" "$platform" "$min_os"
  codesign --force --sign - "$fw" >/dev/null 2>&1
}

echo "==> Assembling dynamic frameworks"
for row in "${SLICES[@]}"; do
  read -r triple slice platform min_os _ _ <<< "$row"
  build_framework "$triple" "$slice" "$platform" "$min_os"
done

# Tripwire: each binary must be built for its slice's platform, carry no
# embedded LLVM bitcode (__LLVM segments), expose the uniffi constructor as a
# native symbol, and be a dylib (never a static archive — XOJIT can't
# materialize archive members).
echo "==> Verifying framework binaries (platform, dylib, bitcode-free, FFI symbols, dSYM)"
XCFRAMEWORK_ARGS=()
for row in "${SLICES[@]}"; do
  read -r _ slice _ _ expected_platform _ <<< "$row"
  fw="$FRAMEWORKS_DIR/$slice/${FW_NAME}.framework"
  bin="$fw/${FW_NAME}"
  # rustc's default iOS 10 floor predates LC_BUILD_VERSION, so the iOS device
  # slice carries the older LC_VERSION_MIN_IPHONEOS, which implies platform 2.
  actual_platform="$(otool -l "$bin" | awk '
    /cmd LC_VERSION_MIN_IPHONEOS/ {print 2; exit}
    /cmd LC_BUILD_VERSION/ {in_build_version=1; next}
    in_build_version && /platform/ {print $2; exit}')"
  if [ "$actual_platform" != "$expected_platform" ]; then
    echo "error: $bin has Mach-O platform ${actual_platform:-unknown}, expected $expected_platform." >&2
    exit 1
  fi
  if ! file "$(readlink -f "$bin")" | grep "dynamically linked shared library" > /dev/null; then
    echo "error: $bin is not a dylib." >&2
    exit 1
  fi
  if otool -l "$bin" | grep "segname __LLVM" > /dev/null; then
    echo "error: $bin contains embedded LLVM bitcode (__LLVM segment)." >&2
    echo "       Check [profile.release] in Cargo.toml: lto must stay off." >&2
    exit 1
  fi
  # No `grep -q` here: under pipefail its early exit SIGPIPEs nm and fails
  # the pipeline even on a match. Plain grep consumes the whole stream.
  if ! nm -g "$bin" 2>/dev/null | grep "_uniffi_${LIB_NAME}_fn_constructor_sudachidictionary_new" > /dev/null; then
    echo "error: $bin is missing the uniffi FFI symbols (or nm failed to parse it)." >&2
    exit 1
  fi
  dsym="$fw.dSYM"
  if [ ! -d "$dsym" ]; then
    echo "error: $dsym is missing; dsymutil produced no debug symbols." >&2
    echo "       Check [profile.release] in Cargo.toml: debug must stay on" >&2
    echo "       and strip off, or there is no DWARF for dsymutil to lift." >&2
    exit 1
  fi
  if [ "$(dwarfdump --uuid "$bin" | awk '{print $2}')" \
     != "$(dwarfdump --uuid "$dsym" | awk '{print $2}')" ]; then
    echo "error: $dsym does not match the UUID of $bin." >&2
    exit 1
  fi
  # Each -debug-symbols binds to the -framework preceding it, and the paths
  # must be absolute. This is what puts a dSYM in each slice so Xcode can hand
  # one to consuming apps' archives.
  XCFRAMEWORK_ARGS+=(-framework "$fw" -debug-symbols "$dsym")
done

echo "==> Building xcframework (${#SLICES[@]} arm64 slices)"
XCF="$BUILD/Sudachi.xcframework"
rm -rf "$XCF"
xcodebuild -create-xcframework "${XCFRAMEWORK_ARGS[@]}" -output "$XCF"

echo ""
echo "==> Done."
echo "    Swift sources:    swift/Sudachi/Sources/Sudachi/Sudachi.swift"
echo "    xcframework:      build/Sudachi.xcframework"
echo ""
du -sh "$XCF"
