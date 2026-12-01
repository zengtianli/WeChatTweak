"""Find the x86_64 keeptip point: `call conv; mov [rbx+0x1c8], rax` right after `newmsgid` is loaded.

Usage: python3 find_intel.py <wechat.dylib>
Prints every candidate with the distance from the nearest RIP-relative reference to "newmsgid".
"""
import re
import struct
import sys

CPU_X86_64 = 0x01000007
data = open(sys.argv[1], "rb").read()
nfat = struct.unpack(">I", data[4:8])[0]
sl = None
for i in range(nfat):
    cpu, _sub, off, size, _al = struct.unpack(">iIIII", data[8 + i * 20:28 + i * 20])
    if cpu & 0xFFFFFFFF == CPU_X86_64:
        sl = data[off:off + size]
assert sl is not None, "no x86_64 slice"

ncmds = struct.unpack("<I", sl[16:20])[0]
segs, sects = [], []
p = 32
for _ in range(ncmds):
    cmd, cmdsize = struct.unpack("<II", sl[p:p + 8])
    if cmd == 0x19:
        segname = sl[p + 8:p + 24].rstrip(b"\0").decode()
        vmaddr, vmsize, fileoff, filesize = struct.unpack("<QQQQ", sl[p + 24:p + 56])
        segs.append((segname, vmaddr, vmsize, fileoff, filesize))
        nsects = struct.unpack("<I", sl[p + 64:p + 68])[0]
        for s in range(nsects):
            b = p + 72 + s * 80
            sectname = sl[b:b + 16].rstrip(b"\0").decode()
            addr, size = struct.unpack("<QQ", sl[b + 32:b + 48])
            offset = struct.unpack("<I", sl[b + 48:b + 52])[0]
            sects.append((segname, sectname, addr, size, offset))
    p += cmdsize


def fo2va(fo):
    for _n, vm, _vs, fo0, fs in segs:
        if fo0 <= fo < fo0 + fs:
            return vm + fo - fo0
    return None


text = [s for s in sects if s[0] == "__TEXT" and s[1] == "__text"][0]
cstr = [s for s in sects if s[1] == "__cstring"]
targets = []
for _seg, _sec, addr, size, offset in cstr:
    blob = sl[offset:offset + size]
    for m in re.finditer(rb"(?<=\0)newmsgid\0", blob):
        targets.append(addr + m.start())
print("newmsgid strings:", [hex(t) for t in targets])

_s, _n, taddr, tsize, toff = text
code = sl[toff:toff + tsize]
# RIP-relative lea: [REX] 8D modrm(00 reg 101) disp32
refs = []
for m in re.finditer(rb"[\x48\x4c]\x8d[\x05\x0d\x15\x1d\x25\x2d\x35\x3d]", code):
    i = m.start()
    disp = struct.unpack("<i", code[i + 3:i + 7])[0]
    va = taddr + i + 7 + disp
    if va in targets:
        refs.append(taddr + i)
print("lea refs to newmsgid:", [hex(r) for r in refs])

pat = re.compile(rb"\xe8....\x48\x89\x83\xc8\x01\x00\x00", re.S)
for m in pat.finditer(code):
    va = taddr + m.start()
    near = [r for r in refs if 0 < va - r < 0x100]
    if near:
        print("candidate call @ %s bytes %s  (newmsgid lea %s, +0x%x)" % (
            hex(va), code[m.start():m.start() + 12].hex().upper(), hex(near[-1]), va - near[-1]))
allc = sum(1 for _ in pat.finditer(code))
print("total call+mov[rbx+0x1c8] sites in __text:", allc)
