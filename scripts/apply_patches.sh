#!/usr/bin/env bash
# SPDX-License-Identifier: BSD-3-Clause
#
# Idempotent patches that make the distilled tree build outside Chromium.
#
# Everything here is guarded by a marker or a content check, so running it twice
# changes nothing.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

log()  { printf '\n==> %s\n' "$*"; }
info() { printf '    %s\n' "$*"; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }

log "dropping the torque test translation unit"
if grep -q '"test/torque/test-torque.tq"' v8/BUILD.gn; then
  # The audit (docs/v8-binary-audit.md, M5Devs/Chronion) shows this file only
  # exists to satisfy run_torque and then leaks 862 KB of test code into
  # libv8_objects.a. The tree ships no v8/test/ at all.
  python3 - "$REPO_ROOT/v8/BUILD.gn" <<'PY'
import sys
path = sys.argv[1]
lines = open(path).read().splitlines(True)
out = [l for l in lines if '"test/torque/test-torque.tq"' not in l]
assert len(out) == len(lines) - 1, "expected exactly one test-torque.tq entry"
open(path, "w").writelines(out)
PY
  info "removed test/torque/test-torque.tq from torque_files"
else
  info "already removed"
fi
rm -rf v8/test

log "installing the llvm-libc shared math shim"
SHIM_DIR="third_party/llvm-libc/src/shared"
mkdir -p "$SHIM_DIR"
install -m 0644 shims/llvm_libc_shared_math.h "$SHIM_DIR/math.h"
info "$SHIM_DIR/math.h"

log "providing a //third_party/llvm-libclang target"
if [ ! -f third_party/llvm-libclang/BUILD.gn ]; then
  mkdir -p third_party/llvm-libclang
  cat > third_party/llvm-libclang/BUILD.gn <<'GN'
# Minimal stand-in for Chromium's llvm-libclang package.
# scripts/fetch_deps.sh unpacks the prebuilt bindings + libclang.so here.

group("llvm-libclang") {
  data = [
    "bindings/python/clang/__init__.py",
    "bindings/python/clang/cindex.py",
    "lib/libclang.so",
  ]
}
GN
  info "created third_party/llvm-libclang/BUILD.gn"
else
  info "third_party/llvm-libclang/BUILD.gn already present"
fi

log "checking the vendored dependencies"
for f in third_party/simdutf/simdutf.cpp third_party/simdutf/simdutf.h \
         third_party/zlib/BUILD.gn third_party/inspector_protocol/BUILD.gn \
         third_party/abseil-cpp/BUILD.gn third_party/fp16/BUILD.gn \
         third_party/highway/BUILD.gn; do
  [ -f "$f" ] || die "missing $f"
done
info "all vendored build files present"

log "patches applied"
