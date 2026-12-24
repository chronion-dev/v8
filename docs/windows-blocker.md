# Windows x64: open blocker

Status: gn gen succeeds, compilation starts, and the build stops in the first
abseil translation unit.

```
[5/1665] CXX obj/third_party/abseil-cpp/absl/base/base/sysinfo.obj
C:\Program Files\LLVM\bin\clang-cl.exe /c ../../third_party/abseil-cpp/absl/base/internal/sysinfo.cc ...
In file included from ../../third_party/abseil-cpp/absl/base/internal/sysinfo.cc:39:
In file included from ...\Windows Kits\10\include\10.0.26100.0\um\windows.h:176:
In file included from ...\um\winbase.h:43:
In file included from ...\um\fileapifromapp.h:20:
...\um\fileapi.h(1081,10): error: unknown type name 'FILE_INFO_BY_HANDLE_CLASS'
```

`FILE_INFO_BY_HANDLE_CLASS` is declared in `minwinbase.h`, which `winbase.h`
includes before `fileapifromapp.h` only when the SDK version macros are visible
at that point. The include chain shows it was not, so something in this tree's
Windows configuration (`_WIN32_WINNT=0x0A00`, `NTDDI_VERSION=NTDDI_WIN11_BR` in
`build/config/win/BUILD.gn`) disagrees with the SDK installed on
`windows-2022` (10.0.26100.0).

Already fixed on the way there, and worth keeping:

* `build/toolchain/win/setup_toolchain.py` pins `SDK_VERSION`; `apply_patches.sh`
  retargets it to the newest installed SDK (the checkout pins 10.0.28000.0,
  which `windows-2022` does not ship).
* `//tools/win/DebugVisualizers` is stubbed (`config("absl")` plus an empty
  `absl.natvis`) because `third_party/abseil-cpp:absl` lists it in
  `all_dependent_configs` on Windows.
* `build/util/LASTCHANGE.committime` is tracked, since
  `build/compute_build_timestamp.py` reads it and the gclient hook that would
  create it does not run here.

Next step: compare the `-D` set that reaches absl's `sysinfo.cc` with the one
Chromium passes, and either drop `NTDDI_VERSION=NTDDI_WIN11_BR` when the
installed SDK predates it, or pin `windows_sdk_version` in `args/v8.gn`.
