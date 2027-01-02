# WeChatTweak

[中文](README.md) | **English**

[![GitHub](https://img.shields.io/badge/GitHub-black?logo=github&logoColor=white)](https://github.com/zengtianli/WeChatTweak)
[![Upstream](https://img.shields.io/badge/Upstream-sunnyyoung-blue?logo=github&logoColor=white)](https://github.com/sunnyyoung/WeChatTweak)
[![License](https://img.shields.io/badge/License-AGPL--3.0-green)](LICENSE)

A command-line tool for modifying the WeChat client on macOS.

> **English** — Upstream [sunnyyoung/WeChatTweak](https://github.com/sunnyyoung/WeChatTweak) (13.8k★) stopped
> at **February 2026** and does not cover WeChat 4.x, which moved the message logic out of the main binary into
> `Contents/Resources/wechat.dylib`. **This fork does**: it locates the 4.x patch points, verifies the original
> bytes before writing anything, and re-signs the bundle **keeping its entitlements** (a bare
> `codesign --deep --sign -` strips them, and WeChat then refuses to launch on any machine with SIP on).
> Anti-recall + auto-updater block for selected WeChat builds through `270861` (4.x patches: arm64; Intel for 4.2.2 builds 270861 / 270855, 4.2.1 builds 270692 / 270690 / 270688, 4.2.0 builds 270390 / 270388 / 270353 / 270352 / 270348 / 270345 and 270135 / 270134 / 270102).
> Prefer a GUI? → **[Unrevoke](https://github.com/zengtianli/WeChatUnrevoke)**.

---

## 🖥 Want a graphical interface? → [Unrevoke](https://github.com/zengtianli/WeChatUnrevoke)

With the command-line edition, you check the build number, choose the subcommand, and remember to run it again after every WeChat update.
**[Unrevoke](https://github.com/zengtianli/WeChatUnrevoke)** is the graphical frontend for this engine: automatic version detection, one button,
automatic patch reapplication after WeChat updates, and one-click recovery on errors. It bundles the `wechattweak` built from this repository,
and uses this repository's `config.json` patch database (so the installed app can retrieve support for newly added WeChat versions without an app update).

[Download v1.0](https://github.com/zengtianli/WeChatUnrevoke/releases/latest) · Also AGPL-3.0

---

> **How this fork relates to upstream**: upstream [sunnyyoung/WeChatTweak](https://github.com/sunnyyoung/WeChatTweak)
> (13.8k★, 1.6k forks) **has had no commits since February 2026**, while WeChat 4.x moved all recall logic into
> `Contents/Resources/wechat.dylib`, invalidating every patch location it knew. This fork picks up from 4.1.10 (build 268880),
> now covering selected builds through **build 270861 (4.2.2)** (not every intervening build; the 4.x patches mainly target arm64, Intel coverage is listed per build), and adds:
>
> - Patching **a specified target dylib** (the 4.x logic is no longer in the main executable)
> - **Original-byte verification before writing**: a wrong version produces an error instead of a blind write that damages WeChat
> - Re-signing that **preserves entitlements**: stripping them prevents WeChat from launching on machines with SIP enabled (the cause of the reports in upstream issue #1038)
> - Blocking WeChat's built-in automatic updater by default (otherwise, the next full-bundle replacement erases the patches; this has happened four times)

## Features

| Feature | Description | WeChat 3.8.x | WeChat 4.x (listed builds through 270861) |
| --- | --- | :---: | :---: |
| **Anti-recall (silent variant)** | Recalled messages remain unchanged in the chat, with no notice | ✓ | ✓ (current release) |
| **Anti-recall (keep-notice variant)** | Keeps others' messages and notices; handles your own recall natively | ✓ | ✓ (`--variant keeptip`, with chat verification listed by build) |
| **Block automatic updates** | Stops updates from reverting patches (WeChat replaces the entire bundle; it has silently erased patches four times, and `defaults write` cannot disable it) | ✓ | ✓ (included in `patch` by default and independent of anti-recall: if it cannot be applied, anti-recall still is and the reason is shown; disable with `--no-block-update`) |
| **Multiple client instances** | Sign into multiple accounts at once | ✓ | ✓ (`wechattweak clone` makes a second WeChat in one command, see below) |

> **WeChat 4.x has two anti-recall variants; select one with `--variant` when patching**:
> - **`--variant silent` (default)**: blocks recall at the upstream parser. The message stays, but no “The other party recalled a message” notice appears.
> - **`--variant keeptip`**: keeps the message **and** the recall notice. It normally lets parsing run and clears `newmsgid`, the ID of the message to delete; builds 270416, 270627, 270688, 270690, 270692, 270855 and 270861 are exceptions that distinguish your own recall from other people's by the notice text, as described below. The unconditional zeroing approach (`str x0`→`str xzr`) comes from the `revoke-tip` mode in [fzlzjerry/wechat-antirecall](https://github.com/fzlzjerry/wechat-antirecall).
>
> The `keeptip` variant was **tested on a real device with build 269136 (4.1.11)**: recalled messages remain with notices in **private chats**; in **group chats**, messages remain but there is still no notice (the same behavior as the silent variant). The underlying conflict is that `newmsgid` controls both “which message to delete” and “which message the group-chat notice appears below.” Zeroing it preserves the message but prevents native group-notice insertion (private-chat notices do not depend on newmsgid). Group notices require preserving the real newmsgid and blocking the downstream deletion call instead. That call uses virtual dispatch and cannot be located statically; finding it dynamically with lldb is a separate engineering task (see the end of the [keep-notice variant](#留提示变体--variant-keeptip) section). In issue [#1038](https://github.com/sunnyyoung/WeChatTweak/issues/1038), wuliyc reported similar behavior on 4.1.11 without specifying whether it concerned private or group chats.

> **Exception for builds 270416 (4.2.0), 270627, 270688, 270690, 270692 (4.2.1), 270855 and 270861 (4.2.2)** (described for 270416; 270627 was verified by its contributor on a real install, 270688, 270690, 270692, 270855 and 270861 use the same conditional payload and have only been run case by case in an emulator): group notices for other people's recalls have been verified. To avoid two identical notices when recalling from this Mac, its `keeptip` patch scans the revoke XML at the parser exit: for `你撤回` / `你收回` / `你回收` or `You recalled`, it keeps the real `newmsgid` so WeChat handles the local recall natively; other recalls still get a zero ID, preserving the message and notice. The contributor verified recall notices in private and group chats, and a single notice for your own recall in a group, on a real 270416 install (PR #12). After merging, the English `You recalled` compare constant was fixed (it read `Yuo ` byte for byte and could never match on an English UI), and the condition was run in an emulator against Chinese and English recall texts from yourself and from others; your own recall on an English UI still needs a real-chat check.
>
> **Use `wechattweak clone` to make a WeChat copy with its own data** ([#11](https://github.com/zengtianli/WeChatTweak/issues/11)).
>
> ```sh
> wechattweak clone                     # /Applications/WeChat.app → ~/Applications/WeChat2.app
> wechattweak clone --to ~/Applications/WeChat3.app --bundle-id com.tencent.xinWeChat3   # one more
> ```
>
> No sudo; the first WeChat is only read and may stay open. The copy is a full-bundle clone (no extra disk space on APFS) with its own bundle identifier, login and chat history (`~/Library/Containers/<bundle id>/`), and it inherits the first WeChat's current anti-revoke state; change it later with `patch -a <copy>`. After a WeChat update, run the same command again to rebuild the copy from the new version; chat data lives outside the bundle and is kept.
>
> Notes and limits:
> - The copy's built-in updater has to be blocked in the binary. Otherwise the next automatic update replaces the copy with the official bundle, the identifier is `com.tencent.xinWeChat` again, and it quits silently one second after launch. So for the **direct-download WeChat the build must be supported** (the update block must apply); when it cannot, the command fails and leaves nothing behind. The App Store edition has no updater in the bundle and is not limited by this.
> - The copy drops the App Sandbox and Tencent's application group: a copy that keeps them crashes in WeChatAppEx when both are open (verified on 270102). As a side effect the copy writes crash records and logs under `~/Documents/app_data/`; chat data stays in its own container directory.
> - The copy asks for Screen Recording, Microphone and Camera once on first use; it is signed with this Mac's fixed identity by default, so the grants survive a rebuild.
> - Verified on 4.1.15.22 (270102, direct download, arm64, a Mac with SIP disabled): the copy and the first WeChat run side by side with separate data directories. SIP-enabled Macs and long-term use after a real login still need feedback. Whether running several accounts triggers WeChat's risk control is outside this tool's control; use at your own risk.
>
> **Launch multiple instances from one app on WeChat 4.2.0.54 (build 270390, Apple Silicon).** Quit WeChat and run `wechattweak patch`, open WeChat, then run `open -n /Applications/WeChat.app` to start the second instance. Both anti-recall variants apply the single-instance patch. `wechattweak restore` restores the original check. On a Mac with SIP enabled, two processes from the same isolated app bundle created windows and stayed running together for at least 30 seconds. The instances use the same bundle identifier and container. Long-running use with two signed-in accounts still needs testing.
>
> **Build 269602** also has a `multiInstance` patch, verified by running copies with the same bundle identifier in parallel.

## Supported versions

The tool matches **build numbers** (`CFBundleVersion`, the number printed by `wechattweak versions`), not marketing version numbers.

2027-01-02: `keeptip` on the website build **4.2.2.13 (270861)**, Apple silicon, now puts the recall notice right under the recalled message instead of at the end of the chat ([WeChatUnrevoke #17](https://github.com/zengtianli/WeChatUnrevoke/issues/17)). The revoke message carries the ID of the recalled message; the patch looks it up, inserts the notice in place and keeps the original. Your own recalls are still handled by WeChat. If you already patched this build, quit and reopen WeChatUnrevoke while online to refresh the patch database, then press "Complete the patch". Payload and emulator tests are in `tools/patches/recall-mark-270861/`. Intel and other builds are unchanged.

2027-01-01: the patch database adds two website builds of **WeChat 4.2.2**: **4.2.2.13 (270861)** and 4.2.2.7 (270855), arm64 + Intel. The parser matches 270692 instruction by instruction, so the patch points moved as a block and the conditional payload is reused unchanged. **Intel gains the `silent` variant** on 270861, 270855 and 270692: the same check as on arm64 (`je` to `jmp`, two bytes). The website has served 270861 since 2026-12-24. Quit and reopen WeChatUnrevoke while online to pick it up.

2026-12-23: the patch database adds website edition **WeChat 4.2.1.100 (270692, arm64 + Intel)**, the installer the website has served since 2026-12-17. Same generation as 270690: the patch points moved as a block and the conditional payload is reused unchanged. Quit and reopen WeChatUnrevoke while online to pick it up.

2026-12-13: the patch database adds website edition **WeChat 4.2.1.98 (270690, arm64 + Intel)**. It belongs to the same 4.2.1 signature generation as 270688: the patch points moved as a block and the conditional payload is reused unchanged. This is a configuration update: GUI users pick it up by quitting and reopening WeChatUnrevoke while online.

2026-12-10: the patch database adds two **WeChat 4.2.1** builds: website edition 4.2.1.96 (270688, arm64 + Intel) and 270627 (arm64, [PR #14](https://github.com/zengtianli/WeChatTweak/pull/14), thanks @vvanglro). 4.2.1 recompiled `parseRevokeXML`, so `signatures.json` gains a generation. This is a configuration update: GUI users pick it up by quitting and reopening WeChatUnrevoke while online.

2026-11-22: the patch database adds seven **WeChat 4.2.0** builds: website editions 4.2.0.9 / .12 / .16 / .17 / .52 / .54 (270345 / 270348 / 270352 / 270353 / 270388 / 270390, arm64 + Intel) and 270416 (arm64, PR #12). From 4.2.0.52 `parseRevokeXML` was recompiled, so `signatures.json` gains a generation (keeptip point 0x7c8 after the silent point) that `--auto-locate` and `tools/locate_revoke.py` recognize. Each build's official installer SHA256 is in the `source` field of its `config.json` entry. This is a configuration update: GUI users refresh the patch database by quitting and reopening WeChatUnrevoke while online. The Intel points were located statically in the installers' x86_64 code and have not been run on Intel hardware.

2026-10-21: source configuration now also includes **4.1.15.55 / 270135** for arm64 and x86_64. The official installer SHA256 is `ceea355d5c93419658f777fdd1010f9b19d14fab6dc552af9c208cddad7f248f`; this is a configuration update, not a new GUI release. The checks below for older builds remain historical evidence. Build **34888 / 4.1.7.57** is not covered: its logic is in the main executable and none of the three locator signatures matches. Compiling the same configuration does not add support.

Compatibility currently targets the **latest stable release on the official WeChat website**. The official installer was checked on 2027-01-01 and is **4.2.2.13 (build 270861)**, with Apple Silicon and Intel patches. WeChat shipped several builds that all display 4.2.0; their patch addresses differ, so go by the build number. For builds not yet listed, update to this release from the [WeChat website](https://mac.weixin.qq.com/) and reapply the patch. The website and App Store editions have their own build numbers; even when they display the same version, their addresses are not interchangeable.

The sample for build 270100 is the installer downloaded on 2026-09-24 from the [official download link](https://dldir1.qq.com/weixin/Universal/Mac/WeChatMac.dmg) (released 2026-09-18), SHA-256 `b73319ea3ef7f5f2f6f1403b0bed87ac75b5f5b70f0951ea61bad2d9449857f8`. The sample used to locate build 269631 came from the [official Tencent installer](https://dldir1.qq.com/weixin/Universal/Mac/xWeChatMac_universal_4.1.13.63_269631.dmg), with SHA-256 `b247b2cc9dd2122024d6facf9f3c464f2564f106266851d439853bacc7013de9`. The sample for build 270134 is the installer fetched on 2026-10-10 from Tencent's official address `https://dldir1.qq.com/weixin/Universal/Mac/xWeChatMac_universal_4.1.15.54_270134.dmg`, SHA-256 `a51d3f1bc7f47f204865270659806ed32fbb0ff3acade9b8952d4d403682a0b9`; the sample for 270102 is `xWeChatMac_universal_4.1.15.22_270102.dmg`, SHA-256 `d87de447a43cd2d59aef441d3a8b32aad255427289581afcffc90aee0735dfc2`. The sample for build 270115 is 4.1.15 (`CFBundleVersion` 270115) installed on 2026-10-15 from the [Mac App Store](https://apps.apple.com/cn/app/id836500024) (China storefront, App ID `836500024`). The App Store serves only the current version and cannot download older builds by number, so confirm the build with `wechattweak versions` before comparing. The sample is the `wechat.dylib.270115.bak` saved automatically before patching (signed by Apple Mac OS Application Signing, Team ID `5A4RE8SF68`); the whole universal dylib has SHA-256 `960222a9872c89a8ce14567427f2bb3e715435adbbd8723465ff7c253bb8fb30`, and its original arm64 slice (`lipo -thin arm64`, fat offset `181452800`, `169368160` bytes) has SHA-256 `6d3feb56043cb63d2ff3f77aa32115abbfe7a2f28b3ab1ab59886ee625703e4b`. GUI users can refresh the patch database by quitting and reopening WeChatUnrevoke while online; this configuration update does not require reinstalling the GUI. WeChat upgrades remove the patch, so re-enable and check protection after upgrading.

| Build | WeChat version | Anti-recall | Block automatic updates |
| --- | --- | :---: | :---: |
| 270861 | 4.2.2.13 website edition, arm64 + Intel | On a copy of the official installer: both variants written, re-applied and switched both ways, diagnostics and strict signature verification passed, every patch point byte-identical to the original after restore. Intel has both variants. arm64 `keeptip` was checked with real recalls in a private chat on 2027-01-02: the notice sits right under the recalled message. Group chats and your own recalls were only run in an emulator. No Intel-hardware test | 8 points per architecture, same checks |
| 270855 | 4.2.2.7 website edition, arm64 + Intel | On a copy of the official installer: both variants written, re-applied and switched both ways, diagnostics and strict signature verification passed, every patch point byte-identical to the original after restore. Intel has both variants. No real-chat or Intel-hardware test | 8 points per architecture, same checks |
| 270692 | 4.2.1.100 website edition, arm64 + Intel | On a copy of the official installer: both variants written, re-applied and switched both ways, diagnostics and strict signature verification passed, every patch point byte-identical to the original after restore. Intel has both variants. No real-chat or Intel-hardware test | 8 points per architecture, same checks |
| 270690 | 4.2.1.98 website edition, arm64 + Intel | On a copy of the official installer: both variants written, re-applied and switched both ways, diagnostics and strict signature verification passed, every patch point byte-identical to the original after restore. Intel has keeptip only. No real-chat or Intel-hardware test | 8 points per architecture, same checks |
| 270688 | 4.2.1.96 website edition, arm64 + Intel | On a copy of the official installer: both variants written, re-applied and switched both ways, diagnostics and strict signature verification passed, every patch point byte-identical to the original after restore. Intel has keeptip only. No real-chat or Intel-hardware test | 8 points per architecture, same checks |
| 270627 | 4.2.1, arm64 (installer not archived) | Verified by the contributor on a real install (PR #14): recalled messages are kept with a single notice, and your own recall no longer shows it twice | 8 update points (located by the contributor) |
| 270416 | 4.2.0, arm64 (installer not publicly archived) | Verified by the contributor on a real install (PR #12). `keeptip` keeps the real ID for your own recall so WeChat handles it natively; others still get ID zero to retain the message and notice. Your own recall on an English UI awaits a real-chat check | 8 updater points (located by the contributor) |
| 270390 | 4.2.0.54 website edition, arm64 + Intel | Both variants, switching in either direction, strict signature verification and restoration verified by the contributor on a Mac with SIP enabled (PR #13) and re-run on a copy of the official installer after merging; Intel supports keeptip only. Real chat recalls still need testing | 8 points per architecture, diagnosed as patched |
| 270388 | 4.2.0.52 website edition, arm64 + Intel | On a copy of the official installer: both variants written, re-applied and switched both ways, diagnostics and strict signature verification passed, every patch point byte-identical to the original after restoring; Intel supports keeptip only. Real chat and Intel hardware untested | 8 points per architecture, diagnosed as patched |
| 270353 | 4.2.0.17 website edition, arm64 + Intel | Same as 270388 | Same as 270388 |
| 270352 | 4.2.0.16 website edition, arm64 + Intel | Same as 270388 (arm64 matches the reference implementation) | Same as 270388 |
| 270348 | 4.2.0.12 website edition, arm64 + Intel | Same as 270388 | Same as 270388 |
| 270345 | 4.2.0.9 website edition, arm64 + Intel | Same as 270388 | Same as 270388 |
| 270135 | 4.1.15.55 website edition, arm64 + Intel | Both architectures: original bytes, write/idempotence/byte-for-byte restoration verified on an isolated dylib; real-chat and native Intel runtime untested. Intel supports keeptip only. | 8 methods per architecture checked and patched on the isolated dylib; full-bundle re-signing not re-tested for this build |
| 270134 | 4.1.15.54 website edition, arm64 + Intel (see below) | ✓ (keeptip and silent writing, diagnostics, strict signature verification, and restoration verified on a copy of the official installer on a Mac with SIP enabled; after restoring, all 11 patch points match the original byte for byte; real-chat recall testing remains for the user) | ✓ (original bytes checked at 8 locations; post-write diagnostics passed) |
| 270115 | 4.1.15.35 App Store edition, arm64 | ✓ (located by a contributor on a pristine App Store install with `tools/locate_revoke.py` (third-generation signature) and checked by disassembly: `cbz w0` / `str x0,[x19,#0x1c8]`; keeptip and silent writing, diagnostics, strict signature verification, and restoration verified on a copy on a Mac with SIP enabled, both patch points back to the original instructions after restoring; keeptip verified with a real recalled message by two contributors on their own App Store installs (a second machine independently reproduced the sample hashes and patch points, see PR #9); silent not tested in a real chat; Intel not verified) | Not applicable: the App Store edition has no built-in updater (no `XAppUpdateManager`), so `patch` skips this step; turn off App Store automatic updates to keep the patch |
| 270102 | 4.1.15.22 website edition, arm64 + Intel (see below) | ✓ (same procedure passed on a copy of the 4.1.15.22 installer; the patch points agree across fzlzjerry/wechat-antirecall and this repository's locators) | ✓ (original bytes checked at 8 locations; post-write diagnostics passed) |
| 270100 | 4.1.15 website edition, arm64 | ✓ (keeptip writing, diagnostics, signature verification, and restoration verified on a copy of the official installer; real-chat recall testing remains for the user) | ✓ (original bytes checked at 8 locations; post-write diagnostics passed) |
| 269631 | 4.1.13.63 website edition, arm64 | ✓ (default keeptip writing, diagnostics, and restoration verified on a pristine copy; real-chat recall testing remains for the user) | ✓ (original bytes checked at 8 locations; post-write diagnostics passed) |
| 269627 | 4.1.13 | ✓ (patched locally; locations found by `tools/locate_revoke.py`) | ✓ (`tools/locate_update.py`, 8 locations) |
| 269626 | 4.1.13 | ✓ (tested locally) | — (superseded by 269627; not included) |
| 269602 | 4.1.13 App Store edition, arm64 | ✓ (original bytes checked for both `silent` and `keeptip`; since 2.3.1 re-signing drops the App Store-only restricted entitlement `com.apple.developer.team-identifier`, without which macOS refuses to launch it (#4); a patched copy of the App Store original was verified to launch; real-chat recall testing remains for the user) | Not applicable: the App Store edition has no in-app updater (the App Store updates it), so `patch` skips this step; turn off App Store automatic updates to keep the patch. Also supports `multiInstance` (verified by launching same-bundle-id copies in parallel) |
| 269579 | 4.1.13 | ✓ | ✓ |
| 269136 | 4.1.11 | ✓ (tested locally) | ✓ |
| 25 other builds within 268575 ~ 269624 | 4.1.10 ~ 4.1.13 | ✓ (synced from fzlzjerry/wechat-antirecall by `tools/sync_ref.py`; patching still checks the `expected` bytes) | ✓ (synced in the same way) |
| 268880 | 4.1.10 | ✓ | — (the CLI locates methods by name when patching and reports an error only if it cannot find them) |
| 34371 / 32288 / 32281 / 31960 / 31927 | 3.8.x | ✓ | ✓ (original upstream support) |

Run `wechattweak versions` first to see whether your build is listed. If not, see [Adding a version](#新增一个版本) below.

<a id="安装--使用"></a>

## Installation & usage

### WeChat 4.x — Homebrew (easiest)

```bash
brew install zengtianli/tap/wechattweak
sudo wechattweak patch      # 防撤回 + 顺手挡住微信自动更新
wechattweak doctor          # 体检
sudo wechattweak restore    # 想还原
```

This installs a prebuilt universal binary; Xcode is not required. Uninstall any same-named package from another source first
(the binary names conflict):

```bash
brew uninstall sunnyyoung/tap/wechattweak || brew uninstall wechattweak
```

The patch database (`config.json`) is fetched from this repository's `master` branch at runtime, so when a new WeChat version is added,
**you do not need to upgrade this formula**.

### WeChat 4.x (build from source)

```bash
# 1. 克隆本 fork
git clone https://github.com/zengtianli/WeChatTweak.git
cd WeChatTweak

# 2. 编译
swift build -c release

# 3. 退出微信（打补丁时微信在运行会触发签名失效崩溃）
pkill -x WeChat

# 4. 体检（只读）：构建号是否支持、SIP 开关、签名/entitlements 是否完好、要不要 sudo、各补丁点状态，
#    最后一行直接给出这台机器该跑的命令
.build/release/wechattweak doctor

# 5. 打补丁。先不加 sudo：微信 4.1.13 起由 Sparkle 以当前用户身份更新，/Applications/WeChat.app 归你所有；
#    报 permission denied（老版本或用 root 装的包）再前面加 sudo。
#    默认同时打「阻止自动更新」（不打的话微信下次更新会把补丁连包换掉）；确要保留更新加 --no-block-update
#    Anti-recall and the update block are applied independently; the closing Summary lists each
#    result and reason. Exit code 0 when either was applied, an error only when neither could be
.build/release/wechattweak patch                    # 默认 = 静默变体（留消息、无提示）
# 或：留消息 + 仍显示撤回提示
.build/release/wechattweak patch --variant keeptip

# 6. 重新打开微信；再跑一次 doctor 应看到 ✅

# 想还原：把每个补丁点写回原始字节并重签名（微信恢复原样，自动更新也一并恢复）
.build/release/wechattweak restore

# 给脚本/GUI 用：同一趟检查的机器可读版本，overall 字段就是最终判决
.build/release/wechattweak doctor --json
```

> **Safety boundary of `restore`**: restoration writes back `expected[0]` and accepts both already-patched and already-original
> bytes, making repeated runs idempotent. Bytes that are neither original nor written by this tool (for example, changes by another tool) cause
> `expectedMismatch` and the write is refused. **The config entries for the five old 3.8.x builds have no `expected` field**,
> so there is no original value to restore. These are rejected as a whole **before any changes**, rather than partially restored (reinstall WeChat instead).

> **`doctor --json` is the GUI contract**: `overall` is one of `protected` / `partial` / `unprotected` /
> `unsupportedBuild` / `brokenBundle` / `mixed`; the verdict is computed only here.
> Consumers such as [Unrevoke](https://github.com/zengtianli/WeChatUnrevoke) **decode the result without deriving it again**:
> two separate implementations would disagree as soon as this file changes.
> The same JSON also carries `full_version` (the four-part version in WeChat's About window, e.g. `4.1.15.54`), `short_version`,
> `install_channel` (`appStore` / `direct`), `host_arch`, `arch_supported` and `write_blockers`.

> **Judged by processor architecture, not by whether the build number is known**: `wechat.dylib` is a universal binary and a Mac runs
> one slice of it. When a build has arm64 patch points only, `doctor` on an Intel Mac reports `unsupportedBuild`
> (`arch_supported: false`) and `patch` writes nothing and says why — changing the arm64 slice does nothing for the WeChat an Intel Mac
> runs, and earlier versions wrote it anyway and reported success. Apple Silicon users who run WeChat under Rosetta can set `WECHATTWEAK_HOST_ARCH=x86_64`.
>
> **The version table lists the builds with Intel (x86_64) coverage. Earlier builds have `keeptip` and the update block only; `silent` is available from 270692 on.**
> The points come from static analysis of the x86_64 slice of the official installers: the updater's 8 methods are resolved by name through the
> ObjC method table; the anti-recall point is the call that produces `newmsgid` inside the recall-XML parser (it now returns 0, so the store that
> follows writes 0 — the equivalent of `str xzr` on arm64), and the lookup, end check, conversion and field store around it match arm64 instruction
> for instruction, at the same field offset. Patching, diagnostics, strict signature verification and restoring were run on copies of the installers
> with `WECHATTWEAK_HOST_ARCH=x86_64`, checking the bytes of both slices. **Nothing was run on an Intel Mac and no real recalled message was
> received** — Intel users should test after patching, and run `wechattweak restore` and report if it misbehaves. `available_variants` in
> `doctor --json` lists the variants usable on this Mac.

> **"Permission denied" has five causes, each with its own fix**: when a write is refused, `patch` / `restore` print one more line,
> `Write blocked: <cause>`, with the fix — `needsAdmin` (files owned by root: use sudo), `immutable` (files are locked: `chflags -R nouchg`;
> an administrator password does not bypass a lock), `aclDeny` (an access-control entry denies writing), `readOnlyVolume` (WeChat is still on
> the disk image), `appManagement` (everything above is fine and macOS still refused: most likely System Settings → Privacy & Security →
> App Management has not been granted to the app that started this tool). `doctor` shows the first four read-only (`write_blockers`);
> the last one is only known after a real write, and `doctor` never makes a trial write.

> **The commands are the same with SIP on or off; the difference is how success is assessed** (`doctor` gives the appropriate verdict using `csrutil status`):
> - **SIP enabled** (most Macs): the system enforces entitlement checks. If a bundle loses its entitlements (as this tool did before 2026-09-02), WeChat is killed on launch. The `Entitlements` line in `doctor` must show `app-sandbox ✓, application-identifier ✓`; if it says `NONE`, reinstall WeChat and patch it again. Use this tool's default entitlement-preserving re-signing; do not manually run `codesign --remove-sign` or a bare `--deep --sign -`.
> - **SIP disabled**: damaged bundles can still launch, so “WeChat opens” proves nothing. Check the same `Entitlements` line, and verify on a copy of the original dmg before advising someone whose machine has SIP enabled.

> **Choose one of two mutually exclusive variants**: `--variant silent` (default) keeps messages without notices; `--variant keeptip` keeps messages and the “The other party recalled a message” notice. To switch, simply patch again using the other `--variant` (original-byte checks and idempotency make repeated patching safe). `keeptip` requires a `revoke-keeptip` patch location. Included builds: 269136 (tested on a real device), 269579/269626 (4.1.13, keeptip located using the same-generation signature `+0x7a0`), and 269110/269111 (derived from the geometric relationship `+0x794`, **not verified on a real device**). **For unlisted 4.x builds, you do not have to wait for me to add them**; choose either route:

```bash
# 路 1：让工具自己扫签名算出补丁点（不改 config.json）
.build/release/wechattweak patch --variant keeptip --auto-locate

# 路 2：先把补丁点固化进 config.json，再正常打
python3 tools/locate_revoke.py --append && swift build -c release
```

Both routes verify the original bytes before writing. A wrong address produces `expectedMismatch` and refuses the write instead of damaging WeChat.

Patching automatically re-signs the bundle: first the modified `wechat.dylib`, then the entire App with `--deep`, while **preserving the original entitlements of every component** (WeChat uses App Sandbox + Hardened Runtime; sandbox, camera, microphone, and app-group entitlements must all remain). It also injects two `com.apple.security.cs.*` keys so ad-hoc signing works. After signing, it compares every entitlement and fails if any are missing. See the header of `Sources/WeChatTweak/Resigner.swift` for details.

**Signing identity (since 2026-11)**: re-signing now uses **this Mac's own signing identity** by default instead of ad-hoc. On the first patch the tool creates a self-signed certificate that exists only on this Mac, in `~/Library/Application Support/WeChatTweak/signing/`, kept out of the keychain search list. Why: macOS binds Screen Recording, Microphone and Camera grants to the app's signing identity, and an ad-hoc identity changes with the bundle's contents (switching silent/keeptip, or re-patching after a WeChat update). System Settings still shows the switch ON, but the grant no longer matches and WeChat says screen recording is not allowed (WeChatUnrevoke #13). With the local identity, re-patching keeps the same identity and the grants stay valid. After signing, the tool asks macOS to validate a suspended launch; if that is refused it falls back to ad-hoc automatically. When the identity changes, the tool clears WeChat's stale grants, so macOS asks again the next time WeChat captures the screen or uses the mic/camera; allow it once. To keep the old behaviour: `--signing adhoc`.

### WeChat 3.8.x (upstream Homebrew; 3.8.x only)

```bash
brew install sunnyyoung/tap/wechattweak
wechattweak patch
```

> ⚠️ **Test after installation**: have someone send you a message and recall it, then confirm the message remains. Only an actual received recall can verify that anti-recall works.
>
> **To restore**: download WeChat again from the [official website](https://mac.weixin.qq.com/) and install it over the existing copy.

## How it works

Recall is not a local action: after the other person recalls a message, the server pushes a `revokemsg` command to your client. The client's `parseRevokeXML` (in `wechat.dylib`) parses it, then deletes the local message and inserts a recall notice. **The message is already on your machine**; recall tells the client to delete it afterward.

The patch changes a branch instruction near this function's entry:

```
488319c: bl   0x4431b58      ; 判断这是不是要执行的撤回，结果放 w0
48831a0: cbz  w0, 0x488339c   ; w0==0 才跳过删除；正常 w0≠0 → 往下执行删消息
```

It changes `cbz w0, X` (`E00F0034`, conditional branch) to `b X` (`7F000014`, unconditional branch) with the same target, so the **deletion logic is always skipped**. Recall commands are still received and parsed, but the actual message-deletion code is never reached: the message behaves as if it had never been recalled.

Both `cbz` and `b` are fixed-width 4-byte instructions with the same target offset. This is an **in-place, equal-length replacement** that changes only 4 bytes without altering the binary layout. It adds no notice-rendering code and merely removes the deletion action, so anti-recall is **silent**: the message stays and no notice appears.

The patch location is uniquely identified across the entire arm64 slice using the geometry of `parseRevokeXML` (an entry `stp` prologue, `cbz w0` at `entry+0x270`, and `str x0,[x19,#newmsgid]` at a fixed distance; encodings vary by generation, as described in [Adding a version](#新增一个版本)). Disassembly and original bytes are checked individually. The reverse-engineering method draws on [fzlzjerry/wechat-antirecall](https://github.com/fzlzjerry/wechat-antirecall).

## Why the current release is silent

The `cbz` at `0x48a03b0` guards the recall message's **XML parsing branch**. Reverse engineering confirmed that the containing function is `MessageSystemExtInfo::TryParseMessageXML`, and the `cbz` tests whether this msgType is `revokemsg`. Replacing `cbz` with `b` makes the parser **skip the entire revokemsg branch**, so neither `newmsgid` (the local message to delete) nor `replacemsg` (the recall-notice text) is parsed from the XML.

The downstream code that deletes a local message by `newmsgid` and inserts a notice from `replacemsg` consequently receives no input; neither action occurs. Keeping the message without a notice is therefore **a consequence of skipping parsing**: notices are not disabled separately; their input is cut off at the start.

In other words, silence is a tradeoff of **this particular patch location**, not a fundamental limitation. Preserving parsing while blocking only downstream deletion can keep both the message and the notice (see the next section).

<a id="留提示变体--variant-keeptip"></a>

## Keep-notice variant (`--variant keeptip`)

Apply this variant with `.build/release/wechattweak patch --variant keeptip`: **the message remains, along with the “The other party recalled a message” notice**.

The approach is the opposite of the silent patch: leave parsing intact and **invalidate newmsgid**. In recall XML, `newmsgid` specifies the local message to delete and `replacemsg` contains the notice text. The parser `TryParseMessageXML` (entry `0x48a0140`) stores the parsed `newmsgid` into the structure at `0x48a0b44`:

```
0x48a0b44: str  x0,  [x19, #0x168]   ; 60B600F9  把 newmsgid 存进结构体（要删的目标）
```

For 269136, the keep-notice variant makes two equal-length byte changes:

| Patch location | Original bytes → new bytes | Effect |
|---|---|---|
| `0x48a03b0` (`cbz w0`) | `E00F0034` → `E00F0034` (restore; also accepts `7F000014` on machines with the silent patch) | Parsing runs normally, allowing notices to render |
| `0x48a0b44` (`str x0,[x19,#0x168]`) | `60B600F9` → `7FB600F9` (`str xzr`) | Stored `newmsgid` = **0**; downstream deletion by id=0 finds no target → deletion fails and the message remains |

The parsed recall notice is inserted normally, while deletion misses its target because `newmsgid` is zero. This `str x0`→`str xzr` approach comes from the `revoke-tip` mode in [fzlzjerry/wechat-antirecall](https://github.com/fzlzjerry/wechat-antirecall). That project also offers `--runtime-tip` to inject custom notice text at runtime; this fork does not include it and uses only byte patches with the default notice.

> **Correction to an earlier assessment**: earlier reverse-engineering notes assumed that keeping notices required locating and NOPing the downstream local-message deletion call. That work was shelved because the call's receiving side lay beyond virtual dispatch/chained fixups and was difficult to locate statically. **That approach was mistaken**: there is no need to locate the deletion call; zeroing `newmsgid` where it enters the structure makes deletion miss its target. The `revoke-tip` implementation from fzlzjerry provided the correct reference.
>
> **Status**: the byte patch is implemented and was tested on a real device with build 269136 (4.1.11). **Private chats** retain messages and show notices; **group chats** retain messages without notices, as with silent mode. (Static verification: after patching, `0x48a03b0` = `cbz w0` and `0x48a0b44` = `str xzr`, structurally identical byte for byte to fzlzjerry's `revoke-tip` patch for 269110.)
>
> **Why group chats show no notice**: throughout the revoke module (`0x48a0140..0x48ad700`), only `0x48a0b44` writes the newmsgid field `[x19,#0x168]`, shared by private and group chats. Private-chat notice insertion does not depend on newmsgid, so it still works. Group-chat rendering uses newmsgid to choose the message below which to attach the notice; zeroing it also disables that insertion, leaving group chats silent. This downstream consumer uses virtual dispatch/chained fixups, so a separate group-notice patch location cannot be identified statically with byte patching alone.
>
> **For build 269136, runtime injection (fzlzjerry `--runtime-tip`) does not fix group chats either.** Inspection of its `Runtime.mm` confirms that its hook only **rewrites the replaceMsg notice text** after parsing, still zeroes newmsgid, and relies on WeChat's **native** code to insert the notice. There is no independent insertion call anywhere (zero objc_msgSend/selector). It reaches the same newmsgid=0 state as this byte patch, so native group insertion still does not trigger. For that build, the actual solution is to preserve the real newmsgid so native notices can be inserted and anchored in both private and group chats, then NOP the downstream deletion call. That virtually dispatched call cannot be located statically; it requires dynamic lldb investigation (trigger a real group-chat recall, break on the WCDB deletion primitive, and inspect the backtrace). This 269136 conclusion does not apply to 270416, which has different group-notice behavior and its own conditional patch above.

<a id="新增一个版本"></a>

## Adding a version

A WeChat update changes the build number and all addresses. The patch locations' geometric features remain stable across versions, however, so **manual reverse engineering is unnecessary**: run the automatic locator:

```bash
# 路 0：参考实现多半已收录 —— 直接同步（revoke / revoke-keeptip / update 三个 target；已有构建号缺 update 也会补）
python3 tools/sync_ref.py --dry-run && python3 tools/sync_ref.py

# 对当前 /Applications/WeChat.app 自动定位防撤回点，打印可粘贴的 config.json 条目
python3 tools/locate_revoke.py

# 定位后直接把条目追加进本仓库 config.json（该构建号不存在时才加）
python3 tools/locate_revoke.py --append

# 再定位「阻止自动更新」的 8 处并追加进同一条目（走 ObjC 方法表，见下）
python3 tools/locate_update.py --append

# 也可指定 App 或直接指定 dylib
python3 tools/locate_revoke.py -a /path/to/WeChat.app
python3 tools/locate_revoke.py -d /path/to/wechat.dylib
python3 tools/locate_update.py --dylib /path/to/wechat.dylib --version 2696xx
```

**Automatic-update patch locations do not use byte signatures**: the WeChat 4.x updater is the Objective-C class `XAppUpdateManager`. The locator parses `__objc_classlist → class_ro_t → 方法表` and obtains IMPs by method name. It writes `ret` at the entry of `startUpdater` / `checkForUpdates:` / `startBackgroundUpdatesCheck:` / `enableAutoUpdate:`, changes the getters `automaticallyDownloadsUpdates` / `canCheckForUpdate` to `mov w0,#0; ret`, and changes setters to `ret` (the approach in fzlzjerry/wechat-antirecall's MAINTAINING.md). After finding a name, it checks the entry-instruction shape (function prologue / `ldrb w0,[x0,#f]; ret` / `strb w2,[x0,#f]`); a matching name with unexpected code is rejected. Class and method names live in the `update` section of `signatures.json` (SSOT), with the same data built into the CLI (`UpdateLocator.swift`). For a 4.x build whose config lacks `update`, `patch` locates it on demand and reports an error if it fails, rather than silently proceeding.

The locator searches for this signature and requires **exactly one match in the whole slice**: at the `parseRevokeXML` entry `E`, `E+0x270` is `cbz w0`, and `E+0x270+delta` is `str <Xt>,[x19,#newmsgid]` (originally `str x0`, or `str xzr` if keeptip is already installed; both are accepted).

Every few versions, WeChat recompiles this function, changing the `cbz` branch distance, the `newmsgid` field offset, and the distance `delta` between the two locations together. Each such change defines a generation. **Three generations are known**, summarized from the full fzlzjerry/wechat-antirecall `patches.json` and built into both locator implementations. **Run the locator on a new build first; manual work is needed only if all three generations fail to match**:

| Generation | WeChat builds | Original `cbz` bytes → silent patch | newmsgid field | keeptip location = silent location + | `str x0` → `str xzr` |
|---|---|---|---|---|---|
| Three | 269574 ~ 269626 (4.1.13) | `40100034` → `82000014` | `[x19,#0x1c8]` | `0x7a0` | `60E600F9` → `7FE600F9` |
| Two | 269332 ~ 269341 (4.1.12) | `40100034` → `82000014` | `[x19,#0x198]` | `0x7a0` | `60CE00F9` → `7FCE00F9` |
| One | ≤ 269136 (4.1.10 / 4.1.11) | `E00F0034` → `7F000014` | `[x19,#0x168]` | `0x794` | `60B600F9` → `7FB600F9` |

The signature's **two anchors are exactly the patch locations for the two variants**, so the locator outputs both `revoke` and `revoke-keeptip` targets in one pass (generation one shown here):

| Variant | Patch VA | `expected` | `asm` |
|---|---|---|---|
| `revoke` (silent) | `E+0x270` | `E00F0034` | `7F000014` |
| `revoke-keeptip` | `E+0x270` (restore cbz) | `E00F0034` or `7F000014` | `E00F0034` |
| `revoke-keeptip` | `E+0xA04` | `60B600F9` | `7FB600F9` |

Thus, keeptip location = silent location `+ delta`, a constant across builds within a generation. The CLI also implements this derivation: when config lacks `revoke-keeptip`, `patch --variant keeptip --auto-locate` scans the same signatures and computes the location directly (Swift implementation: `Sources/WeChatTweak/RevokeLocator.swift`). **An unlisted keeptip location for a build no longer leaves you waiting for someone to add data**.

At the first anchor, both locators (Python and the built-in CLI implementation) **accept the original `cbz` and the already-patched silent `b`**, with generation-specific encodings. Otherwise, machines that have already run `--variant silent`—exactly those whose users may want to switch to keeptip—would fail to match the signature.

After obtaining the entry: run `swift build -c release` → confirm with `wechattweak versions` → patch and test a real recall. By default, `versions`/`patch` **read this repository's local `config.json`** (first in cwd, then by searching upward from the executable). Versions added with `--append` therefore take effect directly without `-c`; the remote source is used only if no local file is found.

> If the locator reports zero or multiple matches, the build has recompiled `parseRevokeXML` into a new generation. Extract the slice with `lipo -thin arm64`, manually review its geometry, and add the new generation's five parameters to `GENERATIONS` in `tools/locate_revoke.py` and `signatures` in `RevokeLocator.swift` (both must stay synchronized). The easiest reference is fzlzjerry/wechat-antirecall's `patches.json`: if it already includes a neighboring build, read the new encodings from that entry (this is how 269579 was identified on 2026-08-28). Manual fallback: patch location = entry `E + 0x270`; replace that `cbz w0` with an equal-length `b` to the same target.

## FAQ

- **WeChat crashes or will not open after patching (multiple reports from 269579 onward, #1038)**: versions before 2026-09-02 stripped all entitlements during re-signing (sandbox, camera, microphone, app-group, and Team ID). AMFI then killed WeChat on Macs with SIP enabled; the maintainer's SIP-disabled machine concealed the problem. **Fixed**: original entitlements are now preserved per component, and `cs.disable-library-validation` / `cs.allow-unsigned-executable-memory` are injected (the same approach as fzlzjerry/wechat-antirecall). Every entitlement is compared after re-signing; any loss causes an error rather than a success report. **Bundles damaged by old versions cannot be recovered** because their entitlements have been removed from the files. Reinstall WeChat from <https://mac.weixin.qq.com>, pull the latest code, run `swift build -c release`, and patch again.
- **`WeChat is still running`**: WeChat takes a few seconds to exit after ⌘Q, and its helper processes exit a few seconds after the main process. Wait until `pgrep -fl WeChat.app/Contents/MacOS` returns no output before patching.
- **Anti-recall stops working after a while**: WeChat's automatic updater has almost certainly replaced the entire App (check whether the build number changed with `wechattweak versions`). Versions before 2026-09-03 did not block updates; `defaults write com.tencent.xinWeChat SUEnableAutomaticChecks -bool NO` also failed because WeChat resets it on every launch. `patch` now blocks updater entry points by default; apply it again. To upgrade WeChat later, download the dmg from <https://mac.weixin.qq.com>, install it over the existing copy, and reapply the patch.
- **What to do with SIP enabled or disabled**: run `wechattweak doctor` first. The commands are identical but the assessment differs; see [Installation & usage](#安装--使用) above. If SIP is enabled and the `Entitlements` line says `NONE`, reinstall WeChat.

- **`Unsupported version`**: your build is not in `config.json`. First run `python3 tools/sync_ref.py` (the reference implementation probably already includes it); otherwise run `python3 tools/locate_revoke.py --append`, followed by `swift build`. If a local entry has been added but the error persists, confirm you are using the binary built from this repository (local config is preferred by default; `-c` is unnecessary).
- **`config.json has no revoke-keeptip patch point for WeChat build XXXXXX yet`**: **your version is not inherently unsupported**; its keeptip location simply has not been listed (early entries were manually collected from issue comments and included only the silent location). keeptip location = silent location `+ delta` (`0x794` / `0x7a0` by generation), which can be computed automatically. Add `--auto-locate` to scan immediately, or first run `python3 tools/locate_revoke.py --append && swift build -c release` to persist it in config.
- **Even `sudo` reports `You don't have permission to save "wechat.dylib"`**: macOS 14+ **App Management** protection is blocking the operation; `sudo` does not bypass it. In System Settings → Privacy & Security → **App Management**, enable your terminal (Terminal/iTerm/VS Code), quit and reopen it, then patch again. See [`docs/user-blockers.md`](docs/user-blockers.md).

## References

- [Implementing recall interception in the macOS WeChat client](https://blog.sunnyyoung.net/wei-xin-macos-ke-hu-duan-lan-jie-che-hui-gong-neng-shi-jian/) (upstream author)
- [fzlzjerry/wechat-antirecall](https://github.com/fzlzjerry/wechat-antirecall) (reverse-engineering reference for WeChat 4.x anti-recall)
- Upstream project: [sunnyyoung/WeChatTweak](https://github.com/sunnyyoung/WeChatTweak)

## License

[AGPL-3.0](LICENSE) (retained from upstream).
