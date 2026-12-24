#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-3-Clause
#
# Fetch the external dependencies V8's BUILD.gn references. Not a Chromium
# checkout: four small upstream repositories plus one clang binding package.
#
#   third_party/fp16/src            Maratyszcza/FP16   (pinned from the tree DEPS)
#   third_party/highway/src         google/highway     (pinned from the tree DEPS)
#   third_party/abseil-cpp/absl     Chromium's abseil-cpp fork (see below)
#   third_party/llvm-libc/src       shim only, see shims/
#   third_party/googletest/src      headers only; v8/testing/gtest forwards to
#                                   it for FRIEND_TEST in production headers
#   third_party/llvm-libclang       libclang for metagen
#                                   Linux: Chromium GCS tarball (sha256 pinned)
#                                   macOS/Windows: pip `libclang`, passed to GN via
#                                   v8_metagen_libclang_{so,bindings_dir}
#
# zlib, simdutf and inspector_protocol ship inside this repository.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FORCE=0
while [ $# -gt 0 ]; do
  case "$1" in
    --force) FORCE=1; shift ;;
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
done

log()  { printf '\n==> %s\n' "$*"; }
info() { printf '    %s\n' "$*"; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }

HOST_OS="${CHRONION_HOST_OS:-$(uname -s | tr '[:upper:]' '[:lower:]' | sed 's/^mingw.*/windows/;s/^msys.*/windows/;s/^cygwin.*/windows/;s/^darwin.*/mac/;s/^linux.*/linux/')}"

FP16_REV="782eea126dc5c755827be751a099eb01826175cf"
FP16_URL="https://chromium.googlesource.com/external/github.com/Maratyszcza/FP16.git"
HIGHWAY_REV="2607d3b5b0113992fe84d3848859eae13b3b52c1"
HIGHWAY_URL="https://chromium.googlesource.com/external/github.com/google/highway.git"
# Chromium's fork, not upstream abseil: the per-directory BUILD.gn files in this
# tree list files Chromium added (absl/base/casts.cc is one), so an upstream
# checkout leaves those targets with no input. Verified complete: every source
# named by every absl/**/BUILD.gn exists at this revision.
ABSEIL_REV="668779a390ada1db7ef82fe598766db13a38810b"
GOOGLETEST_REV="0b656495436f57212be8700794a3d5fb14000c5f"
GOOGLETEST_URL="https://chromium.googlesource.com/external/github.com/google/googletest.git"
ABSEIL_URL="https://chromium.googlesource.com/chromium/src/third_party/abseil-cpp"
LIBCLANG_URL="https://storage.googleapis.com/chromium-browser-clang/Linux_x64/rust-libclang-8a9dd7abdf013ec10cfeaaa3685feba18ef1c90c-6-llvmorg-24-init-14453-ge063be79.tar.xz"
LIBCLANG_SHA="693fd176a27508efb6cbc06b7db9c64abfc19497664dbaf4a9f4d489b8b4239a"

# Pinned by v8/DEPS. dragonbox and fast_float are #included by src/numbers and
# src/strings, disarm/fadec by the arm64 disassembler that a macOS arm64 build
# compiles; none of them ship inside the distilled tree.
DRAGONBOX_REV="beeeef91cf6fef89a4d4ba5e95d47ca64ccb3a44"
DRAGONBOX_URL="https://chromium.googlesource.com/external/github.com/jk-jeon/dragonbox.git"
FAST_FLOAT_REV="dbeabeeb3e6791cb96994c2a7a084c36e62ccfb2"
FAST_FLOAT_URL="https://chromium.googlesource.com/external/github.com/fastfloat/fast_float.git"
DISARM_REV="2d960dae4b4fb29dba05cfc48210fbed423f3d2c"
DISARM_URL="https://chromium.googlesource.com/external/github.com/aengelke/disarm.git"
FADEC_REV="c9f78f532b9004de278489019ab2c6c28ae9746e"
FADEC_URL="https://chromium.googlesource.com/external/github.com/aengelke/fadec.git"

clone_at() {
  local url="$1" rev="$2" dest="$3"
  if [ -d "$dest/.git" ] && [ "$FORCE" = 0 ]; then
    info "present  $dest"
    return
  fi
  rm -rf "$dest"
  mkdir -p "$dest"
  git -C "$dest" init -q
  git -C "$dest" remote add origin "$url"
  git -C "$dest" fetch -q --depth 1 origin "$rev" </dev/null
  git -C "$dest" checkout -q FETCH_HEAD </dev/null
  info "fetched  $dest @ ${rev:0:12}"
}

# abseil-cpp is the one dependency whose checkout destination already contains
# tracked files: the archive ships Chromium's per-directory BUILD.gn files under
# third_party/abseil-cpp/absl/**, and upstream abseil has none. Cloning over the
# directory would delete them, so the sources are merged in instead.
merge_clone_at() {
  local url="$1" rev="$2" dest="$3"
  local marker="$dest/.chronion-deps-rev"
  if [ -f "$marker" ] && [ "$(cat "$marker")" = "$rev" ] && [ "$FORCE" = 0 ]; then
    info "present  $dest"
    return
  fi
  local tmp="${dest}.incoming"
  rm -rf "$tmp"
  mkdir -p "$tmp"
  git -C "$tmp" init -q
  git -C "$tmp" remote add origin "$url"
  git -C "$tmp" fetch -q --depth 1 origin "$rev"
  git -C "$tmp" checkout -q FETCH_HEAD
  rm -rf "$tmp/.git"
  mkdir -p "$dest"
  # The upstream repo root contains absl/, and $dest *is* that directory
  # (third_party/abseil-cpp/absl), so the contents go in directly.
  cp -R "$tmp/absl/." "$dest/"
  rm -rf "$tmp"
  printf '%s\n' "$rev" > "$marker"
  info "merged   $dest @ ${rev:0:12}"
}

