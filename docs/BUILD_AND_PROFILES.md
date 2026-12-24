# Building Chronion V8, and choosing a profile

A plain-English guide for someone who has never built V8 or Chromium before.
No prior GN, Chromium or compiler-internals knowledge is assumed.

**Short version:** download the release. Build from source only if you have a
reason to. Everything below explains the "why" and the "how much".

---

## 1. Quick start: should you even build from source?

### Probably not — use the release

Every tagged release on this repository ships a ready-to-link build:

| File | What it is |
| --- | --- |
| `lib/libv8_objects.a` | the engine itself |
| `lib/libv8_libbase.a` | V8's small platform/utility layer |
| `lib/libv8_libplatform.a` | the default platform (threads, task runners, tracing) |
| `lib/snapshot_blob.bin` | the pre-built start-up snapshot |
| `include/` | the public headers, including the generated `v8config.h` |
| `manifest.txt` | which targets, which GN args, when it was built |

Downloading and unzipping it takes seconds. A source build takes hours. Unless
one of the cases below applies, use the release and go straight to
[`README.md`](../README.md#consume-it) or to section 5 of this page.

### Build from source when you need to

| You want to… | Build from source? |
| --- | --- |
| Embed V8 in an app, on a supported platform | No — use the release |
| Ship a smaller V8 (no Wasm, no DevTools, no ICU) | Yes — see the `lite` profile |
| Use flags nobody has published a build for | Yes |
| Port to a platform we do not publish (e.g. a new OS or a custom libc) | Yes |
| Work on this repository itself | Yes |
| Learn how a JS engine is put together | Yes, but expect a long first build |

---

## 2. Build requirements, honestly

### Size on disk

| Thing | Size |
| --- | --- |
| This repository, full clone | **~19 MB** (19,586 KB as reported by GitHub) |
| The same for a full Chromium checkout | **~65 GB** |
| A build tree plus objects for one platform | plan for **~15 GB** of free space |

That contrast is the whole point of this repository: the distilled tree carries
V8 and the GN files it needs, not the browser around it.

### Hardware

| | "Potato" (works, slowly) | Comfortable |
| --- | --- | --- |
| CPU cores | 2 | 8–16 |
| RAM | 8 GB (link steps get tight) | 32 GB |
| Free disk | 20 GB | 60 GB |
| Cold build time | 4–6 hours | 25–45 minutes |

The numbers in the right column are what CI sees on a 4-core GitHub Actions
runner: **108 minutes** for `linux-x64` in the verified run, compiling 1,656
ninja edges. That run is the reference point for "why is this slow?" — see the
end of this section.

### Tools

| Tool | Version / note |
| --- | --- |
| `gn` | **v2614** — `scripts/setup_env.sh` installs this exact pin |
| Clang | a normal LLVM/Clang toolchain; Apple's Xcode clang works on macOS |
| `ninja` | any recent version |
| Python 3 | used by the generator scripts (`torque`, `metagen`, patching) |
| `lld` and `llvm-ar` | `lld` for linking on macOS; `llvm-ar` must be a real LLVM archiver, not Apple's `ar` |
| third-party sources | `scripts/fetch_deps.sh` clones them (abseil, fp16, highway, dragonbox, fast_float, …) |

You do **not** need to install the vendored dependencies by hand, and you do not
need `depot_tools` or a `gclient` sync.

### Platform status today

| Platform | State | Detail |
| --- | --- | --- |
| `linux-x64` | **verified green** | run [51519654746](https://github.com/chronion-dev/v8/actions/runs/51519654746): `[1656/1656]`, 1,642 objects archived, 108 min |
| `macos-arm64` | in progress | builds for a while, then stops in `v8/src/objects/hash-table.h` (`std::bit_floor` in an in-class initializer is rejected by libc++) |
| `windows-x64` | **verified green** | run [51614455190](https://github.com/chronion-dev/v8/actions/runs/51614455190): `[1664/1664]`, 1,619 objects archived, 128 files, 71 min |

`windows-x64` now builds end to end. `macos-arm64` compiles the whole engine
and is being brought up through archive packaging; the tree itself is fine, and
what remains is per-platform toolchain and archive handling.

### Why the first build is slow

Two reasons, both visible in the audit:

1. **Huge generated C++ files.** Turboshaft and Maglev are template-heavy
   compilers; single translation units reach 3.8 MB of object code
   (`turbolev-frontend-pipeline.o`, 3,798,992 B). Clang spends minutes per file
   at `-O2`.
2. **A lot of files.** 1,528 objects in the final archive, 1,656 ninja edges.

Nothing is wrong when the first build takes an hour; later builds only recompile
what changed.

---

## 3. V8 features, explained simply

Think of V8 as a small factory. Some departments make the product fast, some add
optional services, some exist only for the people building the factory. You can
close departments you do not need.

Sizes below are **object bytes measured on the audited `linux-x64` build**
(1,528 members, 175,015,496 B of object code in total), taken from
[`docs/v8-binary-audit.md`](https://github.com/M5Devs/Chronion/blob/main/docs/v8-binary-audit.md).
"MB" means decimal megabytes.

| Feature | Plain-English analogy | Objects | Size | GN flag | Keep or drop? |
| --- | --- | ---: | ---: | --- | --- |
| **TurboFan** | The veteran speed expert: watches which functions run hot and rewrites them into fast machine code. | 122 | 15.4 MB | built in (`v8_enable_turbofan`) | **Keep.** Without it, JS stays interpreted or barely optimized. |
| **Turboshaft** | The newer, more powerful speed expert that is gradually replacing TurboFan's back end. | 67 | 37.8 MB | `v8_enable_turboshaft` | **Keep** on 143 — it is the heaviest single cost (37.8 MB) and the biggest compile-time sink, but turning it off on V8 143 is untested; verify your test suite first. |
| **Maglev** | A quick, cheaper speed expert between the fast starter and TurboFan. | 29 | 15.8 MB | `v8_enable_maglev` | **Safe to drop** for faster cold builds. You still get Ignition → Sparkplug → TurboFan. |
| **WebAssembly** | A second language the factory can run: compiled C/C++/Rust modules. | 49 (+~12 reducers) | 8.6 MB (+~2 MB) | `v8_enable_webassembly` | **Safe to drop** if you only run JavaScript. |
| **Inspector** | The service hatch DevTools, debuggers and profilers connect to. | 45 | 3.2 MB | `v8_enable_inspector` | **Safe to drop** for production embeds without debugging. |
| **i18n / ICU** | The translation office: `Intl.*` dates, numbers, collation. | 40 | 2.5 MB | `v8_enable_i18n_support` | Already **off by default** in this tree. |
| **Temporal** | The modern `Date` replacement (`Temporal.*`). | 6 | 1.1 MB | `v8_enable_temporal_support` | Drop if you do not use `Temporal`. |

Two of the biggest single objects live in Maglev
(`turbolev-escape-analysis.o` 3,455,128 B, `maglev-compiler.o` 3,376,584 B),
which is why disabling Maglev is the cheapest large win.

### Optimization level: `-O0`, `-O1`, `-O2`

| Level | How to get it here | Cold build | Runtime speed | Use it for |
| --- | --- | --- | --- | --- |
| `-O0` | `is_debug = true` | Fastest | Slow — V8 interprets its own code too | Debugging a crash with symbols |
| `-O1` | edit the release `cflags` line in `build/config/compiler/BUILD.gn` from `"-O2"` to `"-O1"`, or use `optimize_for_size = true` for `-Os` | Much faster on the template-heavy files | Good — perfectly usable for development and embedded use | Fast iteration, size-sensitive embeds |
| `-O2` | `is_debug = false` (**our default**) | Longest | Best | Releases |

There is no first-class `-O1` switch in Chromium's GN; the two honest routes are
the one-line edit above or `optimize_for_size`.

---

## 4. Recommended profiles

### `full` — releases and maximum speed

Everything on, `-O2`. This is what the published artifacts use.

```gn
# args/v8.gn style, one flag per line
is_debug = false
symbol_level = 0
is_component_build = false
use_thin_lto = false
use_custom_libcxx = false
v8_enable_sandbox = false
enable_rust = true
# feature defaults, spelled out for clarity:
v8_enable_maglev = true
v8_enable_webassembly = true
v8_enable_inspector = true
v8_enable_temporal_support = true
v8_enable_i18n_support = false
```

### `lite` — fast first build, smaller footprint

```gn
is_debug = false
symbol_level = 0
is_component_build = false
use_thin_lto = false
use_custom_libcxx = false
v8_enable_sandbox = false
enable_rust = true
v8_enable_maglev = false            # -15.8 MB
v8_enable_webassembly = false       # -8.6 MB (+ ~2 MB of wasm reducers)
v8_enable_inspector = false         # -3.2 MB
v8_enable_temporal_support = false  # -1.1 MB
v8_enable_i18n_support = false      # -2.5 MB, already the default
# optional, for a faster cold build:
# optimize_for_size = true
```

Roughly **30 MB of object code** and a large share of the template-heavy
compilation disappear. What you give up: the mid-tier JIT, Wasm, DevTools and
`Temporal`.

### Runtime code vs. build-time leftovers

This distinction matters more than any flag above:

| Kind | Examples | Belongs in your binary? |
| --- | --- | --- |
| **Runtime JS builtins generated by Torque** | `*-tq.o`, `*-tq-csa.o`, `embedded.o` — 528 objects, 46.6 MB | **Yes, always.** These *are* the JavaScript standard library. |
| **Build-time tools and tests** | Torque compiler (`torque-*`, `implementation-visitor.o`), `mksnapshot.o`, `snapshot-empty.o`, `src/wasm/fuzzing`, `test/fuzzer`, duplicate `bytecodes.o` | **No.** About 4.4 MB of dead weight. |

The second row is already removed by `scripts/pack_archives.py` when the release
archive is built, at zero functional cost — so you get that saving for free.

---

## 5. FAQ for beginners

**Why is GN still used inside CI instead of CMake?**

GN is how V8's own build is described upstream: thousands of targets, generated
files and platform switches. Rewriting that in CMake would be a second,
divergent build system to maintain. GN is a *build-time* concern only: consumers
never touch it. You link the archives with one of the two small files in this
repository:

```cmake
# cmake/ChronionV8Config.cmake  (already in this repo)
find_package(ChronionV8 REQUIRED)          # point CHRONION_V8_ROOT at dist/
target_link_libraries(app PRIVATE chronion::v8 chronion::v8_libplatform)
```

```ini
# pkgconfig/chronion-v8.pc.in  (install with CHRONION_V8_VERSION=143.0.7499.0)
prefix=/opt/chronion-v8
Name: chronion-v8
Description: Chronion V8 layer
Version: 143.0.7499.0
Cflags: -I${prefix}/include
Libs: -L${prefix}/lib -lv8_objects -lv8_libbase -lv8_libplatform -ldl -lpthread
```

**Why is `v8` not instant to compile, even "just V8"?**

Because V8 is not small. The audited archive holds 1,528 objects and 197,265
defined symbols; Turboshaft plus TurboFan alone are 113.1 MB (64.6%) of the
object code. Most of the wall-clock time goes into a few dozen very large
template-heavy files at `-O2`, not into the number of files.

**What is the difference between the three archives and the blob?**

| Artifact | Analogy | Details |
| --- | --- | --- |
| `libv8_objects.a` | the factory itself | 1,528 members, 196,603,414 B |
| `libv8_libbase.a` | the electrical and plumbing layer | 41 members, 493,348 B |
| `libv8_libplatform.a` | the reception desk: threads, tasks, tracing | 10 members, 199,486 B |
| `snapshot_blob.bin` | a factory that is already warmed up | 345,816 B, produced by `mksnapshot` from the same objects |

Link all three, then hand `snapshot_blob.bin` to
`v8::V8::InitializeExternalStartupData` at start-up (or ship it next to the
binary). Skipping the blob means V8 has to build its heap from scratch on every
launch.

---

## Where to go next

| You want… | Read |
| --- | --- |
| to link the release | [`README.md`](../README.md#consume-it) |
| the full measured breakdown | [`docs/v8-binary-audit.md`](https://github.com/M5Devs/Chronion/blob/main/docs/v8-binary-audit.md) |
| to know how CI builds it | [`.github/workflows/build.yml`](../.github/workflows/build.yml) and `scripts/build_v8.sh` |
| the Windows blocker details | [`docs/windows-blocker.md`](windows-blocker.md) |
