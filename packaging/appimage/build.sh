#!/usr/bin/env bash
# Stage the Tobii Hub AppDir and, unless --stage-only, pack the AppImage.
#
# Inputs (environment):
#   FLUTTER_ENGINE_LIB_DIR  required: directory holding libflutter_engine.so
#                           and its licence (LICENSE.embedder-archive.md, the
#                           name the official archives use, or LICENSE)
#   FLUTTER_ICU_DATA        required: path to icudtl.dat
#   FLUTTER_ASSET_DIR       default: example/build/flutter_assets
#   BIN                     default: example/target/release/tobii-hub
#   VERSION                 default: the example crate's version
#   PATCHELF                default: patchelf on PATH (warns if absent)
#   APPIMAGETOOL            required when packing; an appimagetool AppImage
#
# Usage: build.sh [--stage-only] [--out DIR]
#   --stage-only  stop after staging; print the AppDir path
#   --out DIR     base directory for the AppDir and the AppImage (default: dist)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
APP_ID="io.github.skyggedans.TobiiHub"
STAGE_ONLY=0
OUT=""

usage() {
  echo "usage: $0 [--stage-only] [--out DIR]" >&2
  exit 2
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --stage-only) STAGE_ONLY=1; shift ;;
    --out)
      [[ $# -ge 2 ]] || usage
      OUT=$2
      shift 2
      ;;
    *) usage ;;
  esac
done

ENGINE_DIR="${FLUTTER_ENGINE_LIB_DIR:?FLUTTER_ENGINE_LIB_DIR must point at the directory holding libflutter_engine.so}"
ENGINE_DIR="$(cd "$ENGINE_DIR" && pwd)"
ICU_DATA="${FLUTTER_ICU_DATA:?FLUTTER_ICU_DATA must point at icudtl.dat}"
ASSETS="${FLUTTER_ASSET_DIR:-$ROOT/example/build/flutter_assets}"
BIN="${BIN:-$ROOT/example/target/release/tobii-hub}"
VERSION="${VERSION:-$(sed -n 's/^version = "\(.*\)"/\1/p' "$ROOT/example/Cargo.toml" | head -1)}"

for required in "$ENGINE_DIR/libflutter_engine.so" "$ICU_DATA" "$ASSETS/kernel_blob.bin" "$BIN"; do
  if [[ ! -e "$required" ]]; then
    echo "missing build input: $required" >&2
    exit 1
  fi
done

OUT="${OUT:-$ROOT/dist}"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
APPDIR="$OUT/$APP_ID.AppDir"

rm -rf "$APPDIR"
install -Dm755 "$BIN" "$APPDIR/usr/bin/tobii-hub"
install -Dm755 "$ENGINE_DIR/libflutter_engine.so" "$APPDIR/usr/lib/tobii-hub/libflutter_engine.so"
install -Dm644 "$ICU_DATA" "$APPDIR/usr/share/tobii-hub/icudtl.dat"
mkdir -p "$APPDIR/usr/share/tobii-hub"
cp -a "$ASSETS" "$APPDIR/usr/share/tobii-hub/flutter_assets"

install -Dm755 "$ROOT/packaging/appimage/AppRun" "$APPDIR/AppRun"
install -Dm644 "$ROOT/packaging/linux/$APP_ID.desktop" "$APPDIR/$APP_ID.desktop"
install -Dm644 "$ROOT/packaging/icons/tobii-hub-256.png" "$APPDIR/$APP_ID.png"
cp "$APPDIR/$APP_ID.png" "$APPDIR/.DirIcon"

for size in 16 24 32 48 64 128 256 512; do
  install -Dm644 "$ROOT/packaging/icons/tobii-hub-$size.png" \
    "$APPDIR/usr/share/icons/hicolor/${size}x${size}/apps/$APP_ID.png"
done
install -Dm644 "$ROOT/packaging/icons/tobii-hub.svg" \
  "$APPDIR/usr/share/icons/hicolor/scalable/apps/$APP_ID.svg"
install -Dm644 "$ROOT/packaging/linux/$APP_ID.metainfo.xml" \
  "$APPDIR/usr/share/metainfo/$APP_ID.metainfo.xml"

LICENSES="$APPDIR/usr/share/licenses/tobii-hub"
install -Dm644 "$ROOT/LICENSE" "$LICENSES/LICENSE"
install -Dm644 "$ROOT/NOTICE" "$LICENSES/NOTICE"
# The AppImage redistributes the engine, so its licence text must ship with
# it. Official embedder archives name it LICENSE.embedder-archive.md; an
# engine directory assembled another way has LICENSE. Refusing a tree with
# neither keeps an unlicensed AppImage from being produced silently.
engine_license=""
for candidate in LICENSE.embedder-archive.md LICENSE; do
  if [[ -f "$ENGINE_DIR/$candidate" ]]; then
    engine_license="$ENGINE_DIR/$candidate"
    break
  fi
done
if [[ -z "$engine_license" ]]; then
  echo "missing engine licence: neither $ENGINE_DIR/LICENSE.embedder-archive.md nor $ENGINE_DIR/LICENSE exists" >&2
  exit 1
fi
install -Dm644 "$engine_license" "$LICENSES/Flutter-engine-LICENSE"
mkdir -p "$LICENSES/third_party"
cp -a "$ROOT/example/third_party/mediapipe" "$LICENSES/third_party/mediapipe"
cp -a "$ROOT/example/third_party/roboto" "$LICENSES/third_party/roboto"

# Replace the absolute rpath the engine build script bakes in. AppRun's
# LD_LIBRARY_PATH keeps the bundle working when patchelf is unavailable.
PATCHELF="${PATCHELF:-patchelf}"
if command -v "$PATCHELF" >/dev/null 2>&1; then
  "$PATCHELF" --set-rpath '$ORIGIN/../lib/tobii-hub' "$APPDIR/usr/bin/tobii-hub"
else
  echo "warning: patchelf not found; relying on AppRun's LD_LIBRARY_PATH" >&2
fi

if [[ "$STAGE_ONLY" -eq 1 ]]; then
  echo "$APPDIR"
  exit 0
fi

: "${APPIMAGETOOL:?APPIMAGETOOL must point at an appimagetool AppImage}"
ARCH=x86_64 "$APPIMAGETOOL" --appimage-extract-and-run "$APPDIR" "$OUT/Tobii-Hub-$VERSION-x86_64.AppImage"
