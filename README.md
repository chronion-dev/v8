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

> **New to V8 builds?** Start with
> **[Building Chronion V8, and choosing a profile](docs/BUILD_AND_PROFILES.md)** —
> it covers whether you should build at all, realistic hardware and disk needs,
> what each feature costs, and copy-paste `full` and `lite` profiles.

## What is in the tree

| Path | Origin | Notes |
| --- | --- | --- |
| `v8/` | Chromium `v8/` @ V8 `13c7e3135187c1b0c7344e42529fbc27ba0e47f1` | distilled, 80 MB |
| `build/`, `build_overrides/` | Chromium | GN configuration only, no code |
| `third_party/simdutf`, `third_party/zlib`, `third_party/inspector_protocol` | Chromium | vendored, complete |
| `third_party/{fp16,highway,abseil-cpp,llvm-libc,llvm-libclang}/BUILD.gn` | Chromium | build files only; sources come from `scripts/fetch_deps.sh` |
| `args/v8.gn` | Chronion | the audited build args |
| `shims/llvm_libc_shared_math.h` | Chronion | 18 `LIBC_NAMESPACE::shared::*` libm forwarders |
| `cmake/`, `pkgconfig/` | Chronion | consume the layer without GN |
| `scripts/` | Chronion | setup, deps, patches (`apply_patches.sh`, `patch_v8_build_gn.py`), build, archive packing (Linux/macOS/Windows) |

### Supported targets

| OS | x64 | arm64 | Notes |
| --- | --- | --- | --- |
| Linux | build target, required CI job | build target | primary |
| macOS | build target | build target (`macos-latest`) | CI job is advisory until first green |
| Windows | build target (`windows-latest`) | source only | CI job is advisory until first green |
| Android | source supported | source supported | needs an NDK toolchain from the consumer |

The tree keeps both x64 and arm64 back ends (`src/*/arm64/`, `src/codegen/shared-ia32-x64`,
`src/base/cpu/cpu-arm.cc`, the arm numeric helpers) and the platform layer for
Linux/POSIX, Windows, macOS and Android:

* `src/base/platform/platform-{linux,posix,posix-time,win32,darwin}.cc`
* `src/base/debug/stack_trace_{posix,win32,macos,android}.cc`
* `src/trap-handler/handler-{inside,outside}-{posix,win}.cc`, `handler-outside-simulator.cc`
* `src/diagnostics/etw-*-win.{cc,h}`
* `src/snapshot/embedded/embedded-file-writer{,-interface}.{cc,h}`

### Explicitly dropped targets

Legacy or unavailable operating systems: **AIX, z/OS, Solaris, FreeBSD,
OpenBSD, Fuchsia**. Legacy or unavailable architectures: **MIPS/MIPS64, RISC-V,
PPC/PPC64, S390/S390x, Loong64**, plus standalone 32-bit **ia32** (only
`src/codegen/shared-ia32-x64` survives, because x64 uses it). Their platform
files, `stack_trace_*`, trap handlers and embedded-file writers are gone, so a
build for any of those targets needs the upstream sources restored.

### What else was dropped from `v8/`

* `docs/`, `infra/`, `bazel/`, `samples/`, `benchmarks/`, `custom_deps/`,
  `agents/`, `test/` — including `test/torque/test-torque.tq`, whose only job was
  to satisfy `run_torque` and then leak 862 KB of test code into the archive
  (`scripts/apply_patches.sh` deletes the `torque_files` entry);
* `v8/.git`, so no upstream history is dragged along.

Kept on purpose: `include/`, `src/`, `gni/`, `BUILD.gn`, every `*.gni`, and all
of `tools/` — `v8/BUILD.gn` runs `tools/metagen`, `tools/snapshot`,
`tools/compare_torque_output.py`, `tools/gen-postmortem-metadata.py`,
`tools/run.py` and reads `tools/builtins-pgo/profiles`.

## Build

Compilation happens in GitHub Actions only; nothing here compiles on a laptop
unless you ask it to. The scripts are portable across Linux, macOS and Windows
(Git Bash); `setup_env.sh` picks the matching gn CIPD package and clang base.

```bash
./scripts/setup_env.sh      # gn v2614 (git_revision:ed7fee04...), clang, ninja
./scripts/fetch_deps.sh     # fp16, highway, abseil-cpp, llvm-libclang, llvm-libc shim
./scripts/apply_patches.sh  # torque test removal, shims, llvm-libclang target
./scripts/build_v8.sh       # gn gen + ninja v8 v8_libbase v8_libplatform v8_snapshot
```

