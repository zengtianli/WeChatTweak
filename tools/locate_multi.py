#!/usr/bin/env python3
"""
locate_multi.py — 定位微信 4.x「同包多开」补丁点（config.json 里的 `multiInstance` target），arm64 + x86_64。

改的是 app_launch_mac.mm 的 TryPreventMultiInstance()。它返回 0，微信就在启动阶段自己退出：
  1. LockProcessExclusiveFile()：独占锁 <数据目录>/lock/lock.ini，拿不到 → 把命令行转给先开的那个，返回 0
  2. runningApplicationsWithBundleIdentifier:<自己的 bundle id>，数量 >= 2 → activateWithOptions: 激活先开的，返回 0
补丁把函数入口改成「return 1」，两道都不走。按账号的锁（LockAccountExclusiveFile，登录时用）不动。

定位法（不靠地址、不靠字节签名）：
  · 取 runningApplicationsWithBundleIdentifier: 与 activateWithOptions: 两个选择子的引用处，
    同一个函数里两个都用到的，全切片只能有一个。选择子引用有三种形态都认：
    arm64 直接 adrp+ldr selref、arm64 经 __objc_stubs 桩（4.2.1 起）、x86_64 的 mov r,[rip+selref]
  · 再过形态校验：函数里有「数量和 2 比」，入口是已知序言，且全切片只有一处调用它
任何一条不满足就报错，不猜。

已有答案的构建（KNOWN）先复现：传 --ref 指向那个构建的 WeChat.app，结果和 config.json 不逐字节相同就停。

用法（要 numpy，任何 venv 都行）：
    python3 tools/locate_multi.py <WeChat.app> [<WeChat.app> ...] --ref <build 270390 的 WeChat.app>
    python3 tools/locate_multi.py <WeChat.app> --ref <…> --out multi.json    # 写成 {"构建号": target}
退出码：0 成功；1 定位失败或复现不了。
"""
import argparse
import bisect
import json
import plistlib
import struct
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
import locate_update  # noqa: E402  ObjC / Mach-O 解析
from port_build import slices, text_range  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
DYLIB_REL = "Contents/Resources/wechat.dylib"
SELECTORS = ("runningApplicationsWithBundleIdentifier:", "activateWithOptions:")
PTR_MASK = (1 << 36) - 1
STUB = 32  # __objc_stubs 每项 32 字节；带类的桩（adrp/ldr x0 类，再 adrp/ldr x1 选择子）也占整数项

# 入口（原始字节, 补丁）。补丁等长；ret 之后的字节不会执行。
ENTRY = {
    "arm64": ("FF0306D1FC6F14A9", "20008052C0035FD6"),    # sub sp,#0x180; stp x28,x27 -> mov w0,#1; ret
    "x86_64": ("554889E541574156", "B801000000C39090"),   # push rbp; mov rbp,rsp; push r15; push r14 -> mov eax,1; ret; nop; nop
}


class LocateError(Exception):
    pass


def signed(v, bits):
    return np.where(v & (1 << (bits - 1)), v - (1 << bits), v)


