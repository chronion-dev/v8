# Chronion V8

A standalone build of the V8 JavaScript engine, distilled out of the pruned
Chromium 143.0.7499.0 tree used by [Chronion](https://github.com/M5Devs/Chronion).
No Chromium runtime, no `content/`, `blink/`, `skia/`, `cc/`, `ui/`, `net/`,
`components/` or `base/` — just V8, the build configuration it needs, and the
handful of vendored third-party shims its `BUILD.gn` references.

The layer produced here is the one audited in
[`docs/v8-binary-audit.md`](https://github.com/M5Devs/Chronion/blob/main/docs/v8-binary-audit.md):
`v8`, `v8_libbase`, `v8_libplatform` and `v8_snapshot`, packaged as three fat
static archives plus a snapshot blob.

## What is in the tree

| Path | Origin | Notes |
| --- | --- | --- |
| `v8/` | Chromium `v8/` @ V8 `13c7e3135187c1b0c7344e42529fbc27ba0e47f1` | distilled, 77 MB |
| `build/`, `build_overrides/` | Chromium | GN configuration only, no code |
| `third_party/simdutf`, `third_party/zlib`, `third_party/inspector_protocol` | Chromium | vendored, complete |
| `third_party/{fp16,highway,abseil-cpp,llvm-libc,llvm-libclang}/BUILD.gn` | Chromium | build files only; sources come from `scripts/fetch_deps.sh` |
| `args/v8.gn` | Chronion | the audited build args |
| `shims/llvm_libc_shared_math.h` | Chronion | 18 `LIBC_NAMESPACE::shared::*` libm forwarders |
| `cmake/`, `pkgconfig/` | Chronion | consume the layer without GN |
| `scripts/` | Chronion | setup, deps, patches, build, archive packing |

### What was dropped from `v8/`

Documented so the distillation stays reproducible:

* every non-x64 architecture directory: `arm`, `arm64`, `ia32`, `mips64`,
  `riscv`, `s390`, `ppc`, `loong64` under `src/*` (the audit proves the layer
  contains exactly one architecture family, x64; `src/codegen/shared-ia32-x64`
  stays because x64 uses it);
* `docs/`, `infra/`, `bazel/`, `samples/`, `custom_deps/`, `agents/`, `test/`
  (including `test/torque/test-torque.tq`, whose only purpose was to satisfy
  `run_torque` and then leak 862 KB of test code into the archive — see
  `scripts/apply_patches.sh`);
* non-Linux platform code: `src/base/platform/platform-{win32,macos,darwin,freebsd,openbsd,solaris,fuchsia,aix,zos,starboard}*`,
  `src/base/debug/stack_trace_{win32,macos,fuchsia,android}*`,
  `src/trap-handler/handler-{inside,outside}-win*`,
  `src/snapshot/embedded/embedded-file-writer-{aix,mac,win,zos}*`;
* `v8/.git`, so no upstream history is dragged along.

Kept on purpose: `include/`, `src/`, `gni/`, `BUILD.gn`, every `*.gni`, and all
of `tools/` — `v8/BUILD.gn` runs `tools/metagen`, `tools/snapshot`,
`tools/compare_torque_output.py`, `tools/gen-postmortem-metadata.py`,
`tools/run.py` and reads `tools/builtins-pgo/profiles`.

## Build

Compilation happens in GitHub Actions only; nothing here compiles on a laptop
unless you ask it to.

```bash
./scripts/setup_env.sh      # gn v2614 (git_revision:ed7fee04...), clang, ninja
./scripts/fetch_deps.sh     # fp16, highway, abseil-cpp, llvm-libclang, llvm-libc shim
./scripts/apply_patches.sh  # torque test removal, shims, llvm-libclang target
./scripts/build_v8.sh       # gn gen + ninja v8 v8_libbase v8_libplatform v8_snapshot
```

`setup_env.sh` writes `.chronion-tools/env.sh` with `CHRONION_GN` and
`CHRONION_CLANG_BASE`. `build_v8.sh` sources it, clears `LD_LIBRARY_PATH` (a
stale value makes V8's `metagen` segfault inside `dlopen(libclang)`), and packs
the result into `dist/`:

```
dist/lib/libv8_objects.a      fat archive, tooling/test members removed
dist/lib/libv8_libbase.a
dist/lib/libv8_libplatform.a
dist/lib/snapshot_blob.bin
dist/include/                 v8's public headers + generated v8config.h
dist/manifest.txt
```

`args/v8.gn` pins `use_thin_archive = false`, so archives are real `!<arch>`
files by construction. `scripts/pack_archives.py` additionally materialises any
thin archive that still shows up and removes the members the audit flagged:

| Removed | Why |
| --- | --- |
| `test-torque-tq.o`, `test-torque-tq-csa.o` | torque test translation unit |
| `torque-{compiler,parser}.o`, `implementation-visitor.o`, `torque.o`, `src/torque/ls/*` | Torque compiler and language server, build-time only |
| `mksnapshot.o`, `snapshot-empty.o` | snapshot tool |
| `generate-bytecodes-builtins-list.o` | bytecode generator tool |
| `trap-fuzzer.o`, `src/wasm/fuzzing/*` | fuzz harnesses |
| duplicate `bytecodes.o` / `bytecode-operands.o` | same translation unit compiled for the generator tool |

The runtime `src/json/json-parser.o` is explicitly kept; only the Torque
language server's `json-parser.o` is tooling. `scripts/build_v8.sh` and the CI
verify step both assert that no Torque tooling survives.

## Consume it

CMake:

```cmake
set(CHRONION_V8_ROOT "/path/to/dist")
find_package(ChronionV8 REQUIRED)
target_link_libraries(app PRIVATE chronion::v8 chronion::v8_libplatform)
```

pkg-config: install `pkgconfig/chronion-v8.pc.in` with
`CHRONION_V8_VERSION=143.0.7499.0` substituted, then `pkg-config --cflags --libs
chronion-v8`.

The snapshot blob is available as `ChronionV8_SNAPSHOT_BLOB`; pass it to
`v8::V8::InitializeExternalStartupData` at start-up.

## Status

| Item | State |
| --- | --- |
| Tree distilled and committed | done |
| `gn gen` against system clang | first CI run pending |
| Layer build (`v8` + libbase + libplatform + snapshot) | first CI run pending |
| Archive packing and leak assertions | implemented, exercised by CI |

The audited reference build (Chromium tree, Chromium clang) is green: 1528
objects, 175 MB of object code, 197 265 symbols, ~1 h 10 m on 4 cores. This
repository reproduces the same targets from a tree roughly 20x smaller; the
open variable is the toolchain, since Chromium's `third_party/llvm-build` is
deliberately not shipped and CI uses the distro clang instead.

## Provenance

* Source tree: `webgtk_core_draft.tar.gz` (pruned Chromium 143.0.7499.0,
  `chrome/VERSION` 143.0.7499.0), V8 `13c7e3135187c1b0c7344e42529fbc27ba0e47f1`.
* Reference build: Chronion run
  [50870306178](https://github.com/M5Devs/Chronion/actions/runs/50870306178),
  job `v8`.
* Audit: `M5Devs/Chronion` `docs/v8-binary-audit.md`, `docs/v8-objects.txt`.

## License

BSD-3-Clause, see [LICENSE](LICENSE). V8 itself keeps its own BSD-3-Clause
license in `v8/LICENSE` and `v8/LICENSE.v8`.
