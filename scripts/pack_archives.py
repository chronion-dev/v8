#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
"""Pack the V8 static libraries into clean, linkable fat archives.

Two jobs:

1. Materialise thin archives. A ``!<thin>`` archive is a list of object paths
   that only resolves inside the build directory; an artifact consumer cannot
   link it. Every thin archive is expanded into a real ``!<arch>`` one.

2. Drop the build-time and test-only members the Chronion audit measured
   (M5Devs/Chronion docs/v8-binary-audit.md): the Torque compiler and language
   server, mksnapshot/snapshot-empty, the bytecode builtins generator, the wasm
   and trap fuzzers, the torque test translation unit, and byte-identical
   duplicates such as the second ``bytecodes.o``.

The runtime ``src/json/json-parser.o`` is explicitly kept: only
``src/torque/ls/json-parser.o`` is build tooling.
"""

import argparse
import os
import shutil
import subprocess
import sys
import tempfile

THIN_MAGIC = b"!<thin>\n"

# Members that never belong in a shipped library, matched by stem so that both
# ELF (.o) and COFF (.obj) members are covered. Matched against the member path
# as recorded by `ar t` (which is the source path for thin archives).
DROP_STEMS = {
    "mksnapshot",
    "snapshot-empty",
    "generate-bytecodes-builtins-list",
    "trap-fuzzer",
    "test-torque-tq",
    "test-torque-tq-csa",
    "implementation-visitor",
    "torque-parser",
    "torque-compiler",
    "torque",
}

# Directories that only exist for build tooling or tests.
DROP_PATH_PARTS = (
    "/src/torque/ls/",
    "/src/wasm/fuzzing/",
    "/test/fuzzer/",
)

# Duplicated generator-tool objects: the library copy is the first one seen.
DEDUPE_STEMS = {"bytecodes", "bytecode-operands"}

# Archiver to drive; llvm-ar handles COFF members on Windows.
AR = "ar"


def run(cmd, cwd=None):
    return subprocess.run(cmd, cwd=cwd, check=True, text=True,
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE)


def is_thin(path):
    with open(path, "rb") as fh:
        return fh.read(len(THIN_MAGIC)) == THIN_MAGIC


def member_names(path):
    # Apple's ar cannot list GNU thin archives, which is what gn writes for
    # static libraries on macOS; llvm-ar reads both flavours.
    tools = [AR] + ([] if AR == "llvm-ar" else ["llvm-ar"])
    last = None
    for tool in tools:
        try:
            out = run([tool, "t", path]).stdout
        except (OSError, subprocess.CalledProcessError) as exc:
            last = exc
            continue
        return [line.strip() for line in out.splitlines() if line.strip()]
    raise SystemExit("cannot list %s with %s: %s"
                     % (path, " or ".join(tools), last))


def should_drop(member, seen):
    # Members may be recorded with either separator; match on the slash form but
    # keep the recorded name for `ar d`.
    norm = member.replace("\\", "/")
    base = norm.rsplit("/", 1)[-1]
    stem = os.path.splitext(base)[0]
    if stem in DROP_STEMS:
        return True
    if any(part in norm for part in DROP_PATH_PARTS):
        return True
    if stem in DEDUPE_STEMS:
        # bytecodes.cc is compiled twice: once for the library and once for the
        # generate_bytecode_builtins_list tool. Keep the first occurrence.
        if stem in seen:
            return True
        seen.add(stem)
    return False


def materialise(archive, workdir):
    """Return a fat copy of `archive`, expanding thin members if needed.

    `ar x` cannot recreate the nested directories a thin archive records, so the
    members are copied into a staging tree first and re-archived by basename,
    which is the same shape ninja produces for fat archives.
    """
    if not is_thin(archive):
        return archive
    base = os.path.dirname(os.path.abspath(archive))
    stage = os.path.join(workdir, "thin")
    os.makedirs(stage, exist_ok=True)
    members = []
    for member in member_names(archive):
        src = member if os.path.isabs(member) else os.path.join(base, member)
        if not os.path.exists(src):
            src = member
        if not os.path.exists(src):
            print("warning: thin member not found: %s" % member, file=sys.stderr)
            continue
        # Flatten to the basename, the same shape ninja's own fat archives use.
        rel = os.path.basename(member)
        dest = os.path.join(stage, rel)
        if os.path.exists(dest):
            continue
        shutil.copyfile(src, dest)
        members.append(rel)
    fat = os.path.join(workdir, "fat.a")
    run([AR, "rcs", fat] + members, cwd=stage)
    return fat


def repack(archive, dest, workdir):
    src = materialise(archive, workdir)
    tmp = os.path.join(workdir, "clean.a")
    shutil.copyfile(src, tmp)
    seen = set()
    dropped = []
    for member in member_names(tmp):
        if should_drop(member, seen):
            dropped.append(member)
    if dropped:
        run([AR, "d", tmp] + dropped)
    os.makedirs(os.path.dirname(dest) or ".", exist_ok=True)
    shutil.move(tmp, dest)
    kept = member_names(dest)
    with open(dest, "rb") as fh:
        fat = fh.read(len(b"!<arch>\n")) == b"!<arch>\n"
    return kept, dropped, fat


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dest", required=True, help="output directory")
    ap.add_argument("--ar", default="ar", help="archiver to drive")
    ap.add_argument("archives", nargs="+")
    args = ap.parse_args()

    global AR
    AR = args.ar

    os.makedirs(args.dest, exist_ok=True)
    total_kept = 0
    for archive in args.archives:
        if not os.path.exists(archive):
            print("missing archive: %s" % archive, file=sys.stderr)
            return 1
        with tempfile.TemporaryDirectory() as workdir:
            kept, dropped, fat = repack(
                archive, os.path.join(args.dest, os.path.basename(archive)), workdir)
        size = os.path.getsize(os.path.join(args.dest, os.path.basename(archive)))
        total_kept += len(kept)
        print("%-22s kept %4d dropped %3d %8.1f MiB fat=%s"
              % (os.path.basename(archive), len(kept), len(dropped),
                 size / 1048576.0, fat))
        for name in dropped[:12]:
            print("    - %s" % name)
        if len(dropped) > 12:
            print("    - ... %d more" % (len(dropped) - 12))
        if not fat:
            print("error: %s is not a fat archive" % archive, file=sys.stderr)
            return 1
    print("total members kept: %d" % total_kept)
    return 0


if __name__ == "__main__":
    sys.exit(main())
