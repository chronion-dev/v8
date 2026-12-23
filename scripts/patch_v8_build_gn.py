#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
"""Adapt //v8/BUILD.gn to a tree that ships no v8/test/ and no fuzzers.

gn resolves every dep label in a BUILD.gn it parses, even for targets that are
never built. Since this repository drops v8/test/, any dep on it has to go
before `gn gen` can succeed.

Only deps lists are touched. `sources` entries such as
"test/test262/data/harness/assert.js" are plain paths that gn never resolves,
and for the clusterfuzz copy targets they are the only inputs.

Idempotent: running it twice reports zero changes.
"""

import re
import sys

# "test/x", "../test/x", "../../test/x:y(toolchain)", "test:gn_all", "//testing/gmock"
TEST_LABEL = re.compile(r'"((?:[^"]*/)?test/[^"]*|test:[^"]*|//testing/[^"]*)"')
DEP_LIST_START = re.compile(r"^\s*(deps|public_deps|data_deps|group_deps)\s*\+?=\s*\[")
OTHER_LIST_START = re.compile(
    r"^\s*(sources|public|inputs|outputs|data|visibility)\s*\+?=\s*\[")
TORQUE_TEST = '"test/torque/test-torque.tq"'
GN_ALL_DROPS = ('    ":v8_fuzzers",\n', '    "test:gn_all",\n')


def drop_test_deps(lines):
    out = []
    mode = None
    removed = 0
    for line in lines:
        stripped = line.strip()
        if mode is None:
            if DEP_LIST_START.match(line):
                if TEST_LABEL.search(line) and stripped.endswith("]"):
                    # Single-line form: deps += [ "test/cctest" ]
                    indent = line[: len(line) - len(line.lstrip())]
                    out.append(indent + "# Chronion: v8/test/ is not shipped in this tree.\n")
                    removed += 1
                    continue
                mode = "deps"
                out.append(line)
                if stripped.endswith("]"):
                    mode = None
                continue
            if OTHER_LIST_START.match(line):
                mode = "other"
                out.append(line)
                if stripped.endswith("]"):
                    mode = None
                continue
        elif stripped.startswith("]"):
            mode = None
        elif mode == "deps" and TEST_LABEL.fullmatch(stripped.rstrip(",")):
            removed += 1
            continue
        elif mode == "deps" and TEST_LABEL.search(line) and stripped.endswith("]"):
            indent = line[: len(line) - len(line.lstrip())]
            out.append(indent + "# Chronion: v8/test/ is not shipped in this tree.\n")
            removed += 1
            mode = None
            continue
        out.append(line)
    return out, removed


def main():
    path = sys.argv[1] if len(sys.argv) > 1 else "v8/BUILD.gn"
    text = open(path).read()
    lines = text.splitlines(True)

    lines, removed_deps = drop_test_deps(lines)
    text = "".join(lines)

    dropped = 0
    for line in GN_ALL_DROPS:
        if line in text:
            text = text.replace(line, "")
            dropped += 1
    if dropped:
        text = text.replace(
            '  testonly = true\n\n  deps = [\n    ":d8",\n',
            '  testonly = true\n\n  # Chronion: no test/ tree and no fuzzers here.\n'
            '  deps = [\n    ":d8",\n')

    snapshot = 0
    old_vis = '    visibility = [ ":*" ]  # Targets in this file can depend on this.\n'
    new_vis = ('    # Chronion: the root //:gn_all group builds the snapshot too, so the\n'
               '    # standalone-only ":*" restriction has to be widened.\n'
               '    visibility = [\n      ":*",\n      "//:*",\n    ]\n')
    if old_vis in text:
        text = text.replace(old_vis, new_vis)
        snapshot = 1

    torque = 0
    if TORQUE_TEST in text:
        kept = [l for l in text.splitlines(True) if TORQUE_TEST not in l]
        assert len(kept) == len(text.splitlines(True)) - 1
        text = "".join(kept)
        torque = 1

    open(path, "w").write(text)
    print("    test deps removed: %d, gn_all entries dropped: %d, "
          "snapshot visibility: %d, torque test: %d"
          % (removed_deps, dropped, snapshot, torque))
    return 0


if __name__ == "__main__":
    sys.exit(main())