class Code:
    """一个架构切片的代码段查询：函数起点、选择子引用、调用者。"""

    def __init__(self, sl, arch):
        self.sl, self.arch = sl, arch
        self.img = locate_update.Image(sl)
        self.lo, self.hi = text_range(sl)
        self.starts = self._function_starts()

    def _function_starts(self):
        p = 32
        for _ in range(struct.unpack("<I", self.sl[16:20])[0]):
            cmd, size = struct.unpack("<II", self.sl[p:p + 8])
            if cmd == 0x26:  # LC_FUNCTION_STARTS：ULEB128 增量
                off, n = struct.unpack("<II", self.sl[p + 8:p + 16])
                out, addr, v, sh = [], 0, 0, 0
                for b in self.sl[off:off + n]:
                    v |= (b & 0x7F) << sh
                    sh += 7
                    if b < 0x80:
                        if v == 0 and out:
                            break
                        addr += v
                        out.append(addr)
                        v = sh = 0
                return out
            p += size
        raise LocateError("没有 LC_FUNCTION_STARTS")

    def function(self, va):
        i = bisect.bisect_right(self.starts, va)
        return self.starts[i - 1], self.starts[i] if i < len(self.starts) else self.hi

    def sections(self, name):
        return [(addr, size, off) for _g, n, addr, size, off in self.img.sects if n == name]

    def selrefs(self, sel):
        """选择子在 __objc_selrefs 里的地址。"""
        names, pat = [], b"\0" + sel.encode() + b"\0"
        i = self.sl.find(pat)
        while i != -1:
            names.append(i + 1)
            i = self.sl.find(pat, i + 1)
        out = []
        for addr, size, off in self.sections("__objc_selrefs"):
            q = np.frombuffer(self.sl[off:off + size], "<u8") & PTR_MASK
            for v in names:
                out += [addr + 8 * int(k) for k in np.flatnonzero(q == v)]
        if not out:
            raise LocateError("%s：没有选择子 %s" % (self.arch, sel))
        return out

    # ---- arm64 ----
    def _adrp(self, lo, hi):
        w = np.frombuffer(self.sl[lo:hi], "<u4")
        pc = lo + 4 * np.arange(len(w), dtype=np.int64)
        imm = (((w >> 5) & 0x7FFFF).astype(np.int64) << 2) | ((w >> 29) & 3).astype(np.int64)
        page = (pc & ~0xFFF) + (signed(imm, 21) << 12)
        return w, np.where((w & 0x9F000000) == 0x90000000, page, -1)

    def _arm_loads(self, lo, hi, target, reach):
        """adrp rN,页 … ldr rM,[rN,#低位] 读 target 的 ldr 地址；reach = 最多隔几条。"""
        w, page = self._adrp(lo, hi)
        out = []
        for k in np.flatnonzero(page == (target & ~0xFFF)):
            rd = int(w[k]) & 31
            for j in range(int(k) + 1, min(int(k) + reach, len(w))):
                x = int(w[j])
                if (x & 0xFFC00000) == 0xF9400000 and (x >> 5) & 31 == rd:
                    if ((x >> 10) & 0xFFF) * 8 == target & 0xFFF:
                        out.append(lo + 4 * j)
                    break
        return out

    def _arm_stubs(self, selref):
        """读这个 selref 的 __objc_stubs 桩的起点。桩尾是 brk 填充，从 ldr 往前退到填充之后。"""
        out = []
        for addr, size, _off in self.sections("__objc_stubs"):
            for ldr in self._arm_loads(addr, addr + size, selref, 2):
                start = ldr - 4
                while start > addr and self.img.word(start - 4) not in (0xD4200020, 0xD61F0200):
                    start -= 4
                out.append(start)
        return out

    # ---- x86_64 ----
    def _rel32(self, k):
        b = np.frombuffer(self.sl[self.lo:self.hi], "u1")
        v = sum(b[k + i].astype(np.int64) << (8 * i) for i in range(4))
        return signed(v, 32)

    def _x86_loads(self, target):
        b = np.frombuffer(self.sl[self.lo:self.hi], "u1")
        k = np.flatnonzero(((b[:-7] | 4) == 0x4C) & (b[1:-6] == 0x8B) & ((b[2:-5] & 0xC7) == 5))
        return [self.lo + int(x) for x in k[self.lo + k + 7 + self._rel32(k + 3) == target]]

    def callers(self, target):
        if self.arch == "arm64":
            w = np.frombuffer(self.sl[self.lo:self.hi], "<u4")
            pc = self.lo + 4 * np.arange(len(w), dtype=np.int64)
            dst = pc + 4 * signed((w & 0x3FFFFFF).astype(np.int64), 26)
            return [int(x) for x in pc[((w & 0x7C000000) == 0x14000000) & (dst == target)]]
        b = np.frombuffer(self.sl[self.lo:self.hi], "u1")
        k = np.flatnonzero((b[:-5] | 1) == 0xE9)
        return [self.lo + int(x) for x in k[self.lo + k + 5 + self._rel32(k + 1) == target]]

    def users(self, sel):
        """用到这个选择子的函数起点集合。"""
        sites = []
        for ref in self.selrefs(sel):
            if self.arch == "x86_64":
                sites += self._x86_loads(ref)
                continue
            sites += self._arm_loads(self.lo, self.hi, ref, 12)
            for stub in self._arm_stubs(ref):
                sites += self.callers(stub)
        return {self.function(s)[0] for s in sites}


