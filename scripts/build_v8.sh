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
if command -v nproc >/dev/null 2>&1; then
  JOBS="$(nproc)"
elif command -v sysctl >/dev/null 2>&1; then
  JOBS="$(sysctl -n hw.ncpu 2>/dev/null || echo 4)"
else
  JOBS="${NUMBER_OF_PROCESSORS:-4}"
fi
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

[ -f "$REPO_ROOT/.chronion-tools/env.sh" ] && . "$REPO_ROOT/.chronion-tools/env.sh"

# Linux only: V8's metagen dlopens libclang, and an inherited LD_LIBRARY_PATH
# pointing at a different libstdc++ segfaults it. Opt out with
# CHRONION_KEEP_LD_LIBRARY_PATH=1.
HOST_OS="${CHRONION_HOST_OS:-}"
if [ -z "$HOST_OS" ]; then
  case "$(uname -s)" in
    Linux*) HOST_OS=linux ;;
    Darwin*) HOST_OS=mac ;;
    *) HOST_OS=windows ;;
  esac
fi
if [ "$HOST_OS" = "windows" ]; then OBJ_EXT=obj; else OBJ_EXT=o; fi
if [ "$HOST_OS" = "linux" ] && [ "${CHRONION_KEEP_LD_LIBRARY_PATH:-0}" != "1" ]; then
  unset LD_LIBRARY_PATH LD_LIBRARY_PATH_ORIG || true
fi

GN="${CHRONION_GN:-$(command -v gn || true)}"
[ -n "$GN" ] || die "gn not found; run scripts/setup_env.sh"
CLANG_BASE="${CHRONION_CLANG_BASE:-}"
[ -n "$CLANG_BASE" ] || die "CHRONION_CLANG_BASE unset; run scripts/setup_env.sh"
command -v ninja >/dev/null 2>&1 || die "ninja not found"

ARGS_FILE="$REPO_ROOT/args/v8.gn"
[ -f "$ARGS_FILE" ] || die "missing $ARGS_FILE"

CLANG_BIN="$CLANG_BASE/bin/clang"
[ -x "$CLANG_BIN" ] || CLANG_BIN="$CLANG_BASE/bin/clang.exe"
# clang_version is not the compiler's version string: gn composes
# <clang_base_path>/lib/clang/<clang_version> from it and expects that directory
# to hold the resource headers (include/stddef.h and friends), which metagen
# parses. A hermetic Chromium clang names that directory after the full version;
# a distro clang truncates it (Ubuntu 20.1.8 ships lib/clang/20). Ask the driver.
RESOURCE_DIR="$("$CLANG_BIN" -print-resource-dir 2>/dev/null || true)"
if [ -n "$RESOURCE_DIR" ] && [ -d "$RESOURCE_DIR/include" ]; then
  # Derive the base from the resource dir instead of trusting a prefix guess:
  # <base>/lib/clang/<version> is exactly what gn recomposes, and on macOS the
  # resource dir lives under the Xcode toolchain, not under /usr, so a guessed
  # base produced ../../../usr/lib/clang/21/include and ninja stopped.
  CLANG_VERSION="$(basename "$RESOURCE_DIR")"
  # An explicitly configured base wins when it really holds the resource
  # headers: the resource dir resolves symlinks and junctions, which on Windows
  # turns a space-free C:/llvm back into "C:/Program Files/LLVM" and breaks the
  # unquoted -libpath: gn emits.
  if [ -z "${CHRONION_CLANG_BASE:-}" ] ||
     [ ! -d "$CLANG_BASE/lib/clang/$CLANG_VERSION/include" ]; then
    # <base>/lib/clang/<version> is the layout gn recomposes, so the base is
    # three levels up from the resource dir, not two.
    CLANG_BASE="$(cd "$RESOURCE_DIR/../../.." && pwd)"
    # Under Git Bash, pwd yields /c/... which gn cannot use; ask cygpath for
    # the mixed form (C:/...) when it exists.
    if command -v cygpath >/dev/null 2>&1; then
      CLANG_BASE="$(cygpath -m "$CLANG_BASE")"
    fi
  fi
