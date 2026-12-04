#!/usr/bin/env python3
"""Reads `git ls-remote --tags` from stdin and prints the newest DELOS Linux preview tag (preview-N, highest N)."""
import re
import sys

best = None
for line in sys.stdin:
    m = re.search(r"refs/tags/(preview-(\d+))$", line.strip())
    if m and (best is None or int(m.group(2)) > best[1]):
        best = (m.group(1), int(m.group(2)))
if best is None:
    sys.exit("no preview-N tag found upstream")
print(best[0])
