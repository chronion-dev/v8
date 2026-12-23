#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
"""Print "<libclang path>\\t<bindings dir>" for the pip-installed libclang."""

import glob
import os
import sys

try:
    import clang
except ImportError:
    sys.exit("pip libclang is not installed")

bindings = os.path.dirname(os.path.abspath(clang.__file__))
root = os.path.dirname(os.path.dirname(bindings))
libs = sorted(glob.glob(os.path.join(root, "clang", "native", "libclang.*")))
print((libs[0] if libs else "") + "\t" + bindings)