else
  CLANG_VERSION="$("$CLANG_BIN" -dumpversion)"
fi
GN_ARGS="$(cat "$ARGS_FILE")
clang_base_path = \"$CLANG_BASE\"
clang_version = \"$CLANG_VERSION\"
"
# Xcode's toolchain has no bin/llvm-ar, so gn's alink fails with exit 127 on the
# first archive. gn only accepts an "ar" argument where it is declared, and
# passing it elsewhere trips --fail-on-unused-args, so satisfy the path gn
# already composes instead of overriding the tool.
if [ ! -x "$CLANG_BASE/bin/llvm-ar" ]; then
  # Prefer an llvm-ar: gn's alink passes -T -D, which Apple's ar does not take.
  AR_BIN=""
  for candidate in "$(command -v llvm-ar || true)" \
                   /opt/homebrew/opt/llvm/bin/llvm-ar \
                   /usr/local/opt/llvm/bin/llvm-ar \
                   "$(command -v ar || true)" /usr/bin/ar; do
    if [ -n "$candidate" ] && [ -x "$candidate" ]; then AR_BIN="$candidate"; break; fi
  done
  if [ -n "$AR_BIN" ]; then
    mkdir -p "$CLANG_BASE/bin" 2>/dev/null || true
    ln -sf "$AR_BIN" "$CLANG_BASE/bin/llvm-ar" 2>/dev/null \
      || sudo ln -sf "$AR_BIN" "$CLANG_BASE/bin/llvm-ar" 2>/dev/null || true
    log "no llvm-ar under $CLANG_BASE; linked $AR_BIN into place"
  fi
fi

# metagen parses V8 through libclang with the host's system headers. That works
# on Linux and not on the other hosts: Windows hands the MSVC STL to clang-cl
# without the C++20 standard flag (no std::optional, a lambda inside a constant
# expression), and macOS parses SDK libc++ headers the pip libclang cannot read
# ("'_Tp' does not refer to a value" in __type_traits). Torque generates the
# same instance types and layouts, so every non-Linux host builds without it.
if [ "$HOST_OS" != "linux" ]; then
  GN_ARGS="$GN_ARGS
v8_use_metagen = false
"
  log "$HOST_OS host: building with v8_use_metagen=false"
else
  # Non-Linux hosts point metagen at the pip libclang instead of a bundled one.
  if [ -s "$REPO_ROOT/.chronion-tools/metagen.gn" ]; then
    GN_ARGS="$GN_ARGS
$(cat "$REPO_ROOT/.chronion-tools/metagen.gn")"
  fi
fi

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

# gn writes thin archives (!<thin>) for the static libraries, and Apple's ar
# cannot list one: `ar t` exits 1, which pack_archives.py reads as a broken
# archive. llvm-ar reads both flavours, but Homebrew's LLVM is keg-only, so
# `llvm-ar` is not on PATH on a macOS runner. Resolve a real llvm-ar -- the one
# linked into the toolchain above, or Homebrew's keg path -- before falling
# back to ar.
AR_TOOL="$(command -v llvm-ar || true)"
if [ -z "$AR_TOOL" ]; then
  for candidate in "$CLANG_BASE/bin/llvm-ar" \
                   /opt/homebrew/opt/llvm/bin/llvm-ar \
                   /usr/local/opt/llvm/bin/llvm-ar; do
    if [ -x "$candidate" ]; then AR_TOOL="$candidate"; break; fi
  done
