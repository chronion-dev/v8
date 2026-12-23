#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-3-Clause
"""gn helper: print true when the given path exists.

gn has no file-existence builtin, and Chromium's build files assume the
hermetic clang layout it ships. A system clang keeps its runtimes somewhere
else, so //build/config/clang/BUILD.gn asks this script before adding an
explicit runtime library path.
"""

import os
import sys

print("true" if os.path.exists(sys.argv[1]) else "false")