`setup_env.sh` writes `.chronion-tools/env.sh` with `CHRONION_HOST_OS`,
`CHRONION_GN` and `CHRONION_CLANG_BASE`. `build_v8.sh` sources it and packs the
result into `dist/`.

Platform-scoped behaviour:

* **Linux only** — `LD_LIBRARY_PATH`/`LD_LIBRARY_PATH_ORIG` are cleared (a stale
  value makes V8's `metagen` segfault inside `dlopen(libclang)`), and libclang
  comes from the sha256-pinned Chromium GCS tarball.
* **macOS / Windows** — libclang comes from `pip install libclang`, and
  `fetch_deps.sh` writes `.chronion-tools/metagen.gn` with
  `v8_metagen_libclang_so` / `v8_metagen_libclang_bindings_dir` so GN uses it
  instead of a bundled package.
* **All platforms** — `shims/llvm_libc_shared_math.h` is installed at
  `third_party/llvm-libc/src/shared/math.h`. This is not a Linux hack: V8's
  `src/base/ieee754.cc` includes that header unconditionally on every OS, and
  the pruned archive ships no llvm-libc sources.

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
| Tree distilled (x64 + arm64, Linux/macOS/Windows/Android) | done |
| `gn gen` (gn 2614, same revision as CI) | **green**: 665 targets from 119 build files |
| Layer build (`v8` + libbase + libplatform + snapshot) | first attempt reached the link step; blocked on clang runtime paths, now fixed |
| macOS / Windows jobs | advisory (`continue-on-error`); both now reach `gn gen` |
| Archive packing and leak assertions | implemented, unit-exercised locally, asserted in CI |

Three `workflow_dispatch` runs mapped the path to a working `gn gen`:

| Run | Blocker | Fix |
| --- | --- | --- |
| 1 | `build/config/gclient_args.gni` missing (excluded by Chromium's `build/.gitignore`, so `git add -A` skipped it) | force-added |
| 2 | `//third_party/icu/config.gni` missing, imported unconditionally by `//v8/BUILD.gn` | extracted from the archive |
| 3 | `build_with_node` undefined in `//v8/BUILD.gn` | declared in `build_overrides/build.gni` |

`gn gen` then reproduced locally with the same gn revision CI uses, which
turned a four-minute feedback loop into seconds. Everything it found is now in
the tree or in `scripts/apply_patches.sh`:

* **Standalone build mode.** `build_with_chromium` is `false`. With it `true`,
  `//v8/BUILD.gn` takes the Chromium branches and wants `//base`, Chromium's
  ICU, `partition_alloc`, and `//testing/test.gni` (through
  `//v8/third_party/fast_float`), none of which exist here.
* **No test tree.** `scripts/patch_v8_build_gn.py` drops deps on `test/` and
  `//testing/` from every `BUILD.gn` it finds, because gn resolves dep labels
  even for targets that are never built. It also trims `//v8:gn_all` and widens
  `v8_snapshot`'s visibility so the root group can depend on it.
* **Forwarding targets.** Chromium keeps `fast_float`, `dragonbox`, `fadec` and
  `disarm` at `//third_party/*`; this tree only has V8's copies under
  `//v8/third_party/*`, so `third_party/<name>/BUILD.gn` re-exports them.
* **Args that do not exist here** were pruned rather than left inert:
  `enable_pdf`, `enable_printing`, `use_dawn`, `skia_use_dawn`,
  `enable_perfetto_re2`, `use_thin_archive`, `v8_enable_etw_stack_walker`,
  `v8_enable_inspector` and `blink_symbol_level`. `build_v8.sh` runs
  `gn gen --fail-on-unused-args`, so a stale arg is a hard error, not a warning.
* **No glib, no ICU data, no partition_alloc.** `use_glib = false` removes the
  `pkg-config glib-2.0` probe, `icu_use_data_file = false` removes the
  `//third_party/icu:copy_icudata` dep, `v8_enable_partition_alloc = false`
  removes `//third_party/partition_alloc`.
* **Temporal is off.** `v8_enable_temporal_support` needs
  `third_party/rust/temporal_capi`, and Rust is off.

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
