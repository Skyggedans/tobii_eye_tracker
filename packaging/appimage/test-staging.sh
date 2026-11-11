#!/usr/bin/env bash
# Staging tests for packaging/appimage/build.sh.
#
# The AppImage redistributes libflutter_engine.so, so build.sh must stage the
# engine's licence text next to ours: from LICENSE.embedder-archive.md (the
# name the official embedder archives use) or from LICENSE (other engine
# directories), and it must refuse to stage a tree that carries neither.
# Built with --stage-only, so no appimagetool is needed.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BUILD="$ROOT/packaging/appimage/build.sh"
LICENSEDIR="usr/share/licenses/tobii-hub/Flutter-engine-LICENSE"
failed=0

fail() {
  echo "FAIL: $*" >&2
  failed=1
}

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# The inputs build.sh insists on; the engine directory is filled per case.
mkdir -p "$tmp/assets" "$tmp/bin"
: >"$tmp/assets/kernel_blob.bin"
: >"$tmp/icudtl.dat"
: >"$tmp/bin/tobii-hub"

# run_build <engine-dir> <out-base>: sets rc, and appdir when rc is 0.
run_build() {
  rc=0
  appdir=$(FLUTTER_ENGINE_LIB_DIR="$1" \
    FLUTTER_ICU_DATA="$tmp/icudtl.dat" \
    FLUTTER_ASSET_DIR="$tmp/assets" \
    BIN="$tmp/bin/tobii-hub" \
    PATCHELF="$tmp/no-such-patchelf" \
    bash "$BUILD" --stage-only --out "$2" 2>"$tmp/err.log") || rc=$?
}

case_with_license() { # case_with_license <name> <licence-file-name>
  local name=$1 licence=$2 engine="$tmp/$1" text="$tmp/$1.licence"
  mkdir -p "$engine"
  : >"$engine/libflutter_engine.so"
  printf '%s licence\n' "$name" >"$engine/$licence"
  cp "$engine/$licence" "$text"
  run_build "$engine" "$tmp/$name-out"
  if [[ "$rc" -ne 0 ]]; then
    fail "$name: build.sh exited $rc: $(tr '\n' ' ' <"$tmp/err.log")"
  elif ! cmp -s "$text" "$appdir/$LICENSEDIR"; then
    fail "$name: $LICENSEDIR is missing or not the engine's $licence"
  fi
}

case_with_license embedder-archive LICENSE.embedder-archive.md
case_with_license plain LICENSE

engine="$tmp/no-licence"
mkdir -p "$engine"
: >"$engine/libflutter_engine.so"
run_build "$engine" "$tmp/no-licence-out"
if [[ "$rc" -eq 0 ]]; then
  fail "no-licence: build.sh staged a tree without an engine licence"
elif ! grep -q 'LICENSE.embedder-archive.md' "$tmp/err.log"; then
  fail "no-licence: the error does not name the licence files it looked for"
fi

if [[ "$failed" -ne 0 ]]; then
  exit 1
fi
echo "ok: engine licence staged from either name; staging without one refused"