def compares_with_two(code, start, end):
    body = code.sl[start:end]
    if code.arch == "arm64":
        return struct.pack("<I", 0xF100081F) in body   # cmp x0,#2
    return b"\x48\x83\xf8\x02" in body                 # cmp rax,2


def locate(sl, arch):
    code = Code(sl, arch)
    running, activate = (code.users(s) for s in SELECTORS)
    both = sorted(running & activate)
    if len(both) != 1:
        raise LocateError("%s：同时用到两个选择子的函数有 %d 个 %s，要求恰好 1 个" % (arch, len(both), [hex(x) for x in both]))
    start, end = code.function(both[0])
    if not compares_with_two(code, start, end):
        raise LocateError("%s 0x%x：没有「实例数和 2 比」" % (arch, start))
    calls = code.callers(start)
    if len(calls) != 1:
        raise LocateError("%s 0x%x：调用者 %s，要求恰好 1 处" % (arch, start, [hex(c) for c in calls]))
    expected, asm = ENTRY[arch]
    got = sl[start:start + len(expected) // 2].hex().upper()
    if got == asm:
        raise LocateError("%s 0x%x：已经打过补丁，给原包" % (arch, start))
    if got != expected:
        raise LocateError("%s 0x%x：入口 %s 不是已知序言 %s，人工看" % (arch, start, got, expected))
    info = "候选 %d∩%d=1，函数 %d 字节，唯一调用点 0x%x" % (len(running), len(activate), end - start, calls[0])
    return {"arch": arch, "addr": "%x" % start, "expected": expected, "asm": asm}, info


def build_of(app):
    return str(plistlib.loads((Path(app) / "Contents/Info.plist").read_bytes())["CFBundleVersion"])


def build_target(app):
    sl = slices(app)
    entries, notes = [], []
    for arch in ("arm64", "x86_64"):
        entry, info = locate(sl[arch], arch)
        entries.append(entry)
        notes.append("%-6s 0x%s  %s" % (arch, entry["addr"], info))
    return {"identifier": "multiInstance", "binary": DYLIB_REL, "entries": entries}, notes


def reproduce(app, config):
    """在有答案的构建上复现：config.json 里登记过的每一条都要逐字段相同。"""
    build = build_of(app)
    known = next((t for c in json.loads(Path(config).read_text()) if str(c["version"]) == build
                  for t in c["targets"] if t["identifier"] == "multiInstance"), None)
    if known is None:
        raise LocateError("config.json 里 %s 没有 multiInstance，不能当参照" % build)
    got, _ = build_target(app)
    for e in known["entries"]:
        if e not in got["entries"]:
            raise LocateError("复现不了 %s：config %s，定位得到 %s" % (build, e, got["entries"]))
    return build, ["%s 0x%s" % (e["arch"], e["addr"]) for e in known["entries"]]


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("apps", nargs="+", help="未打补丁的 WeChat.app")
    ap.add_argument("--ref", required=True, help="config.json 里已有 multiInstance 的构建的 WeChat.app")
    ap.add_argument("--config", default=str(ROOT / "config.json"))
    ap.add_argument("--out", help="写成 {构建号: target} 的 JSON")
    o = ap.parse_args()
    result = {}
    try:
        build, points = reproduce(o.ref, o.config)
        print("[参照 %s] 复现一致：%s" % (build, "，".join(points)))
        for app in o.apps:
            target, notes = build_target(app)
            result[build_of(app)] = target
            print("[%s]" % build_of(app), *notes, sep="\n  ")
    except LocateError as e:
        sys.exit("定位失败：%s" % e)
    text = json.dumps(result, ensure_ascii=False, indent=2) + "\n"
    if o.out:
        Path(o.out).parent.mkdir(parents=True, exist_ok=True)
        Path(o.out).write_text(text)
        print("写入 %s" % o.out)
    else:
        print(text, end="")


if __name__ == "__main__":
    main()
