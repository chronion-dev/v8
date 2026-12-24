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

log "dropping clang flags this tree's compiler does not know"
python3 - "$REPO_ROOT" <<'PY'
import sys

root = sys.argv[1]
edits = [
    (
        "build/config/compiler/BUILD.gn",
        """    if (!is_wasm) {
      if (!is_win) {
        cflags += [ "-fdiagnostics-show-inlining-chain" ]
      } else {
        # Combine after https://github.com/llvm/llvm-project/pull/192241
        cflags += [ "/clang:-fdiagnostics-show-inlining-chain" ]
      }
    }
""",
        "",
    ),
    (
        "build/config/compiler/BUILD.gn",
        """    if (!is_wasm) {
      cflags += [ "-fno-lifetime-dse" ]
    }
""",
        "",
    ),
    (
        "build/config/sanitizers/sanitizers.gni",
        """        # Prevents `__has_feature(undefined_behavior_sanitizer)`
        # from evaluating true. Configs defined here are intended to
        # be usable even in release builds, i.e. as widely as possible.
        # It's important not to have full-on UBSan workarounds activate
        # just because we built support for a specific sanitizer.
        "-fsanitize-ignore-for-ubsan-feature=${invoker.sanitizer}",
""",
        "",
    ),
]
for name, old, new in edits:
    path = "%s/%s" % (root, name)
    text = open(path).read()
    if old in text:
        open(path, "w").write(text.replace(old, new, 1))
        print("    %s: removed" % name)
    else:
        print("    %s: already removed" % name)
PY

log "making //build/config/clang/BUILD.gn tolerate a system clang layout"
python3 - "$REPO_ROOT/build/config/clang/BUILD.gn" <<'PY'
import sys

path = sys.argv[1]
text = open(path).read()
old = """      _lib_file = "${_prefix}clang_rt.${_libname}${_suffix}.${_ext}"
      libs = [ "$_clang_lib_dir/$_dir/$_lib_file" ]"""
new = """      _lib_file = "${_prefix}clang_rt.${_libname}${_suffix}.${_ext}"
      _lib_path = "$_clang_lib_dir/$_dir/$_lib_file"
      # Chronion: a distro clang keeps its runtimes under a different directory
      # name than Chromium's hermetic one (Ubuntu uses lib/linux/) and its driver
      # locates them itself, so only add the explicit path when it exists.
      if (exec_script("//build/gn_file_exists.py", [ _lib_path ], "value")) {
        libs = [ _lib_path ]
      }"""
if old in text:
    open(path, "w").write(text.replace(old, new))
    print("    runtime paths made conditional")
else:
    print("    already conditional")
PY

log "making //build/find_depot_tools.py tolerate a missing depot_tools"
python3 - "$REPO_ROOT/build/find_depot_tools.py" <<'PY'
import sys

path = sys.argv[1]
text = open(path).read()
old = "import breakpad  # noqa: E402, F401\n"
new = ("try:\n"
       "  import breakpad  # noqa: E402, F401\n"
       "except ImportError:\n"
       "  # Chronion: depot_tools is not part of this tree, and only Windows\n"
       "  # toolchain lookups import this module.\n"
       "  breakpad = None\n")
if old in text:
    open(path, "w").write(text.replace(old, new))
    print("    import guarded")
else:
    print("    already guarded")
PY

log "dropping libc++ module maps from //build/config/BUILDCONFIG.gn"
python3 - "$REPO_ROOT/build/config/BUILDCONFIG.gn" <<'PY'
import sys

path = sys.argv[1]
text = open(path).read()
old = """      if (!defined(use_libcxx_modules)) {
        use_libcxx_modules = is_clang
      }"""
new = """      if (!defined(use_libcxx_modules)) {
        # Chronion: this tree links the system libstdc++, so libc++'s module
        # map is never used and //buildtools/third_party/libc++ is absent.
        use_libcxx_modules = false
      }"""
if old in text:
    open(path, "w").write(text.replace(old, new))
    print("    use_libcxx_modules forced off")
else:
    print("    already off")
PY

