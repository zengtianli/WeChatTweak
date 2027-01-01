#!/usr/bin/env python3
"""Give every file of this user on a detached, raw APFS image file to root. For root-owned.sh.

Usage: root_image.py <image>   (hdiutil create -type UDIF -layout NONE -fs APFS)

Changes only the uid/gid fields of inode records in that file's fs-tree nodes, and each node's
checksum. Group `admin` is kept, so the image's Applications folder ends up root:admin like the real one.
Files must have group staff or admin: uid + group 0 would read the same as the number of inode <uid>.
"""
import mmap
import os
import struct
import sys

BLOCK = 4096
FSTREE = 0x0E          # o_subtype
BTREE_TYPES = (2, 3)   # root / non-root node
STAFF, ADMIN = 20, 80


def checksum(block: bytes) -> int:
    low = high = 0
    for word in struct.unpack("<1022I", block[8:]):
        low += word
        high += low
    low %= 0xFFFFFFFF
    high %= 0xFFFFFFFF
    first = 0xFFFFFFFF - (low + high) % 0xFFFFFFFF
    return (0xFFFFFFFF - (low + first) % 0xFFFFFFFF) << 32 | first


def main() -> int:
    me, changed = os.getuid(), 0
    swaps = [(struct.pack("<II", me, STAFF), struct.pack("<II", 0, 0)), (struct.pack("<II", me, ADMIN), struct.pack("<II", 0, ADMIN))]
    with open(sys.argv[1], "r+b") as f, mmap.mmap(f.fileno(), 0) as image:
        for at in range(0, len(image) - BLOCK + 1, BLOCK):
            kind, subtype = struct.unpack_from("<II", image, at + 24)
            if kind & 0xFFFF not in BTREE_TYPES or subtype != FSTREE:
                continue
            block = image[at:at + BLOCK]
            if checksum(block) != struct.unpack_from("<Q", block)[0]:
                continue
            new = block
            for old, root in swaps:
                changed += new.count(old)
                new = new.replace(old, root)
            if new != block:
                image[at:at + BLOCK] = struct.pack("<Q", checksum(new)) + new[8:]
    print(f"{changed} owner fields set to root")
    return 0 if changed else 1


if __name__ == "__main__":
    sys.exit(main())