command -v git >/dev/null 2>&1 || die "git is required"

log "dragonbox"
clone_at "$DRAGONBOX_URL" "$DRAGONBOX_REV" "$REPO_ROOT/third_party/dragonbox/src"

log "fast_float"
clone_at "$FAST_FLOAT_URL" "$FAST_FLOAT_REV" "$REPO_ROOT/third_party/fast_float/src"

log "disarm"
clone_at "$DISARM_URL" "$DISARM_REV" "$REPO_ROOT/third_party/disarm/src"

log "fadec"
clone_at "$FADEC_URL" "$FADEC_REV" "$REPO_ROOT/third_party/fadec/src"

# The GN targets that wrap these live under v8/third_party/<dep> and name
# src/include/... relative to themselves, so each dependency also needs a copy
# there; the root copies above serve the "third_party/<dep>/src/..." includes.
log "v8/third_party sources"
while read -r name url rev; do
  clone_at "$url" "$rev" "$REPO_ROOT/v8/third_party/$name/src"
done <<LIST
dragonbox $DRAGONBOX_URL $DRAGONBOX_REV
fast_float $FAST_FLOAT_URL $FAST_FLOAT_REV
fp16 $FP16_URL $FP16_REV
disarm $DISARM_URL $DISARM_REV
fadec $FADEC_URL $FADEC_REV
LIST

log "fp16"
clone_at "$FP16_URL" "$FP16_REV" "$REPO_ROOT/third_party/fp16/src"

log "highway"
clone_at "$HIGHWAY_URL" "$HIGHWAY_REV" "$REPO_ROOT/third_party/highway/src"

log "googletest (headers)"
clone_at "$GOOGLETEST_URL" "$GOOGLETEST_REV" "$REPO_ROOT/third_party/googletest/src"

log "abseil-cpp"
merge_clone_at "$ABSEIL_URL" "$ABSEIL_REV" "$REPO_ROOT/third_party/abseil-cpp/absl"

log "llvm-libc shared math shim"
mkdir -p "$REPO_ROOT/third_party/llvm-libc/src/shared"
install -m 0644 "$REPO_ROOT/shims/llvm_libc_shared_math.h" \
  "$REPO_ROOT/third_party/llvm-libc/src/shared/math.h"
info "installed third_party/llvm-libc/src/shared/math.h"

METAGEN_ARGS="$REPO_ROOT/.chronion-tools/metagen.gn"
mkdir -p "$(dirname "$METAGEN_ARGS")"
: > "$METAGEN_ARGS"

if [ "$HOST_OS" = "linux" ]; then
  log "llvm-libclang (Chromium GCS tarball)"
  if [ -f "$REPO_ROOT/third_party/llvm-libclang/lib/libclang.so" ] && [ "$FORCE" = 0 ]; then
    info "present  third_party/llvm-libclang"
  else
    tmp="$(mktemp -d)"
    curl -fsSL "$LIBCLANG_URL" -o "$tmp/libclang.tar.xz"
    echo "$LIBCLANG_SHA  $tmp/libclang.tar.xz" | sha256sum -c - >/dev/null \
      || die "llvm-libclang checksum mismatch"
    mkdir -p "$REPO_ROOT/third_party/llvm-libclang"
    # The tarball has no top-level directory: lib/, include/ and bindings/ are
    # at the root, and //v8/BUILD.gn wants lib/libclang.so plus
    # bindings/python/clang/*.py at exactly those paths.
    tar -xJf "$tmp/libclang.tar.xz" -C "$REPO_ROOT/third_party/llvm-libclang"
    rm -rf "$tmp"
    info "extracted third_party/llvm-libclang"
  fi
else
  log "llvm-libclang (pip libclang, $HOST_OS)"
  # Homebrew and distro pythons are marked externally managed (PEP 668), so the
  # wheel goes into a throwaway venv instead of the system interpreter.
  LIBCLANG_VENV="$REPO_ROOT/.chronion-tools/libclang-venv"
  if [ ! -x "$LIBCLANG_VENV/bin/python" ] && [ ! -x "$LIBCLANG_VENV/Scripts/python.exe" ]; then
    python3 -m venv "$LIBCLANG_VENV" || die "python3 -m venv failed"
  fi
  if [ -x "$LIBCLANG_VENV/bin/python" ]; then
    LIBCLANG_PY="$LIBCLANG_VENV/bin/python"
  else
    LIBCLANG_PY="$LIBCLANG_VENV/Scripts/python.exe"
  fi
  "$LIBCLANG_PY" -m pip install --quiet --disable-pip-version-check libclang \
    || die "pip install libclang failed"
  libclang_paths="$("$LIBCLANG_PY" "$REPO_ROOT/scripts/find_libclang.py")"
  LIBCLANG_SO="$(printf '%s' "$libclang_paths" | cut -f1)"
  LIBCLANG_BINDINGS="$(printf '%s' "$libclang_paths" | cut -f2)"
  [ -n "$LIBCLANG_SO" ] || die "pip libclang did not provide a native library"
  info "libclang: $LIBCLANG_SO"
  {
    printf '# Written by scripts/fetch_deps.sh for %s.\n' "$HOST_OS"
    printf 'v8_metagen_libclang_so = "%s"\n' "$LIBCLANG_SO"
    printf 'v8_metagen_libclang_bindings_dir = "%s"\n' "$LIBCLANG_BINDINGS"
  } > "$METAGEN_ARGS"
fi

log "dependencies ready"
