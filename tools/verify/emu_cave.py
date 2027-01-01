"""Emulate the keeptip self-recall cave of one build on real recall-XML shapes.

Usage: emu_cave.py <config.json> asm|<hex file> [build]   (build defaults to 270416)
Loads the cave bytes of that build from config.json, sets x19 (message struct with
newmsgid at +0x1c8), x20 (parser status) and x21 (libc++ std::string), runs until
the final branch back to the hook site, and reports whether newmsgid was kept and w19 = w20 ^ 1.
"""
import json
import struct
import sys

from unicorn import Uc, UC_ARCH_ARM64, UC_MODE_ARM
from unicorn.arm64_const import (UC_ARM64_REG_X19, UC_ARM64_REG_X20, UC_ARM64_REG_X21,
                                 UC_ARM64_REG_PC, UC_ARM64_REG_SP)

config_path, which = sys.argv[1], sys.argv[2]  # which: "asm" or an alternative hex file
BUILD = sys.argv[3] if len(sys.argv) > 3 else "270416"
cfg = json.load(open(config_path))
v = [x for x in cfg if x["version"] == BUILD][0]
kt = [t for t in v["targets"] if t["identifier"] == "revoke-keeptip"][0]
arm = [e for e in kt["entries"] if e["arch"] == "arm64"]
# The cave is the longest arm64 payload; the hook is the one entry that branches to it.
CAVE = int(max(arm, key=lambda e: len(e["asm"]))["addr"], 16)


def branch_target(e):
    w = int.from_bytes(bytes.fromhex(e["asm"])[:4], "little")
    off = (w & 0x3FFFFFF) - ((w & 0x2000000) << 1)
    return int(e["addr"], 16) + off * 4 if w >> 26 == 0b000101 else None


hooks = [int(e["addr"], 16) for e in arm if len(e["asm"]) == 8 and branch_target(e) == CAVE]
assert len(hooks) == 1, f"no single hook into the cave for {BUILD}: {hooks}"
RET = hooks[0] + 4
cave = bytes.fromhex([e for e in kt["entries"] if int(e["addr"], 16) == CAVE][0]["asm"])
if which != "asm":
    cave = bytes.fromhex(open(which).read().strip())

PAGE = 0x1000
code_base = CAVE & ~(PAGE - 1)
STRUCT, STR_OBJ, HEAP, STACK = 0x10000000, 0x20000000, 0x30000000, 0x40000000


def run(text, long_mode):
    mu = Uc(UC_ARCH_ARM64, UC_MODE_ARM)
    mu.mem_map(code_base, 0x2000)
    mu.mem_write(CAVE, cave)
    mu.mem_map(RET & ~(PAGE - 1), PAGE)
    mu.mem_write(RET, b"\x1f\x20\x03\xd5")  # nop
    for base in (STRUCT, STR_OBJ, HEAP, STACK):
        mu.mem_map(base, 0x100000)
    mu.mem_write(STRUCT + 0x1C8, struct.pack("<Q", 0x1122334455667788))
    data = text.encode("utf-8")
    if long_mode:
        mu.mem_write(HEAP, data)
        # libc++ long layout: ptr, size, cap|0x8000000000000000
        mu.mem_write(STR_OBJ, struct.pack("<QQQ", HEAP, len(data), (len(data) + 16) | (1 << 63)))
    else:
        assert len(data) <= 22
        buf = data + b"\0" * (23 - len(data)) + bytes([len(data)])
        mu.mem_write(STR_OBJ, buf)
    mu.reg_write(UC_ARM64_REG_X19, STRUCT)
    mu.reg_write(UC_ARM64_REG_X20, 1)
    mu.reg_write(UC_ARM64_REG_X21, STR_OBJ)
    mu.reg_write(UC_ARM64_REG_SP, STACK + 0x80000)
    mu.emu_start(CAVE, RET, count=200000)
    assert mu.reg_read(UC_ARM64_REG_PC) == RET, hex(mu.reg_read(UC_ARM64_REG_PC))
    kept = struct.unpack("<Q", mu.mem_read(STRUCT + 0x1C8, 8))[0] == 0x1122334455667788
    w19 = mu.reg_read(UC_ARM64_REG_X19) & 0xFFFFFFFF
    return kept, w19


def xml(tip):
    return ('<sysmsg type="revokemsg"><revokemsg><session>wxid_abc</session><msgid>1</msgid>'
            '<newmsgid>7383748123</newmsgid><replacemsg><![CDATA[%s]]></replacemsg></revokemsg></sysmsg>' % tip)


cases = [
    ("self zh 撤回", xml("你撤回了一条消息"), True, True),
    ("self zh 收回", xml("你收回了一条消息"), True, True),
    ("self zh 回收", xml("你回收了一条消息"), True, True),
    ("self en", xml("You recalled a message"), True, True),
    ("other zh", xml('"张三" 撤回了一条消息'), True, False),
    ("other en", xml('"Alice" recalled a message'), True, False),
    ("other zh group", xml('"李四" 撤回了一条消息，重新编辑'), True, False),
    ("short self en", "You recalled", False, True),
    ("short self zh", "你撤回了", False, True),
    ("short other", "x recalled", False, False),
    ("tail exact zh", "aaaa你撤回", False, True),
    ("too short", "你撤", False, False),
    ("empty", "", False, False),
]
bad = 0
for name, text, long_mode, want_kept in cases:
    kept, w19 = run(text, long_mode)
    ok = kept == want_kept and w19 == 0
    bad += not ok
    print("%-16s kept=%-5s w19=%d %s" % (name, kept, w19, "ok" if ok else "FAIL"))
print("FAILED" if bad else "ALL OK")
sys.exit(1 if bad else 0)