log "adapting BUILD.gn files (no test/ tree, no fuzzers, no gtest)"
for gn_file in $(find v8 third_party -name BUILD.gn | sort); do
  printf '    %s\n' "$gn_file"
  python3 "$REPO_ROOT/scripts/patch_v8_build_gn.py" "$REPO_ROOT/$gn_file" | sed 's/^    /      /'
done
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

log "silencing unused-macro lint in torque"
python3 - "$REPO_ROOT/v8/src/torque/implementation-visitor.cc" <<'PY'
import sys

path = sys.argv[1]
old = """    if (!ignore) {
      Lint("Macro '", macro->ReadableName(), "' is never used.")
          .Position(macro->IdentifierPosition());
    }
"""
new = """    // Unused-macro lint is a style check, and this tree is pruned: the torque
    // code that used the operator macros '.caller' and '==' on FrameType is
    // not here, so torque reports their definitions in frames.tq as unused and
    // the whole action exits 250. Keep walking declarables, drop the verdict.
    (void)macro;
    (void)ignore;
"""
text = open(path).read()
if old in text:
    open(path, "w").write(text.replace(old, new, 1))
    print("    removed the unused-macro lint")
else:
    print("    already patched")
PY

log "pointing the Windows toolchain at an installed SDK"
python3 - "$REPO_ROOT/build/toolchain/win/setup_toolchain.py" <<'PY'
import os
import re
import sys

path = sys.argv[1]
roots = [r"C:\Program Files (x86)\Windows Kits\10\include",
         r"C:\Program Files\Windows Kits\10\include"]
found = []
for root in roots:
    if os.path.isdir(root):
        found += [name for name in os.listdir(root)
                  if os.path.isdir(os.path.join(root, name, 'um'))]
if not found:
    print("    no Windows SDK installed here; leaving SDK_VERSION alone")
    raise SystemExit

newest = sorted(found, key=lambda v: [int(p) for p in v.split('.') if p.isdigit()])[-1]
text = open(path).read()
match = re.search(r"SDK_VERSION = '([^']+)'", text)
if not match:
    print("    SDK_VERSION not found; nothing to do")
elif match.group(1) == newest:
    print("    SDK_VERSION already %s" % newest)
else:
    # gn's setup_toolchain.py runs vcvarsall.bat with this exact version, so an
    # SDK the image does not ship aborts gn gen with 'Path ...\um ... does not
    # exist'. The checkout pins a newer SDK than windows-2022 installs.
    open(path, 'w').write(text.replace(match.group(0),
                                       "SDK_VERSION = '%s'" % newest, 1))
    print("    SDK_VERSION %s -> %s" % (match.group(1), newest))
PY

# v8-template.h forward-declares v8::CFunction but uses
# std::span<const CFunction> as a defaulted parameter. MSVC's std::span
# instantiates _Span_iterator eagerly and rejects arithmetic on the incomplete
# type ("arithmetic on a pointer to an incomplete type 'const v8::CFunction'"),
# so include the header that defines it.
python3 - "$REPO_ROOT/v8/include/v8-template.h" <<'PY'
import sys

path = sys.argv[1]
text = open(path).read()
include = '#include "v8-fast-api-calls.h"  // NOLINT(build/include_directory)\n'
if include in text:
    print("    v8-template.h already includes v8-fast-api-calls.h")
elif '#include "v8-function-callback.h"' not in text:
    print("    v8-template.h include list not recognised; nothing to do")
else:
    text = text.replace('#include "v8-function-callback.h"  // NOLINT(build/include_directory)\n',
                        '#include "v8-function-callback.h"  // NOLINT(build/include_directory)\n' + include, 1)
    text = text.replace("class CFunction;\n", "", 1)
    open(path, 'w').write(text)
    print("    v8-template.h: CFunction is now a complete type")
PY

# /prefetch-inputs only exists in recent lld-link builds; LLVM 20 treats it as
# an input file ("could not open '/prefetch-inputs'"). It is a link-speed hint,
# so dropping it costs nothing but a slightly slower link.
python3 - "$REPO_ROOT/build/config/win/BUILD.gn" <<'PY'
import sys

path = sys.argv[1]
text = open(path).read()
old = """    # Enable /prefetch-inputs to improve linking performance.
    ldflags += [ "/prefetch-inputs" ]"""
if old not in text:
    print("    /prefetch-inputs already dropped")