fi
[ -n "$AR_TOOL" ] || AR_TOOL="$(command -v ar || true)"
OBJ_ARCHIVE="$OUT/obj/libv8_objects.a"
[ -f "$OBJ_ARCHIVE" ] || OBJ_ARCHIVE="$(find "$OUT" -name 'libv8_objects.a' -print -quit || true)"
if [ -z "$OBJ_ARCHIVE" ] || [ ! -f "$OBJ_ARCHIVE" ]; then
  # v8 is a source_set in this tree, so nothing archives its objects; do it here
  # from the object list ninja already produced. The archive is the layer's
  # linkable payload, so it has to exist.
  log "v8 is a source_set; archiving its objects"
  OBJ_ARCHIVE="$OUT/obj/libv8_objects.a"
  RSP="$OUT/v8_objects.rsp"
  mkdir -p "$OUT/obj"
  if [ "$HOST_OS" = "windows" ]; then
    # llvm-ar records basenames only, so tooling has to be filtered out of the
    # member list: path rules still see directories here, and the basename
    # dedupe keeps the library copy of the generator-only objects.
    ninja -C "$OUT" -t inputs v8 \
      | grep -E "(^|/)[^/]+\.${OBJ_EXT}\$" | grep -v '^\.\./' | sort -u \
      | grep -vE '/(src/torque/ls|src/wasm/fuzzing|test/fuzzer)/' \
      | grep -vE "/(mksnapshot|snapshot-empty|generate-bytecodes-builtins-list|trap-fuzzer|test-torque-tq|test-torque-tq-csa|implementation-visitor|torque-parser|torque-compiler|torque)\.${OBJ_EXT}\$" \
      | awk -F/ '!seen[$NF]++' > "$RSP"
  else
    ninja -C "$OUT" -t inputs v8 \
      | grep -E "(^|/)[^/]+\.${OBJ_EXT}\$" | grep -v '^\.\./' | sort -u > "$RSP"
  fi
  [ -s "$RSP" ] || die "ninja -t inputs v8 listed no objects"
  [ -n "$AR_TOOL" ] || die "no ar available to archive v8 objects"
  # Apple's ar has no @response-file support (it reads "@..." as a filename);
  # llvm-ar and GNU ar do, and Windows needs them for the long member list.
  if "$AR_TOOL" --version 2>/dev/null | grep -qiE 'llvm|GNU ar'; then
    ( cd "$OUT" && "$AR_TOOL" -crs "$OBJ_ARCHIVE" "@$RSP" )
  else
    ( cd "$OUT" && "$AR_TOOL" -crs "$OBJ_ARCHIVE" $(cat "$RSP") )
  fi
  info "archived $(wc -l < "$RSP") objects"
fi

if [ "$HOST_OS" = "windows" ]; then
  # The member list was already filtered, so the archive is shipped as built.
  cp "$OBJ_ARCHIVE" "$DEST/lib/libv8_objects.a"
  for lib in $(find "$OUT" \( -name 'v8_libbase.*' -o -name 'v8_libplatform.*' \) \
                 | grep -E '\.(lib|a)$' || true); do
    cp "$lib" "$DEST/lib/$(basename "$lib")"
  done
  info "copied $(ls -1 "$DEST/lib" | wc -l) libraries"
else
  # --ar must be the resolved absolute path: pack_archives.py's own llvm-ar
  # fallback looks the tool up by bare name on PATH, which misses the keg-only
  # macOS install and leaves thin archives unreadable.
  python3 "$REPO_ROOT/scripts/pack_archives.py" --dest "$DEST/lib" \
    --ar "$AR_TOOL" \
    "$OBJ_ARCHIVE" \
    "$OUT/obj/v8/libv8_libbase.a" \
    "$OUT/obj/v8/libv8_libplatform.a"
fi

SNAPSHOT="$(find "$OUT" -name 'snapshot_blob.bin' -print -quit || true)"
[ -n "$SNAPSHOT" ] || die "snapshot_blob.bin not produced"
cp "$SNAPSHOT" "$DEST/lib/snapshot_blob.bin"

cp -R "$REPO_ROOT/v8/include/." "$DEST/include/"
V8CONFIG="$(find "$OUT" -name v8config.h -print -quit || true)"
[ -n "$V8CONFIG" ] && cp "$V8CONFIG" "$DEST/include/v8config.h"

cat > "$DEST/manifest.txt" <<MANIFEST
layer=v8
source=chronion-dev/v8
targets=v8 v8_libbase v8_libplatform v8_snapshot
gn_args_sha256=$(printf '%s' "$GN_ARGS" | { sha256sum 2>/dev/null || shasum -a 256; } | cut -d' ' -f1)
ninja_jobs=$JOBS
built_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)
MANIFEST

log "artifact ready"
ls -l "$DEST/lib"
