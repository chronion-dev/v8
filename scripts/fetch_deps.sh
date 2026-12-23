#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-3-Clause
#
# Fetch the handful of external dependencies V8's BUILD.gn references.
#
# Deliberately NOT a Chromium checkout: this script clones four small upstream
# repositories and downloads one clang binding tarball. Nothing else.
#
#   third_party/fp16/src          Maratyszcza/FP16      (pinned, from the tree DEPS)
#   third_party/highway/src       google/highway        (pinned, from the tree DEPS)
#   third_party/abseil-cpp/absl   abseil-cpp LTS        (for //third_party/abseil-cpp:absl)
#   third_party/llvm-libc/src     shim only, see shims/ (18 shared::* double symbols)
#   third_party/llvm-libclang     libclang for metagen  (GCS tarball, sha256 pinned)
#
# zlib and inspector_protocol ship inside this repository already.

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

FP16_REV="782eea126dc5c755827be751a099eb01826175cf"
FP16_URL="https://chromium.googlesource.com/external/github.com/Maratyszcza/FP16.git"
HIGHWAY_REV="2607d3b5b0113992fe84d3848859eae13b3b52c1"
HIGHWAY_URL="https://chromium.googlesource.com/external/github.com/google/highway.git"
ABSEIL_REV="20240722.1"
ABSEIL_URL="https://github.com/abseil/abseil-cpp.git"
LIBCLANG_URL="https://storage.googleapis.com/chromium-browser-clang/Linux_x64/rust-libclang-8a9dd7abdf013ec10cfeaaa3685feba18ef1c90c-6-llvmorg-24-init-14453-ge063be79.tar.xz"
LIBCLANG_SHA="693fd176a27508efb6cbc06b7db9c64abfc19497664dbaf4a9f4d489b8b4239a"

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
  git -C "$dest" fetch -q --depth 1 origin "$rev"
  git -C "$dest" checkout -q FETCH_HEAD
  info "fetched  $dest @ ${rev:0:12}"
}

command -v git >/dev/null 2>&1 || die "git is required"

log "fp16"
clone_at "$FP16_URL" "$FP16_REV" "$REPO_ROOT/third_party/fp16/src"

log "highway"
clone_at "$HIGHWAY_URL" "$HIGHWAY_REV" "$REPO_ROOT/third_party/highway/src"

log "abseil-cpp"
clone_at "$ABSEIL_URL" "$ABSEIL_REV" "$REPO_ROOT/third_party/abseil-cpp/absl"

log "llvm-libc shared math shim"
SHIM_DIR="$REPO_ROOT/third_party/llvm-libc/src/shared"
mkdir -p "$SHIM_DIR"
install -m 0644 "$REPO_ROOT/shims/llvm_libc_shared_math.h" "$SHIM_DIR/math.h"
info "installed third_party/llvm-libc/src/shared/math.h"

log "llvm-libclang (for tools/metagen)"
if [ -f "$REPO_ROOT/third_party/llvm-libclang/lib/libclang.so" ] && [ "$FORCE" = 0 ]; then
  info "present  third_party/llvm-libclang"
else
  tmp="$(mktemp -d)"
  curl -fsSL "$LIBCLANG_URL" -o "$tmp/libclang.tar.xz"
  echo "$LIBCLANG_SHA  $tmp/libclang.tar.xz" | sha256sum -c - >/dev/null \
    || die "llvm-libclang checksum mismatch"
  mkdir -p "$REPO_ROOT/third_party/llvm-libclang"
  tar -xJf "$tmp/libclang.tar.xz" -C "$REPO_ROOT/third_party/llvm-libclang" --strip-components=1
  rm -rf "$tmp"
  info "extracted third_party/llvm-libclang"
fi

log "dependencies ready"