else:
    open(path, 'w').write(text.replace(old, "", 1))
    print("    dropped /prefetch-inputs (not understood by LLVM 20 lld-link)")
PY

# Apple's libc++ refuses std::bit_floor in a `static const` in-class
# initializer ("in-class initializer for static data member is not a constant
# expression"), and a member helper declared later in the class is not visible
# to that initializer under Apple clang either. Use a file-scope constexpr
# helper; it yields the same value with every standard library.
python3 - "$REPO_ROOT/v8/src/objects/hash-table.h" <<'PY'
import sys

path = sys.argv[1]
text = open(path).read()
old_call = """  static const uint32_t kMaxCapacity = std::bit_floor(
      (FixedArray::kMaxLength - kElementsStartIndex) / kEntrySize);"""
new_call = """  static const uint32_t kMaxCapacity = HashTableFloorPowerOfTwo(
      (FixedArray::kMaxLength - kElementsStartIndex) / kEntrySize);"""
helper = """// Floor power of two. std::bit_floor cannot be used in the in-class
// initializer below with libc++, so compute it directly.
constexpr uint32_t HashTableFloorPowerOfTwo(uint32_t length) {
  uint32_t capacity = 1;
  while (capacity <= length / 2) capacity *= 2;
  return capacity;
}

"""
anchor = "// HashTable is a subclass of FixedArray that implements a hash table"
if new_call in text and "constexpr uint32_t HashTableFloorPowerOfTwo" in text:
    print("    hash-table.h already floors kMaxCapacity without std::bit_floor")
elif old_call not in text or anchor not in text:
    print("    kMaxCapacity initializer not found; nothing to do")
else:
    text = text.replace(old_call, new_call, 1)
    text = text.replace(anchor, helper + anchor, 1)
    open(path, 'w').write(text)
    print("    hash-table.h: kMaxCapacity floored by a file-scope helper")
PY

# The checkout targets SDK 10.0.28000.0 and sets NTDDI_VERSION=NTDDI_WIN11_BR.
# An older SDK (windows-2022 ships 10.0.26100.0) has no NTDDI_WIN11_BR, so the
# macro expands to an undefined identifier and every SDK header guarded by
# NTDDI_VERSION drops out -- absl/base/internal/sysinfo.cc then dies with
# "unknown type name 'FILE_INFO_BY_HANDLE_CLASS'" (docs/windows-blocker.md).
python3 - "$REPO_ROOT/build/config/win/BUILD.gn" <<'PY'
import os
import re
import sys

path = sys.argv[1]
roots = [r"C:\Program Files (x86)\Windows Kits\10\include",
         r"C:\Program Files\Windows Kits\10\include"]
sdks = []
for root in roots:
    if os.path.isdir(root):
        for name in os.listdir(root):
            header = os.path.join(root, name, 'shared', 'sdkddkver.h')
            if os.path.isfile(header):
                sdks.append((name, header))
if not sdks:
    print("    no Windows SDK installed here; leaving NTDDI_VERSION alone")
    raise SystemExit

sdks.sort(key=lambda item: [int(p) for p in item[0].split('.') if p.isdigit()])
version, header = sdks[-1]
text = open(header, errors='replace').read()
values = {}
for name, value in re.findall(r'#define\s+(NTDDI_WIN[A-Z0-9_]+)\s+(0x[0-9A-Fa-f]+)', text):
    values[name] = int(value, 16)
if not values:
    print("    %s defines no NTDDI_WIN* constants; nothing to do" % version)
    raise SystemExit

gn = open(path).read()
match = re.search(r'"NTDDI_VERSION=(NTDDI_[A-Z0-9_]+)"', gn)
if not match:
    print("    NTDDI_VERSION define not found; nothing to do")
    raise SystemExit
current = match.group(1)
if current in values:
    print("    NTDDI_VERSION=%s is defined by SDK %s" % (current, version))
else:
    # Newest constant the installed SDK actually knows about.
    newest = max(values, key=values.get)
    open(path, 'w').write(gn.replace('"NTDDI_VERSION=%s"' % current,
                                     '"NTDDI_VERSION=%s"' % newest, 1))
    print("    NTDDI_VERSION %s -> %s (SDK %s)" % (current, newest, version))
PY

log "patches applied"
