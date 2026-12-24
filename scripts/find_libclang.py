#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
"""Print "<libclang path>\t<bindings parent dir>" for the pip-installed libclang.

The wheel layout is not stable across platforms and versions:

    <prefix>/clang/native/libclang.so        (manylinux)
    <prefix>/clang/native/libclang.dylib     (macOS)
    <prefix>/clang/native/libclang.dll       (Windows)
    <prefix>/site-packages/clang/native/...  (some venvs)

so the known spots are tried first and a bounded recursive search is the
fallback. Exits with an empty first field when nothing is found.
"""

import glob
import os
import sys

try:
    import clang
except ImportError:
    sys.exit("pip libclang is not installed")

bindings = os.path.dirname(os.path.abspath(clang.__file__))
site_packages = os.path.dirname(bindings)
prefixes = [
    os.path.join(os.path.dirname(site_packages), "clang", "native"),
    os.path.join(site_packages, "clang", "native"),
]
names = ("libclang.so*", "libclang.dylib", "libclang.dll")

found = []
for directory in prefixes:
    for name in names:
        found.extend(glob.glob(os.path.join(directory, name)))
    if found:
        break

if not found:
    for root in (site_packages, os.path.dirname(site_packages)):
        for name in names:
            found.extend(glob.glob(os.path.join(root, "**", name), recursive=True))
        if found:
            break

# metagen appends "clang/cindex.py" to the directory it is given, so hand it the
# parent of the package, not the package itself.
print((sorted(found)[0] if found else "") + "\t" + site_packages)
