"""After restore: every config patch point (both slices) must equal the pristine sample.
Also report, for the pristine sample, which entries do not match expected[0] (config error).
Usage: points.py <config.json> <pristine WeChat.app> <restored WeChat.app>"""
import json
import plistlib
import struct
import sys

cfg_path, src, dst = sys.argv[1:4]
build = plistlib.load(open(src + "/Contents/Info.plist", "rb"))["CFBundleVersion"]
v = [x for x in json.load(open(cfg_path)) if x["version"] == build][0]
CPU = {"arm64": 0x0100000C, "x86_64": 0x01000007}


def slices(path):
    data = open(path, "rb").read()
    out = {}
    for i in range(struct.unpack(">I", data[4:8])[0]):
        cpu, _s, off, size, _a = struct.unpack(">iIIII", data[8 + i * 20:28 + i * 20])
        sl = data[off:off + size]
        ncmds = struct.unpack("<I", sl[16:20])[0]
        p, segs = 32, []
        for _ in range(ncmds):
            cmd, cs = struct.unpack("<II", sl[p:p + 8])
            if cmd == 0x19:
                segs.append(struct.unpack("<QQQQ", sl[p + 24:p + 56]))
            p += cs
        out[cpu & 0xFFFFFFFF] = (sl, segs)
    return out


def read(sls, arch, addr, n):
    sl, segs = sls[CPU[arch]]
    va = int(addr, 16)
    for vm, _vs, fo, fs in segs:
        if vm <= va and va + n <= vm + fs:
            o = fo + va - vm
            return sl[o:o + n].hex().upper()
    raise SystemExit("addr %s not mapped" % addr)


bad = 0
cache = {}
for t in v["targets"]:
    rel = t.get("binary", "Contents/MacOS/WeChat")
    for side in (src, dst):
        cache.setdefault((side, rel), slices(side + "/" + rel))
    for e in t["entries"]:
        exp = e["expected"] if isinstance(e["expected"], list) else [e["expected"]]
        n = len(e["asm"]) // 2
        a = read(cache[(src, rel)], e["arch"], e["addr"], n)
        b = read(cache[(dst, rel)], e["arch"], e["addr"], n)
        if a != exp[0].upper():
            print("PRISTINE MISMATCH %s %s %s: sample %s.. expected[0] %s.." % (t["identifier"], e["arch"], e["addr"], a[:16], exp[0][:16]))
            bad += 1
        if a != b:
            print("NOT RESTORED %s %s %s" % (t["identifier"], e["arch"], e["addr"]))
            bad += 1
n = sum(len(t["entries"]) for t in v["targets"])
print("points: %d entries checked for build %s, %s" % (n, build, "all pristine + restored" if not bad else "%d problems" % bad))
sys.exit(1 if bad else 0)
