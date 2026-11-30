#!/usr/bin/env bash
# Build and run the tobii_eye_tracker example against flutter-rs (flutter-glfw embedder).
#
# Requires:
#   - a Flutter SDK on PATH
#   - libflutter_engine.so matching the SDK engine version (see step 1)
#   - tobiid from tobii-linux: its socket-activated user service, or `tobiid`
#     on PATH so that the plugin can start it.
set -euo pipefail

cd "$(dirname "$0")"

# 1. Locate libflutter_engine.so: $FLUTTER_ENGINE_LIB_DIR if it is set (the
#    fork's build script reads it too), else .engine/ here, else the .engine/
#    of a flutter-app-template checked out next to this repository.
ENGINE_DIR=""
for cand in \
  "${FLUTTER_ENGINE_LIB_DIR:-}" \
  "$PWD/.engine" \
  "$PWD/../../flutter-app-template/.engine"; do
  if [[ -n "$cand" && -f "$cand/libflutter_engine.so" ]]; then
    ENGINE_DIR="$(cd "$cand" && pwd)"
    break
  fi
done
FLUTTER_ROOT="$(dirname "$(dirname "$(readlink -f "$(which flutter)")")")"
if [[ -z "$ENGINE_DIR" ]]; then
  echo "Could not find libflutter_engine.so. Set FLUTTER_ENGINE_LIB_DIR, or put it in $PWD/.engine/." >&2
  echo "Download (matching your SDK's engine hash: bin/internal/engine.version," >&2
  echo "or bin/cache/engine.stamp on SDKs that no longer ship the former):" >&2
  echo "  EV=\$(cat \"$FLUTTER_ROOT/bin/internal/engine.version\" 2>/dev/null || cat \"$FLUTTER_ROOT/bin/cache/engine.stamp\")" >&2
  echo "  mkdir -p .engine && cd .engine" >&2
  echo "  curl -fSL -o emb.zip \"https://storage.googleapis.com/flutter_infra_release/flutter/\$EV/linux-x64/linux-x64-embedder.zip\"" >&2
  echo "  unzip -o emb.zip libflutter_engine.so LICENSE.embedder-archive.md" >&2
  exit 1
fi
echo "Using engine: $ENGINE_DIR/libflutter_engine.so"

# 2. icudtl.dat ships separately in the SDK's host engine cache.
ICU_DATA="$(find "$FLUTTER_ROOT/bin/cache/artifacts/engine" -name icudtl.dat | head -1)"

# 3. Compile the Dart code into an asset bundle (kernel_blob.bin + assets).
flutter build bundle

# 4. Build and launch the Rust host. The engine library is needed both at link
#    time (-L) and at run time (LD_LIBRARY_PATH).
RUSTFLAGS="-L $ENGINE_DIR" cargo build

RUST_LOG="${RUST_LOG:-info}" \
LD_LIBRARY_PATH="$ENGINE_DIR" \
FLUTTER_ASSET_DIR="$PWD/build/flutter_assets" \
FLUTTER_ICU_DATA="$ICU_DATA" \
  ./target/debug/tobii-hub
