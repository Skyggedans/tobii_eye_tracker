#!/usr/bin/env bash
# Build and run the tobii_hub example against flutter-rs (flutter-glfw embedder).
#
# Requires:
#   - a Flutter SDK on PATH
#   - libflutter_engine.so matching the SDK engine version (see step 1)
#   - the tobiid daemon running (or `tobiid` / $TOBIID on PATH so it can be
#     auto-spawned). Build it from ~/Work/tobii: `cargo build --bin tobiid`.
set -euo pipefail

cd "$(dirname "$0")"

# 1. Locate libflutter_engine.so. Prefer a local .engine/, then fall back to the
#    sibling flutter-app-template, then ~/flutter-engine-build.
ENGINE_DIR=""
for cand in \
  "$PWD/.engine" \
  "$HOME/Work/flutter-app-template/.engine" \
  "$HOME/flutter-engine-build"; do
  if [[ -f "$cand/libflutter_engine.so" ]]; then
    ENGINE_DIR="$cand"
    break
  fi
done
if [[ -z "$ENGINE_DIR" ]]; then
  echo "Could not find libflutter_engine.so. Put it in $PWD/.engine/." >&2
  echo "Download (matching your SDK's bin/internal/engine.version):" >&2
  echo "  EV=\$(cat \"\$(dirname \"\$(dirname \"\$(readlink -f \"\$(which flutter)\")\")\")\"/bin/internal/engine.version)" >&2
  echo "  mkdir -p .engine && cd .engine" >&2
  echo "  curl -fSL -o emb.zip \"https://storage.googleapis.com/flutter_infra_release/flutter/\$EV/linux-x64/linux-x64-embedder.zip\"" >&2
  echo "  unzip -o emb.zip libflutter_engine.so" >&2
  exit 1
fi
echo "Using engine: $ENGINE_DIR/libflutter_engine.so"

# 2. icudtl.dat ships separately in the SDK's host engine cache.
FLUTTER_ROOT="$(dirname "$(dirname "$(readlink -f "$(which flutter)")")")"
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
  ./target/debug/tobii-hub-example
