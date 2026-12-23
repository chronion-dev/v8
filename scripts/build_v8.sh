#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-3-Clause
#
# Build the Chronion V8 layer and collect a linkable artifact.
#
#   scripts/build_v8.sh [--out <dir>] [--dest <dir>] [--jobs N] [--gen-only]
#
# Targets match the audited layer: v8 v8_libbase v8_libplatform v8_snapshot.
# The collected artifact is:
#   lib/libv8_objects.a        (fat, tooling/test members removed)
#   lib/libv8_libbase.a
#   lib/libv8_libplatform.a
#   lib/snapshot_blob.bin
#   include/                   (v8's public headers + generated v8config.h)
#   manifest.txt

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$REPO_ROOT/out/core"
DEST="$REPO_ROOT/dist"
JOBS="$(nproc 2>/dev/null || echo 4)"
GEN_ONLY=0

while [ $# -gt 0 ]; do
  case "$1" in
    --out) OUT="$2"; shift 2 ;;
    --dest) DEST="$2"; shift 2 ;;
    --jobs) JOBS="$2"; shift 2 ;;
    --gen-only) GEN_ONLY=1; shift ;;
    -h|--help) sed -n '2,16p' "$0"; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
done

log()  { printf '\n==> %s\n' "$*"; }
info() { printf '    %s\n' "$*"; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }

# V8's metagen dlopens libclang; an inherited LD_LIBRARY_PATH pointing at a
# different libstdc++ segfaults it. Only opt out when explicitly asked.
if [ "${CHRONION_KEEP_LD_LIBRARY_PATH:-0}" != "1" ]; then
  unset LD_LIBRARY_PATH LD_LIBRARY_PATH_ORIG || true
fi

[ -f "$REPO_ROOT/.chronion-tools/env.sh" ] && . "$REPO_ROOT/.chronion-tools/env.sh"
GN="${CHRONION_GN:-$(command -v gn || true)}"
[ -n "$GN" ] || die "gn not found; run scripts/setup_env.sh"
CLANG_BASE="${CHRONION_CLANG_BASE:-}"
[ -n "$CLANG_BASE" ] || die "CHRONION_CLANG_BASE unset; run scripts/setup_env.sh"
command -v ninja >/dev/null 2>&1 || die "ninja not found"

ARGS_FILE="$REPO_ROOT/args/v8.gn"
[ -f "$ARGS_FILE" ] || die "missing $ARGS_FILE"

GN_ARGS="$(cat "$ARGS_FILE")
clang_base_path = \"$CLANG_BASE\"
clang_version = \"$("$CLANG_BASE/bin/clang" -dumpversion)\"
"

log "generating $OUT"
mkdir -p "$OUT"
"$GN" gen "$OUT" --args="$GN_ARGS" --fail-on-unused-args

if [ "$GEN_ONLY" = "1" ]; then
  log "gn gen only; stopping"
  exit 0
fi

log "building v8 v8_libbase v8_libplatform v8_snapshot"
time ninja -C "$OUT" -j "$JOBS" v8 v8_libbase v8_libplatform v8_snapshot

log "collecting artifact into $DEST"
rm -rf "$DEST"
mkdir -p "$DEST/lib" "$DEST/include"

OBJ_ARCHIVE="$OUT/obj/libv8_objects.a"
[ -f "$OBJ_ARCHIVE" ] || OBJ_ARCHIVE="$(find "$OUT" -name 'libv8_objects.a' -print -quit)"
[ -n "$OBJ_ARCHIVE" ] && [ -f "$OBJ_ARCHIVE" ] || die "libv8_objects.a not produced"

python3 "$REPO_ROOT/scripts/pack_archives.py" --dest "$DEST/lib" \
  "$OBJ_ARCHIVE" \
  "$OUT/obj/v8/libv8_libbase.a" \
  "$OUT/obj/v8/libv8_libplatform.a"

SNAPSHOT="$(find "$OUT" -name 'snapshot_blob.bin' -print -quit || true)"
[ -n "$SNAPSHOT" ] || die "snapshot_blob.bin not produced"
cp "$SNAPSHOT" "$DEST/lib/snapshot_blob.bin"

cp -a "$REPO_ROOT/v8/include/." "$DEST/include/"
V8CONFIG="$(find "$OUT" -name v8config.h -print -quit || true)"
[ -n "$V8CONFIG" ] && cp "$V8CONFIG" "$DEST/include/v8config.h"

cat > "$DEST/manifest.txt" <<MANIFEST
layer=v8
source=chronion-dev/v8
targets=v8 v8_libbase v8_libplatform v8_snapshot
gn_args_sha256=$(printf '%s' "$GN_ARGS" | sha256sum | cut -d' ' -f1)
ninja_jobs=$JOBS
built_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)
MANIFEST

log "artifact ready"
ls -l "$DEST/lib"
