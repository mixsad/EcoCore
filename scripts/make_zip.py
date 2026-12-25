#!/usr/bin/env python3
"""Create a clean ZIP from a directory tree.

Unlike ditto/Info-ZIP on macOS, Python's zipfile sets the UTF-8 filename flag
(0x800) for non-ASCII names, so "安装说明.txt" extracts correctly in Finder,
unzip, Windows Explorer and 7-Zip alike. POSIX permissions (e.g. the app
executable bit) are preserved via ZipInfo.from_file.
"""
from __future__ import annotations

import os
import sys
import zipfile


def main() -> int:
    if len(sys.argv) != 3:
        print("usage: make_zip.py <source-dir> <output.zip>", file=sys.stderr)
        return 2

    src = os.path.abspath(sys.argv[1].rstrip("/"))
    out = os.path.abspath(sys.argv[2])
    parent = os.path.dirname(src)
    top = os.path.basename(src)

    if os.path.exists(out):
        os.remove(out)

    with zipfile.ZipFile(out, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
        for root, dirs, files in os.walk(src):
            dirs.sort()
            files.sort()
            for name in dirs + files:
                full = os.path.join(root, name)
                arc = os.path.join(top, os.path.relpath(full, src))
                info = zipfile.ZipInfo.from_file(full, arc, strict_timestamps=False)
                if os.path.isdir(full):
                    zf.writestr(info, b"")
                else:
                    info.compress_type = zipfile.ZIP_DEFLATED
                    with open(full, "rb") as f:
                        zf.writestr(info, f.read())

    print(f"zip: {out} ({os.path.getsize(out)} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())