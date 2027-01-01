#!/usr/bin/env python3
"""Port the conditional keeptip patch (cave + hook) and all other points from one build to a
recompiled build of the same signature generation.

Usage: port_build.py <ref build> <ref WeChat.app> <new WeChat.app> [--config config.json] [--append]
       needs capstone and numpy (any venv)

1. Derives the entry of the ref build from its own dylib and requires it to equal config.json
   byte for byte; otherwise the derivation rules do not hold for this generation and it stops.
2. Requires parseRevokeXML entry..hook of both builds to match instruction by instruction
   (only page offsets / branch targets may differ).
3. Runs the same derivation on the new build and prints or appends the entry.
"""
import argparse
import json
import plistlib
import re
import struct
import sys
from pathlib import Path

import numpy as np
from capstone import CS_ARCH_ARM64, CS_MODE_ARM, Cs

sys.path.insert(0, str(Path(__file__).resolve().parent))
import locate_update  # noqa: E402

PAGE = 0x1000
HOOK_AFTER_STR = 0x90      # str x0,[x19,#0x1c8] -> mov w19,#0x14.. hook site
ENTRY_TO_CBZ, ENTRY_TO_STR = 0x1B8, 0x590
STR_X0, STR_XZR = "60E600F9", "7FE600F9"


def slices(app):
    raw = (Path(app) / "Contents/Resources/wechat.dylib").read_bytes()
    out = {}
    for i in range(struct.unpack(">I", raw[4:8])[0]):
        cpu, _s, off, size, _a = struct.unpack(">iIIII", raw[8 + i * 20:28 + i * 20])
        out[{0x0100000C: "arm64", 0x01000007: "x86_64"}[cpu]] = raw[off:off + size]
    return out


def text_range(sl):
    p = 32
    for _ in range(struct.unpack("<I", sl[16:20])[0]):
        cmd, size = struct.unpack("<II", sl[p:p + 8])
        if cmd == 0x19:
            for s in range(struct.unpack("<I", sl[p + 64:p + 68])[0]):
                q = p + 72 + s * 80
                if sl[q:q + 16].rstrip(b"\0") == b"__text":
                    addr, sz, off = struct.unpack("<QQI", sl[q + 32:q + 52])
                    assert addr == off, "slice is not identity-mapped"
                    return addr, addr + sz
        p += size
    raise SystemExit("no __text")


def branch(src, dst):
    return struct.pack("<I", 0x14000000 | (((dst - src) >> 2) & 0x3FFFFFF)).hex().upper()


def find_points(sl):
    lo, hi = text_range(sl)
    cbz, st = struct.pack("<I", 0x34000660), bytes.fromhex(STR_X0)
    hits, i = [], sl.find(cbz, lo, hi)
    while i != -1:
        j = i - ENTRY_TO_CBZ + ENTRY_TO_STR
        if i % 4 == 0 and sl[j:j + 4] in (st, bytes.fromhex(STR_XZR)):
            hits.append((i, j))
        i = sl.find(cbz, i + 4, hi)
    if len(hits) != 1:
        raise SystemExit(f"parseRevokeXML candidates: {hits}")
    return hits[0]


def find_cave(sl, need):
    """Zero run that ends on a page boundary inside __text with nothing branching into the page."""
    lo, hi = text_range(sl)
    words = np.frombuffer(sl[lo:hi], dtype="<u4")
    nz = np.flatnonzero(words)
    gaps = np.diff(nz) - 1
    out = []
    for k in np.flatnonzero(gaps * 4 >= need + 16):
        start, end = lo + (int(nz[k]) + 1) * 4, lo + int(nz[k + 1]) * 4
        if end % PAGE == 0:
            out.append((end - start, start, end))
    return sorted(out, reverse=True), words, lo


def intel_point(sl):
    lo, hi = text_range(sl)
    s = sl.find(b"\0newmsgid\0") + 1
    refs = [m.start() for m in re.finditer(rb"\x48\x8d", sl[lo:hi])
            if struct.unpack("<i", sl[lo + m.start() + 3:lo + m.start() + 7])[0] + lo + m.start() + 7 == s]
    hits = []
    for r in refs:
        seg = sl[lo + r:lo + r + 0x80]
        for m in re.finditer(rb"\xe8....\x48\x89\x83\xc8\x01\x00\x00", seg, re.S):
            hits.append(lo + r + m.start())
    if len(hits) != 1:
        raise SystemExit(f"Intel keeptip candidates: {[hex(h) for h in hits]}")
    return hits[0]


def intel_silent(sl, keeptip):
    """The Intel twin of the arm64 `cbz w0`: `call isRevoke; test al,al; je next`, where `next` asks the
    sibling predicate the same way. `je rel8` -> `jmp rel8` is the same two bytes."""
    start = max(sl.rfind(pad + b"\x55\x48\x89\xe5", 0, keeptip) for pad in (b"\xc3", b"\x90", b"\xcc", b"\x00", b"\x0b")) + 1
    call = lambda at: at + 5 + struct.unpack("<i", sl[at + 1:at + 5])[0]
    hits = []
    for m in re.finditer(rb"\xe8....\x84\xc0\x74([\x00-\x7f])", sl[start:keeptip], re.S):
        je = start + m.start() + 7
        nxt = sl[je + 2 + m.group(1)[0]:][:16]
        n = re.match(rb"(?:\x48\x89.|\x4c\x89.)\xe8....\x84\xc0(?:\x74|\x0f\x84)", nxt, re.S)
        if n and 0 < call(je + 2 + m.group(1)[0] + 3) - call(start + m.start()) <= 0x80:
            hits.append(je)
    if len(hits) != 1:
        raise SystemExit(f"Intel silent candidates: {[hex(h) for h in hits]}")
    return hits[0]


def derive(app, payload):
    """payload = cave bytes without the final branch."""
    sl = slices(app)
    a, x = sl["arm64"], sl["x86_64"]
    cbz, st = find_points(a)
    hook = st + HOOK_AFTER_STR
    need = len(payload) // 2 + 4
    caves, _w, _lo = find_cave(a, need)
    if not caves:
        raise SystemExit("no cave")
    _size, start, end = caves[0]
    cave = (start + 15) & ~15
    code = payload + branch(cave + len(payload) // 2, hook + 4)
    zero = "00" * (len(code) // 2)
    orig, jump = a[hook:hook + 4].hex().upper(), branch(hook, cave)
    e = lambda ad, ex, asm, arch="arm64": {"arch": arch, "addr": f"{ad:x}", "expected": ex, "asm": asm}
    silent = a[cbz:cbz + 4].hex().upper()
    skip = struct.pack("<I", 0x14000000 | (0x34000660 >> 5 & 0x7FFFF)).hex().upper()
    ip = intel_point(x)
    ij = intel_silent(x, ip)
    je, call = x[ij:ij + 2].hex().upper(), x[ip:ip + 5].hex().upper()
    jmp, clear = "EB" + je[2:], "31C0909090"
    rules = locate_update.load_rules()
    upd = []
    for arch in ("arm64", "x86_64"):
        upd += update_entries(sl[arch], arch, rules)
    build = plistlib.loads((Path(app) / "Contents/Info.plist").read_bytes())["CFBundleVersion"]
    entry = {"version": build, "targets": [
        {"identifier": "revoke", "binary": "Contents/Resources/wechat.dylib", "entries": [
            e(cbz, silent, skip), e(st, [STR_X0, STR_XZR], STR_X0),
            e(hook, [orig, jump], orig), e(cave, [zero, code], zero),
            e(ij, je, jmp, "x86_64"), e(ip, [call, clear], call, "x86_64")]},
        {"identifier": "revoke-keeptip", "binary": "Contents/Resources/wechat.dylib", "entries": [
            e(cbz, [silent, skip], silent), e(st, [STR_X0, STR_XZR], STR_X0),
            e(hook, orig, jump), e(cave, [zero, code], code),
            e(ij, [je, jmp], je, "x86_64"), e(ip, call, clear, "x86_64")]},
        {"identifier": "update", "binary": "Contents/Resources/wechat.dylib", "entries": upd}]}
    return entry, a, dict(entry=cbz - ENTRY_TO_CBZ, hook=hook, cave=cave, run=(start, end), caves=caves[:4])


def update_entries(sl, arch, rules):
    img = locate_update.Image(sl)
    if arch == "arm64":
        t = locate_update.build_target(img, rules)
        t = t[0] if isinstance(t, tuple) else t
        return t["entries"]
    m = img.methods_of(img.find_class("XAppUpdateManager"))
    out = []
    for name in ("startUpdater", "checkForUpdates:", "startBackgroundUpdatesCheck:", "enableAutoUpdate:"):
        out.append((m[name], "554889E5", "C3909090"))
    out += [(m["automaticallyDownloadsUpdates"], None, "getter"), (m["setAutomaticallyDownloadsUpdates:"], "554889E5", "C3909090"),
            (m["canCheckForUpdate"], None, "getter"), (m["setCanCheckForUpdate:"], "554889E5", "C3909090")]
    res = []
    for va, ex, asm in out:
        if asm == "getter":
            ex, asm = "554889E5" + sl[va + 4:va + 8].hex().upper(), "554889E531C09090"
        assert sl[va:va + len(ex) // 2].hex().upper() == ex and sl[va:va + 4].hex() == "554889e5", hex(va)
        res.append({"arch": arch, "addr": f"{va:x}", "expected": ex, "asm": asm})
    return res


def same_code(a, ia, b, ib):
    md = Cs(CS_ARCH_ARM64, CS_MODE_ARM)
    n = ia["hook"] + 4 - ia["entry"]
    x = list(md.disasm(a[ia["entry"]:ia["entry"] + n], 0))
    y = list(md.disasm(b[ib["entry"]:ib["entry"] + n], 0))
    if len(x) != len(y) or len(x) * 4 != n:
        return len(x), ["length"]
    bad, soft = [], 0
    for p, q in zip(x, y):
        if (p.mnemonic, p.op_str) == (q.mnemonic, q.op_str):
            continue
        strip = lambda t: re.sub(r"#0x[0-9a-f]+|#\d+", "#", t)
        if p.mnemonic == q.mnemonic and strip(p.op_str) == strip(q.op_str) and p.mnemonic in ("adrp", "add", "bl", "ldr", "adr"):
            soft += 1
        else:
            bad.append(f"+{p.address:#x} {p.mnemonic} {p.op_str} | {q.mnemonic} {q.op_str}")
    return (len(x), soft), bad


def norm(entry):
    f = lambda v: [s.upper() for s in ([v] if isinstance(v, str) else v)]
    return {t["identifier"]: sorted((e["arch"], int(e["addr"], 16), tuple(f(e["expected"])), e["asm"].upper()) for e in t["entries"])
            for t in entry["targets"] if t["identifier"] in ("revoke", "revoke-keeptip", "update")}


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("ref"); ap.add_argument("ref_app"); ap.add_argument("new_app")
    ap.add_argument("--config", default=str(Path(__file__).resolve().parent.parent / "config.json"))
    ap.add_argument("--append", action="store_true")
    o = ap.parse_args()
    cfg = json.loads(Path(o.config).read_text())
    ref = next(c for c in cfg if c["version"] == o.ref)
    kt = next(t for t in ref["targets"] if t["identifier"] == "revoke-keeptip")
    cave = max((e["asm"] for e in kt["entries"]), key=len)
    got, a, ia = derive(o.ref_app, cave[:-8])
    if norm(got) != norm(ref):
        g, r = norm(got), norm(ref)
        for k in r:
            for m in set(r[k]) ^ set(g.get(k, [])):
                print("DIFF", k, "config" if m in r[k] else "derived", m[0], hex(m[1]), str(m[2])[:60], m[3][:40])
        raise SystemExit(f"cannot reproduce {o.ref}; stop")
    print(f"[ref {o.ref}] reproduced byte for byte  hook={ia['hook']:#x} cave={ia['cave']:#x}")
    new, b, ib = derive(o.new_app, cave[:-8])
    n, bad = same_code(a, ia, b, ib)
    print(f"[code] entry..hook instructions/soft diffs: {n}, hard diffs: {len(bad)}")
    if bad:
        print("\n".join(bad[:20])); raise SystemExit("parseRevokeXML changed; do it by hand")
    print(f"[new {new['version']}] entry={ib['entry']:#x} hook={ib['hook']:#x} cave={ib['cave']:#x} "
          f"zero run={ib['run'][0]:#x}..{ib['run'][1]:#x} (runner-ups {[tuple(map(hex, c[1:])) for c in ib['caves'][1:]]})")
    if any(c["version"] == new["version"] for c in cfg):
        raise SystemExit("already in config.json")
    if o.append:
        cfg.insert(0, new)
        Path(o.config).write_text(json.dumps(cfg, ensure_ascii=False, indent=2) + "\n")
    else:
        print(json.dumps(new, ensure_ascii=False, indent=2)[:400], "...")


if __name__ == "__main__":
    main()
