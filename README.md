# WeChatTweak

**中文** | [English](README_EN.md)

[![GitHub](https://img.shields.io/badge/GitHub-black?logo=github&logoColor=white)](https://github.com/zengtianli/WeChatTweak)
[![Upstream](https://img.shields.io/badge/Upstream-sunnyyoung-blue?logo=github&logoColor=white)](https://github.com/sunnyyoung/WeChatTweak)
[![License](https://img.shields.io/badge/License-AGPL--3.0-green)](LICENSE)

一个用于修改 macOS 微信客户端的命令行工具。

> **English** — Upstream [sunnyyoung/WeChatTweak](https://github.com/sunnyyoung/WeChatTweak) (13.8k★) stopped
> at **February 2026** and does not cover WeChat 4.x, which moved the message logic out of the main binary into
> `Contents/Resources/wechat.dylib`. **This fork does**: it locates the 4.x patch points, verifies the original
> bytes before writing anything, and re-signs the bundle **keeping its entitlements** (a bare
> `codesign --deep --sign -` strips them, and WeChat then refuses to launch on any machine with SIP on).
> Anti-recall + auto-updater block for selected WeChat builds through `270861` (4.x patches: arm64; Intel for 4.2.2 builds 270861 / 270855, 4.2.1 builds 270692 / 270690 / 270688, 4.2.0 builds 270390 / 270388 / 270353 / 270352 / 270348 / 270345 and 270135 / 270134 / 270102).
> Prefer a GUI? → **[Unrevoke](https://github.com/zengtianli/WeChatUnrevoke)**.

---

## 🖥 想要图形界面 → [Unrevoke](https://github.com/zengtianli/WeChatUnrevoke)

命令行版要你自己查构建号、自己选子命令、微信每次更新后记得再跑一遍。
**[Unrevoke](https://github.com/zengtianli/WeChatUnrevoke)** 是本引擎的图形前端：自己认版本、一个按钮、
微信更新后自己把补丁打回去、出错一键还原。内嵌的就是这个仓库编出来的 `wechattweak`，
补丁库也是这个仓库的 `config.json`（所以新微信版本收录进来后，装着的 app 自己就能拿到，不用更新 app）。

[下载 v1.0](https://github.com/zengtianli/WeChatUnrevoke/releases/latest) · 同为 AGPL-3.0

---

> **本 fork 与上游的关系**：上游 [sunnyyoung/WeChatTweak](https://github.com/sunnyyoung/WeChatTweak)
> （13.8k★、1.6k fork）**最后一次提交停在 2026 年 2 月**，而微信 4.x 把撤回逻辑整体搬进了
> `Contents/Resources/wechat.dylib`，它知道的补丁点全部失效。本 fork 从 4.1.10（build 268880）接上，
> 现已收录至 **build 270861（4.2.2）**（并非覆盖期间每一个构建号；4.x 补丁以 arm64 为主，Intel 见版本表），并且：
>
> - 支持**按目标 dylib** 打补丁（4.x 的逻辑不在主程序里了）
> - **写入前校验原始字节** —— 打错版本直接报错，不会盲写把微信弄坏
> - 重签名**保住 entitlements** —— 剥掉它们的微信在开着 SIP 的机器上根本起不来（上游 issue #1038 里那批人遇到的就是这个）
> - 默认同时拦住微信自带的自动更新（不拦的话，下次更新整包替换会把补丁抹掉，已经发生过四次）

## 功能

| 功能 | 说明 | 微信 3.8.x | 微信 4.x（已收录构建，至 270861） |
| --- | --- | :---: | :---: |
| **防撤回（静默变体）** | 别人撤回的消息原样留在聊天里，不弹提示 | ✓ | ✓（当前发布版） |
| **防撤回（留提示变体）** | 别人的消息留着且有撤回提示；本人撤回按微信原生行为 | ✓ | ✓（`--variant keeptip`，私聊和群聊的验证结果见版本表） |
| **阻止自动更新** | 拦住自动升级，避免升级把补丁还原（微信更新是整包替换，四次把补丁静默抹掉；`defaults write` 关不掉） | ✓ | ✓（`patch` 默认同时打；与防撤回相互独立，拦不住时照打防撤回并说明原因；`--no-block-update` 关） |
| **客户端多开** | 同时登录多个账号 | ✓ | ✓（`wechattweak clone`：一条命令做出第二个微信，见下） |

> **微信 4.x 上有两种防撤回变体，打补丁时用 `--variant` 选**：
> - **`--variant silent`（默认）**：撤回被拦在最上游的解析器，消息留着，但不弹「对方撤回了一条消息」提示。
> - **`--variant keeptip`**：消息留着 **且** 仍显示撤回提示。通常让解析器照跑并把要删除的 `newmsgid` 清零；270416、270627、270688、270690、270692、270855、270861 是例外，会按撤回文案区分本人撤回与他人撤回，见下文。无条件清零的思路（改 `str x0`→`str xzr`）来自参考实现 [fzlzjerry/wechat-antirecall](https://github.com/fzlzjerry/wechat-antirecall) 的 `revoke-tip` 模式。
>
> `keeptip` 变体在 **build 269136（4.1.11）实机实测**：**私聊**撤回后消息保留且显示提示；**群聊**撤回消息虽保留、但仍无提示（表现同静默变体）。根本矛盾：`newmsgid` 同时控制「删哪条消息」和「群聊提示插到哪条下面」——清零它虽保住了消息，却也让群聊提示的原生插入不再触发（私聊提示不依赖 newmsgid，故照出）。群聊要出提示，必须保留真 newmsgid、转而在下游掐掉那次删除调用；该删除调用经虚派发分发、静态定位不到，需动态（lldb）定位，属独立工程（见[「留提示」变体](#留提示变体--variant-keeptip)末尾）。issue [#1038](https://github.com/sunnyyoung/WeChatTweak/issues/1038) 中 wuliyc 报告过在 4.1.11 上的同类效果（未说明群/私聊范围）。

> **build 270416（4.2.0）、270627、270688、270690、270692（4.2.1）、270855 和 270861（4.2.2）例外**（下文以 270416 为例；270627 由贡献者在真机验证，270688、270690、270692、270855、270861 用同一段条件补丁，只在模拟器里逐例跑过）：该版本群聊里他人的撤回提示已验证正常。为避免 Mac 上本人撤回出现两条相同提示，`keeptip` 在解析收尾处检查撤回 XML：匹配「你撤回／你收回／你回收」或 `You recalled` 时保留真实 `newmsgid`，由微信原生删除本人撤回的消息；其他撤回仍清零 `newmsgid`，维持防撤回和提示。贡献者已在 270416 真机上验证私聊、群聊的撤回提示，以及群聊里本人撤回只出现一次提示（PR #12）。合并后修正了英文 `You recalled` 的比较常量（原值按字节是 `Yuo `，英文界面永远匹配不上），并在模拟器里用中英文本人／他人撤回文案逐例跑过这段条件补丁；英文界面的本人撤回仍待真机复测。
>
> **用 `wechattweak clone` 创建独立数据的微信副本**（[#11](https://github.com/zengtianli/WeChatTweak/issues/11)）：
>
> ```sh
> wechattweak clone                     # 从 /Applications/WeChat.app 做出 ~/Applications/WeChat2.app
> wechattweak clone --to ~/Applications/WeChat3.app --bundle-id com.tencent.xinWeChat3   # 再来一个
> ```
>
> 不需要 sudo，主微信只读、可以开着。副本是整包克隆（APFS 上不额外占磁盘），有自己的包名、登录和聊天记录（`~/Library/Containers/<包名>/`），并继承主微信当前的防撤回状态；之后可用 `patch -a <副本>` 单独改。微信升级后再跑一次同样的命令即可按新版重做副本，聊天数据不在包里、不受影响。
>
> 要点与限制：
> - 副本的内置更新器必须在二进制里关掉，否则下次自动更新会把副本换回官方包、包名变回 `com.tencent.xinWeChat`，启动一秒就静默退出。所以**官网版微信的构建要已收录**（`doctor` 的 update block 能打上）才能做副本；做不到时命令直接报错、不留半成品。App Store 版包里没有更新器，不受此限。
> - 副本去掉了沙盒和腾讯应用组等权限：带着它们的副本和主微信同时开会在 WeChatAppEx 里闪退（270102 实测）。副作用是副本会在 `~/Documents/app_data/` 下写崩溃记录和日志；聊天数据仍在它自己的容器目录。
> - 副本首次用到截屏、麦克风、摄像头时要单独授权一次；默认用本机固定签名身份，重做副本后授权不失效。
> - 已在 4.1.15.22（270102，官网版，arm64，SIP 关闭的机器）实测：副本与主微信同时运行、各自数据目录独立。SIP 开启的机器、真实登录后的长期使用仍待反馈。多开是否触发微信风控不在本工具可控范围内，风险自负。
>
> **微信 4.2.0.54（build 270390，Apple Silicon）同包多开**。退出微信，运行 `wechattweak patch`，再打开微信。运行 `open -n /Applications/WeChat.app` 从同一个 App 启动第二个实例。单实例检查补丁随两种防撤回模式应用，`wechattweak restore` 可还原。已在 SIP 开启的 Mac 上用隔离包验证，同一份 App 的两个进程都创建了窗口，并同时运行至少 30 秒。两个实例使用同一个 Bundle ID 和容器。两个已登录账号的长期并行使用仍待验证。
>
> **build 269602** 也有 `multiInstance` 补丁，已在同 Bundle ID 的应用副本并行启动实验中验证。

> **build 269602 同时支持两个防撤回变体**，但二者的静默点不同：`silent` 使用 EchoXml 复核的 `revokemsg` 分类函数 8 字节返回桩；`keeptip` 会先还原这个分类函数，再使用同一 arm64 切片中已验证的 `parseRevokeXML` 几何签名（保留 `cbz`，并把 `newmsgid` 写入改为 0）。两组原始字节均在官方 269602 arm64 切片（SHA-256 `413c1246…a4b70568abd6`）核对；真实聊天撤回仍应自行实测。

## 支持的版本

工具按 **构建号**（`CFBundleVersion`，即 `wechattweak versions` 打印的数字）匹配，不是营销版本号。

2027-01-02：官网版 **4.2.2.13（270861）** 的 `keeptip`（Apple 芯片）换了做法：撤回提示紧贴在被撤回的那条消息下面，不再掉到聊天末尾（[WeChatUnrevoke #17](https://github.com/zengtianli/WeChatUnrevoke/issues/17)）。撤回通知里带着被撤消息的编号，补丁按它找到原消息，在原位插一行提示，原消息不删；本人撤回照旧由微信处理。打过旧补丁的，联网退出并重开 WeChatUnrevoke 刷新补丁库，再点「补齐」即可。补丁和模拟测试在 `tools/patches/recall-mark-270861/`。Intel 和其他构建还是老样子。

2027-01-01：补丁库新增官网版微信 **4.2.2** 的 2 个构建：**4.2.2.13（270861）** 和 4.2.2.7（270855），arm64 + Intel。解析函数和 270692 逐条一致，补丁点整体平移，条件补丁原样复用。同时 **Intel 首次有了 `silent`（静默）**，覆盖 270861、270855、270692：和 arm64 改的是同一处判断（`je` 改 `jmp`，2 字节）。官网 12-24 起提供 270861。联网退出并重开 WeChatUnrevoke 即可刷新补丁库。

2026-12-23：补丁库新增官网版微信 **4.2.1.100（270692，arm64 + Intel）**，与 270690 同代，补丁点整体平移，条件补丁原样复用。官网 12-17 起提供这一版。联网退出并重开 WeChatUnrevoke 即可刷新补丁库。

2026-12-13：补丁库新增官网版微信 **4.2.1.98（270690，arm64 + Intel）**。和 270688 同属 4.2.1 这一代签名，补丁点整体平移，条件补丁原样复用。这是配置更新，使用 GUI 的用户联网退出并重开 WeChatUnrevoke 即可刷新补丁库。

2026-12-10：补丁库新增微信 **4.2.1** 的 2 个构建：官网版 4.2.1.96（270688，arm64 + Intel），以及 270627（arm64，[PR #14](https://github.com/zengtianli/WeChatTweak/pull/14)，感谢 @vvanglro）。4.2.1 重新编译了 `parseRevokeXML`，`signatures.json` 新增一代。这是配置更新，使用 GUI 的用户联网退出并重开 WeChatUnrevoke 即可刷新补丁库。

2026-11-22：补丁库新增微信 **4.2.0** 的 7 个构建：官网版 4.2.0.9 / .12 / .16 / .17 / .52 / .54（270345 / 270348 / 270352 / 270353 / 270388 / 270390，arm64 + Intel），以及 270416（arm64，PR #12）。4.2.0.52 起 `parseRevokeXML` 重新编译，`signatures.json` 新增一代（留提示点距静默点 0x7c8），`--auto-locate` 和 `tools/locate_revoke.py` 都能认出。各构建的官方安装包 SHA256 记在 `config.json` 对应条目的 `source` 字段。这是配置更新，使用 GUI 的用户联网退出并重开 WeChatUnrevoke 即可刷新补丁库。Intel 补丁点是对官方安装包 x86_64 部分静态定位的，没有 Intel 真机实测。

2026-10-21：源码补丁库新增 **4.1.15.55 / 270135**，覆盖 arm64 与 x86_64。官方安装包 SHA256 为 `ceea355d5c93419658f777fdd1010f9b19d14fab6dc552af9c208cddad7f248f`；这是配置更新，不是 GUI 新版。下文旧构建的实测仍属历史证据。**34888 / 4.1.7.57** 尚未支持：逻辑位于主程序，三代定位签名均未命中。重新编译同一份补丁库不会增加支持。

当前适配以**微信官网最新稳定版**为准。2027-01-01 核对官网安装包为 **4.2.2.13（build 270861）**，已提供 Apple Silicon 与 Intel 补丁。4.2.0、4.2.1、4.2.2 都先后发过多个构建，界面上只显示前三位，补丁地址各不相同，以构建号为准。其他未收录构建建议从[微信官网](https://mac.weixin.qq.com/)更新到这版，再重新打补丁。官网版和 App Store 版的补丁都以各自的构建号为准，即使显示的版本相同，也不能互套地址。

270100 的定位样本是 2026-09-24 从[官网下载地址](https://dldir1.qq.com/weixin/Universal/Mac/WeChatMac.dmg)取得的安装包（2026-09-18 发布），SHA-256 为 `b73319ea3ef7f5f2f6f1403b0bed87ac75b5f5b70f0951ea61bad2d9449857f8`。269631 的定位样本来自[腾讯官方安装包](https://dldir1.qq.com/weixin/Universal/Mac/xWeChatMac_universal_4.1.13.63_269631.dmg)，SHA-256 为 `b247b2cc9dd2122024d6facf9f3c464f2564f106266851d439853bacc7013de9`。270134 的定位样本是 2026-10-10 从腾讯官方地址 `https://dldir1.qq.com/weixin/Universal/Mac/xWeChatMac_universal_4.1.15.54_270134.dmg` 取得的安装包，SHA-256 为 `a51d3f1bc7f47f204865270659806ed32fbb0ff3acade9b8952d4d403682a0b9`；270102 的样本是 `xWeChatMac_universal_4.1.15.22_270102.dmg`，SHA-256 为 `d87de447a43cd2d59aef441d3a8b32aad255427289581afcffc90aee0735dfc2`。270115 的定位样本是 2026-10-15 从 [Mac App Store](https://apps.apple.com/cn/app/id836500024)（中国区，App ID `836500024`）安装的 4.1.15（`CFBundleVersion` 270115），App Store 只提供当前版本，无法按构建号下载历史版本，核对前请先用 `wechattweak versions` 确认构建号；样本为打补丁前自动留存的 `wechat.dylib.270115.bak`（Apple Mac OS Application Signing 签名，Team ID `5A4RE8SF68`），整份 universal dylib 的 SHA-256 为 `960222a9872c89a8ce14567427f2bb3e715435adbbd8723465ff7c253bb8fb30`，其中原始 arm64 切片（`lipo -thin arm64`，fat 偏移 `181452800`，长 `169368160` 字节）的 SHA-256 为 `6d3feb56043cb63d2ff3f77aa32115abbfe7a2f28b3ab1ab59886ee625703e4b`。使用 GUI 的用户联网退出并重开 WeChatUnrevoke 即可刷新补丁库，无需为此次配置更新重新安装 GUI。微信升级会清除补丁，升级后仍需重新开启并检查保护。

| 构建号 | 微信版本 | 防撤回 | 阻止自动更新 |
| --- | --- | :---: | :---: |
| 270861 | 4.2.2.13 官网版，arm64 + Intel | 官方安装包副本上验证两种变体写入、重复写入、双向切换、体检、严格签名校验，还原后全部补丁点与原包逐字节一致；Intel 两种都有。arm64 的 `keeptip` 2027-01-02 在真实私聊里试过：提示紧贴被撤回的那条；群聊、本人撤回只在模拟器里跑过，Intel 真机未测 | 两架构各 8 处，同上 |
| 270855 | 4.2.2.7 官网版，arm64 + Intel | 官方安装包副本上验证两种变体写入、重复写入、双向切换、体检、严格签名校验，还原后全部补丁点与原包逐字节一致；Intel 两种都有。真实聊天和 Intel 真机未测 | 两架构各 8 处，同上 |
| 270692 | 4.2.1.100 官网版，arm64 + Intel | 官方安装包副本上验证两种变体写入、重复写入、双向切换、体检、严格签名校验，还原后全部补丁点与原包逐字节一致；Intel 两种都有。真实聊天和 Intel 真机未测 | 两架构各 8 处，同上 |
| 270690 | 4.2.1.98 官网版，arm64 + Intel | 官方安装包副本上验证两种变体写入、重复写入、双向切换、体检、严格签名校验，还原后全部补丁点与原包逐字节一致；Intel 仅 keeptip。真实聊天和 Intel 真机未测 | 两架构各 8 处，同上 |
| 270688 | 4.2.1.96 官网版，arm64 + Intel | 官方安装包副本上验证两种变体写入、重复写入、双向切换、体检、严格签名校验，还原后全部补丁点与原包逐字节一致；Intel 仅 keeptip。真实聊天和 Intel 真机未测 | 两架构各 8 处，同上 |
| 270627 | 4.2.1，arm64（安装包未取得存档） | 贡献者真机验证（PR #14）：对方撤回保留原消息且只提示一次，自己撤回不重复提示 | 8 个更新点（贡献者定位） |
| 270416 | 4.2.0，arm64（安装包未公开存档） | 贡献者真机验证（PR #12）。`keeptip` 对本人撤回保留真实 ID、按微信原生处理，他人撤回仍清零 ID 保留消息和提示；英文界面的本人撤回待复测 | 8 个更新点（贡献者定位） |
| 270390 | 4.2.0.54 官网版，arm64 + Intel | 贡献者在开启 SIP 的 Mac 上验证静默、留提示、双向切换、严格签名校验和还原（PR #13），合并后在官方安装包副本上复跑通过；Intel 仅 keeptip。真实聊天撤回待实测 | 两架构各 8 处，写入后体检通过 |
| 270388 | 4.2.0.52 官网版，arm64 + Intel | 官方安装包副本上验证两种变体写入、重复写入、双向切换、体检、严格签名校验，还原后全部补丁点与原包逐字节一致；Intel 仅 keeptip。真实聊天和 Intel 真机未测 | 两架构各 8 处，同上 |
| 270353 | 4.2.0.17 官网版，arm64 + Intel | 同 270388 | 同 270388 |
| 270352 | 4.2.0.16 官网版，arm64 + Intel | 同 270388（arm64 与参考实现一致） | 同 270388 |
| 270348 | 4.2.0.12 官网版，arm64 + Intel | 同 270388 | 同 270388 |
| 270345 | 4.2.0.9 官网版，arm64 + Intel | 同 270388 | 同 270388 |
| 270135 | 4.1.15.55 官网版，arm64 + Intel | 两架构原始字节、独立 dylib 写入/幂等/逐字节还原通过；真实聊天和 Intel 真机未测。Intel 仅 keeptip | 两架构各 8 个方法已核对并在独立 dylib 上写入；本构建整包重签未复验 |
| 270134 | 4.1.15.54 官网版，arm64 + Intel（见下） | ✓（官方安装包副本在开启 SIP 的 Mac 上已验证 keeptip 与 silent 写入、体检、严格签名校验和还原，还原后 11 处补丁点与原包逐字节一致；真实聊天撤回待用户实测） | ✓（8 处原始字节已核对，写入后体检通过） |
| 270115 | 4.1.15.35 App Store 版，arm64 | ✓（贡献者用 `tools/locate_revoke.py` 在 App Store 原版上定位（第三代签名），反汇编核对 `cbz w0` / `str x0,[x19,#0x1c8]`；副本上在开启 SIP 的 Mac 上验证 keeptip 与 silent 写入、体检、严格签名校验和还原，还原后两处补丁点恢复原始指令；keeptip 已由两位贡献者在各自的 App Store 安装上经真实聊天撤回实测（第二台机器独立复现样本哈希与补丁点，见 PR #9），silent 的真实聊天效果未实测；Intel 未验证） | 不适用：App Store 版没有微信内置更新器（无 `XAppUpdateManager`），`patch` 自动跳过；想保住补丁请在 App Store 设置里关闭自动更新 |
| 270102 | 4.1.15.22 官网版，arm64 + Intel（见下） | ✓（同上，同一流程在 4.1.15.22 原包副本上通过；补丁点与 fzlzjerry/wechat-antirecall 及本仓定位器的结果三方一致） | ✓（8 处原始字节已核对，写入后体检通过） |
| 270100 | 4.1.15 官网版，arm64 | ✓（官方安装包副本已验证 keeptip 写入、体检、签名校验和还原；真实聊天撤回待用户实测） | ✓（8 处原始字节已核对，写入后体检通过） |
| 269631 | 4.1.13.63 官网版，arm64 | ✓（原版副本已验证默认 keeptip 写入、体检和还原；真实聊天撤回待用户实测） | ✓（8 处原始字节已核对，写入后体检通过） |
| 269627 | 4.1.13 | ✓（本机已打，补丁点由 `tools/locate_revoke.py` 定位） | ✓（`tools/locate_update.py` 定位，8 处） |
| 269626 | 4.1.13 | ✓（本机实测） | —（该构建已被 269627 替代，未收录） |
| 269602 | 4.1.13 App Store 版，arm64 | ✓（`silent` 与 `keeptip` 均有原始字节校验；2.3.1 起重签时去掉 App Store 版特有的受限权限 `com.apple.developer.team-identifier`，否则系统拒绝启动（#4）；App Store 原版副本已实测打补丁后能启动；真实收撤回仍待实测） | 不适用：App Store 版没有微信内置更新器，由 App Store 负责更新，`patch` 自动跳过这一步；想保住补丁请在 App Store 设置里关闭自动更新。另支持 `multiInstance`（同 bundle-id 副本并行启动验证） |
| 269579 | 4.1.13 | ✓ | ✓ |
| 269136 | 4.1.11 | ✓（本机实测） | ✓ |
| 268575 ~ 269624 另 25 个构建号 | 4.1.10 ~ 4.1.13 | ✓（`tools/sync_ref.py` 自 fzlzjerry/wechat-antirecall 同步，打补丁时仍过 `expected` 字节门） | ✓（同上同步） |
| 268880 | 4.1.10 | ✓ | —（打补丁时 CLI 会现场按方法名定位，找不到才报错） |
| 34371 / 32288 / 32281 / 31960 / 31927 | 3.8.x | ✓ | ✓（上游原有） |

先跑 `wechattweak versions` 看你的构建号在不在表里。不在 → 见下方[新增版本](#新增一个版本)。

## 安装 & 使用

### 微信 4.x —— Homebrew（最省事）

```bash
brew install zengtianli/tap/wechattweak
sudo wechattweak patch      # 防撤回 + 顺手挡住微信自动更新
wechattweak doctor          # 体检
sudo wechattweak restore    # 想还原
```

装的是预编译的 universal 二进制，不需要 Xcode。已经装过别家同名包要先卸
（二进制名一样会冲突）：

```bash
brew uninstall sunnyyoung/tap/wechattweak || brew uninstall wechattweak
```

补丁库（`config.json`）在运行时从本仓 `master` 拉，所以微信出新版本被收录后，
**不用升级这个 formula**。

### 微信 4.x（从源码构建）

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
#    防撤回与阻止更新各自独立：一项做不了（如 App Store 版没有内置更新器）不影响另一项，
#    结尾 Summary 逐项写明结果与原因；只要有一项打上，退出码就是 0，两项都打不上才报错
.build/release/wechattweak patch                    # 默认 = 静默变体（留消息、无提示）
# 或：留消息 + 仍显示撤回提示
.build/release/wechattweak patch --variant keeptip

# 6. 重新打开微信；再跑一次 doctor 应看到 ✅

# 想还原：把每个补丁点写回原始字节并重签名（微信恢复原样，自动更新也一并恢复）
.build/release/wechattweak restore

# 给脚本/GUI 用：同一趟检查的机器可读版本，overall 字段就是最终判决
.build/release/wechattweak doctor --json
```

> **`restore` 的安全边界**：反演规则是「写回 `expected[0]`」，同时接受「已打补丁」和「已是原始」
> 两种入口，所以连跑两次是幂等的；遇到既不是原始也不是本工具写的字节（别的工具改过）会报
> `expectedMismatch` 拒写。**五个远古 3.8.x 构建号的 config 条目没有 `expected` 字段**，
> 没有原始值可写回 —— 这种情况在**动手之前**整体拒绝，不会写一半（重装微信即可）。

> **`doctor --json` 是 GUI 契约**：`overall` 取值 `protected` / `partial` / `unprotected` /
> `unsupportedBuild` / `brokenBundle` / `mixed`，判决只在这里算一次。
> 消费方（如 [Unrevoke](https://github.com/zengtianli/WeChatUnrevoke)）**只解码不重新推导** ——
> 两边各推一遍，改这个文件那天就会给出不同答案。
> 同一份 JSON 还给出 `full_version`（微信「关于」里的四段版本号，如 `4.1.15.54`）、`short_version`、
> `install_channel`（`appStore` / `direct`）、`host_arch`、`arch_supported` 和 `write_blockers`。

> **按处理器架构判断，不按「认不认识这个构建号」**：`wechat.dylib` 是通用二进制，一台 Mac 只运行其中一个
> 切片。补丁库里某个构建只有 arm64 补丁点时，Intel Mac 上 `doctor` 报 `unsupportedBuild`
> （`arch_supported: false`），`patch` 不写任何字节并说明原因 —— 改 arm64 切片对 Intel 上运行的微信没有任何作用，
> 此前的版本会照写并报成功。用 Rosetta 运行微信的 Apple Silicon 用户可设 `WECHATTWEAK_HOST_ARCH=x86_64`。
>
> **Intel（x86_64）覆盖哪些构建见上面的版本表。更早的构建只有 `keeptip`（留提示）和阻止自动更新；`silent`（静默）从 270692 起有。**
> 补丁点来自对官方安装包 x86_64 切片的静态分析：更新器 8 个方法按 ObjC 方法表按名取入口；防撤回点是解析撤回 XML 的函数里
> 产生 `newmsgid` 的那次调用（改成返回 0，随后写入字段的就是 0，与 arm64 的 `str xzr` 等价），其前后的查表、判空、转换、
> 写字段与 arm64 逐条对应，字段偏移相同。写入、体检、严格签名校验、还原已在原包副本上以 `WECHATTWEAK_HOST_ARCH=x86_64` 跑通，
> 两个切片的字节都核对过。**没有在 Intel Mac 上运行过，也没有收过真实撤回消息**——Intel 用户打完请自己实测，
> 不对就 `wechattweak restore` 还原并反馈。`doctor --json` 的 `available_variants` 列出本机可用的方式。

> **「没有权限」有五种原因，办法各不相同**：写入被拒时 `patch` / `restore` 会多打一行 `Write blocked: <原因>` 和对应办法 ——
> `needsAdmin`（文件属于 root，用 sudo）、`immutable`（文件被锁定，`chflags -R nouchg`，管理员密码绕不过）、
> `aclDeny`（访问控制规则拒绝写入）、`readOnlyVolume`（微信还在磁盘映像里）、`appManagement`（前几项都正常而系统仍拒绝，
> 多半是「系统设置 → 隐私与安全性 → App 管理」没有授权给启动本工具的 App）。前四种 `doctor` 就能只读看出来
> （`write_blockers`）；最后一种只有真的写过才知道，`doctor` 不做试写。

> **SIP 开着和关着，操作命令一样，差别在「怎么判断打好了」**（`doctor` 会按 `csrutil status` 分别给结论）：
> - **SIP 开启**（绝大多数 Mac）：系统强制校验 entitlements。包一旦被抹掉 entitlements（2026-09-02 前的本工具会这样），微信启动即被杀。`doctor` 的 `Entitlements` 行必须是 `app-sandbox ✓, application-identifier ✓`；显示 `NONE` 就只能重装微信再打。打补丁必须用本工具默认的保留-entitlements 重签名，别手动 `codesign --remove-sign` / 裸 `--deep --sign -`。
> - **SIP 关闭**：坏包也照样能开，所以「微信打得开」不构成任何证据，同样只看 `Entitlements` 行；给别人（SIP 开的机器）出主意前先在原厂 dmg 副本上验。

> **两个变体二选一，互斥**：`--variant silent`（默认）留消息不弹提示；`--variant keeptip` 留消息且保留「对方撤回了一条消息」提示。想在两者间切换，直接用另一个 `--variant` 重打即可（补丁带原始字节校验 + 幂等，重复打安全）。`keeptip` 需要一个 `revoke-keeptip` 补丁点。已收录：269136（实机实测）、269579/269626（4.1.13，keeptip 点由同代签名 `+0x7a0` 定位）、269110/269111（由几何关系 `+0x794` 推导，**未经实机验证**）。**没收录的 4.x 构建号不用等我加**，两条路二选一：

```bash
# 路 1：让工具自己扫签名算出补丁点（不改 config.json）
.build/release/wechattweak patch --variant keeptip --auto-locate

# 路 2：先把补丁点固化进 config.json，再正常打
python3 tools/locate_revoke.py --append && swift build -c release
```

两条路都过写入前的原始字节校验：地址不对直接报 `expectedMismatch` 拒写，不会弄坏微信。

打补丁会自动重签名：先单独签被改的 `wechat.dylib`，再 `--deep` 签整个 App，并**逐组件保留原厂 entitlements**（微信是 App Sandbox + Hardened Runtime，沙盒/相机/麦克风/app-group 一项都不能丢）+ 注入两个 `com.apple.security.cs.*` 键让 ad-hoc 身份跑得起来；签完逐项比对，丢一项就报错。细节见 `Sources/WeChatTweak/Resigner.swift` 文件头。

**签名身份（2026-11 起）**：重签默认用**本机专属签名身份**（首次打补丁时自动生成一个只存在这台 Mac 上的自签证书，放在 `~/Library/Application Support/WeChatTweak/signing/`，不进钥匙串列表），不再用 ad-hoc。原因：macOS 的录屏、麦克风、摄像头授权绑定在 App 的签名身份上，ad-hoc 身份随文件内容变化（切换 silent/keeptip、微信升级后重打都会变），系统设置里开关看着还开着，实际已失效，微信就会提示「录屏权限未开启」（WeChatUnrevoke #13）。改用本机身份后，以后重打补丁身份不变，授权一直有效。签完会让系统以挂起方式预检一次能否启动，不通过就自动退回 ad-hoc。身份变化的那一次，工具会清掉微信旧的失效授权，微信下次截屏/录屏/通话时系统会重新询问，允许一次即可。想沿用旧行为：`--signing adhoc`。

### 微信 3.8.x（上游 Homebrew，只覆盖 3.8.x）

```bash
brew install sunnyyoung/tap/wechattweak
wechattweak patch
```

> ⚠️ **安装后请实测**：找个人给你发条消息再撤回，确认消息还在。防撤回是否真正生效，只有实际收撤回才能验证。
>
> **想还原**：从 [官网](https://mac.weixin.qq.com/) 重新下载安装微信覆盖即可。

## 原理

撤回不是本地行为——对方点撤回后，服务器给你的客户端推一条 `revokemsg` 指令，客户端的 `parseRevokeXML`（在 `wechat.dylib` 里）解析它，然后执行「删掉本地这条消息 + 插入撤回提示」。**消息本来已经在你本地了**，撤回是事后叫客户端去删它。

补丁改的是这个函数入口处的一条分支指令：

```
488319c: bl   0x4431b58      ; 判断这是不是要执行的撤回，结果放 w0
48831a0: cbz  w0, 0x488339c   ; w0==0 才跳过删除；正常 w0≠0 → 往下执行删消息
```

把 `cbz w0, X`（`E00F0034`，条件跳转）改成 `b X`（`7F000014`，无条件跳转），跳转目标不变，于是**无论如何都跳过删除逻辑**。撤回指令照收照解析，但真正删消息的代码永远走不到——消息就跟没被撤过一样。

`cbz` 和 `b` 都是 4 字节定长指令、目标偏移相同，所以这是一次**原地等长替换**，只翻 4 个字节，不改动二进制布局。因为没有新增「显示提示」的代码、只是删掉了删除动作，所以是**静默**防撤回：消息留下、且什么提示都不弹。

补丁点通过 `parseRevokeXML` 的几何特征在整个 arm64 切片里唯一定位（入口 `stp` 序言 + `entry+0x270` 的 `cbz w0` + 固定距离外的 `str x0,[x19,#newmsgid]`；具体编码分「代」，见[新增一个版本](#新增一个版本)），并经反汇编与原始字节逐一核对。逆向方法参考了 [fzlzjerry/wechat-antirecall](https://github.com/fzlzjerry/wechat-antirecall)。

## 为什么当前发布版是「静默」的

`0x48a03b0` 的 `cbz` 守着撤回消息的 **XML 解析分支**——经逆向确认，补丁点所在函数是 `MessageSystemExtInfo::TryParseMessageXML`，`cbz` 处判断「这条 msgType 是不是 `revokemsg`」。当前补丁把 `cbz` 改成 `b`，等于让解析器**直接跳过整个 revokemsg 分支**：撤回 XML 里的 `newmsgid`（要删哪条本地消息）、`replacemsg`（撤回提示文本）根本没被解析出来。

下游真正「按 `newmsgid` 删本地消息」和「用 `replacemsg` 插撤回提示」的代码因此都拿不到输入，两件事一起不发生。所以消息留下、且不弹提示，**是跳过解析的连带结果**：提示不是被单独「关掉」，而是它的输入在最上游就被截断了。

换句话说，静默只是**当前这个补丁点**的取舍，不是机制上限——保留解析、只在下游掐掉删除动作，就能留消息又保提示（见下节）。

## 「留提示」变体（`--variant keeptip`）

用 `.build/release/wechattweak patch --variant keeptip` 打这个变体：**消息保留、且仍显示「对方撤回了一条消息」提示**。

思路与静默补丁相反——不拦解析，而是**让 newmsgid 失效**。撤回 XML 里的 `newmsgid` 决定「删本地哪条消息」，`replacemsg` 是提示文本。解析器 `TryParseMessageXML`（入口 `0x48a0140`）在 `0x48a0b44` 处把解析出的 `newmsgid` 存进结构体：

```
0x48a0b44: str  x0,  [x19, #0x168]   ; 60B600F9  把 newmsgid 存进结构体（要删的目标）
```

留提示变体对 269136 做两处等长字节改动：

| 补丁点 | 原字节 → 新字节 | 效果 |
|---|---|---|
| `0x48a03b0`（`cbz w0`） | `E00F0034` → `E00F0034`（恢复，兼容已打静默补丁的机器 `7F000014`） | 解析照跑，提示得以渲染 |
| `0x48a0b44`（`str x0,[x19,#0x168]`） | `60B600F9` → `7FB600F9`（`str xzr`） | 存进的 `newmsgid` = **0**，下游按 id=0 删本地消息时找不到目标 → 删不掉，消息保留 |

于是解析产生的撤回提示照常插入，而删除动作因为 `newmsgid` 被清零而落空。这条 `str x0`→`str xzr` 的做法来自参考实现 [fzlzjerry/wechat-antirecall](https://github.com/fzlzjerry/wechat-antirecall) 的 `revoke-tip` 模式（该项目另有 `--runtime-tip` 用运行时注入自定义提示文案，本 fork 未纳入，只做纯字节补丁的默认提示）。

> **修正早前判断**：更早的逆向记录一度以为「留提示 = 定位并 NOP 掉下游那条删本地消息的调用」，并因该调用位于虚派发/chained-fixup 之外的接收侧、静态难以定位而搁置。这是**方向错了**——正确做法不需要找到那条删除调用，只要在 `newmsgid` 存入结构体的源头把它清零，删除自然落空。参考 fzlzjerry 的 `revoke-tip` 才对上。
>
> **状态**：字节补丁已实现，build 269136（4.1.11）实机实测——**私聊**消息保留且有提示；**群聊**消息保留但无提示（同静默）。（静态复核：打补丁后 `0x48a03b0` = `cbz w0`、`0x48a0b44` = `str xzr`，与 fzlzjerry `revoke-tip` 对 269110 的补丁逐字节同构。）
>
> **群聊为什么没提示**：整个 revoke 模块（`0x48a0140..0x48ad700`）里写 newmsgid 字段 `[x19,#0x168]` 的只有 `0x48a0b44` 一处，私聊群聊共用它。私聊的提示插入不依赖 newmsgid、照出；群聊的提示渲染依赖 newmsgid（决定挂在哪条下面），被我们清零后连带失效 → 群聊静默。这个下游消费者经虚派发/chained-fixup 分发，纯字节补丁静态定位不到独立的「群聊提示」点。
>
> **针对 build 269136：运行时注入（fzlzjerry `--runtime-tip`）也解决不了群聊。** 读其 `Runtime.mm` 源码确认：它的 hook 只在解析后**改写 replaceMsg 提示文本**、仍把 newmsgid 清零，靠微信**原生**代码插入提示——全程无任何独立插入调用（零 objc_msgSend/selector）。它落在和本字节补丁相同的 newmsgid=0 状态，群聊原生插入同样不触发。对该构建，**真正的解法**是保留真 newmsgid（让原生提示对群/私都插入并锚定），转而在下游 NOP 掉那次删除调用；该删除调用经虚派发分发、静态定位不到，需 lldb 动态定位（触发一次真群聊撤回、断在 WCDB 删除原语看 backtrace）。此结论不适用于 270416；270416 的群聊行为和条件补丁见上文。

## 新增一个版本

微信一更新，构建号变、地址全变。但补丁点的几何特征跨版本不变，所以**不用再人肉逆向**——跑自动定位器即可：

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

**阻止自动更新的补丁点不靠字节签名**：微信 4.x 的更新器是 Objective-C 类 `XAppUpdateManager`，定位器解析 `__objc_classlist → class_ro_t → 方法表`，按方法名取 IMP——`startUpdater` / `checkForUpdates:` / `startBackgroundUpdatesCheck:` / `enableAutoUpdate:` 入口写 `ret`，`automaticallyDownloadsUpdates` / `canCheckForUpdate` 的 getter 改 `mov w0,#0; ret`、setter 改 `ret`（fzlzjerry/wechat-antirecall MAINTAINING.md 的方案）。按名找到后还要过入口指令形态校验（函数序言 / `ldrb w0,[x0,#f]; ret` / `strb w2,[x0,#f]`），名字对代码不对就拒绝生成。类名/方法名在 `signatures.json` 的 `update` 段（SSOT），CLI 内建同一份（`UpdateLocator.swift`）：config 缺 `update` 的 4.x 构建，`patch` 会现场定位，定位不到报错而非静默放行。

定位器扫的是这组签名并要求**全片唯一命中**：`parseRevokeXML` 入口 `E` 满足 `E+0x270` 是 `cbz w0`、`E+0x270+delta` 是 `str <Xt>,[x19,#newmsgid]`（原始 `str x0`；已装 keeptip 变体则为 `str xzr`，两者都认）。

微信每隔几个版本会重编译这个函数，`cbz` 跳转距离、`newmsgid` 字段偏移、两点距离 `delta` 会一起变——每变一次算一「代」。**已知三代**（由 fzlzjerry/wechat-antirecall 全量 `patches.json` 归纳，定位器两份实现都内置这张表；**新构建先跑定位器，三代都不中才需要人工**）：

| 代 | 微信构建 | `cbz` 原字节 → 静默写入 | newmsgid 字段 | keeptip 点 = 静默点 + | `str x0` → `str xzr` |
|---|---|---|---|---|---|
| 三 | 269574 ~ 269626（4.1.13） | `40100034` → `82000014` | `[x19,#0x1c8]` | `0x7a0` | `60E600F9` → `7FE600F9` |
| 二 | 269332 ~ 269341（4.1.12） | `40100034` → `82000014` | `[x19,#0x198]` | `0x7a0` | `60CE00F9` → `7FCE00F9` |
| 一 | ≤ 269136（4.1.10 / 4.1.11） | `E00F0034` → `7F000014` | `[x19,#0x168]` | `0x794` | `60B600F9` → `7FB600F9` |

签名的**两个锚点正好就是两个变体的补丁点**，所以定位器一次输出 `revoke` 和 `revoke-keeptip` 两个 target（以第一代为例）：

| 变体 | 补丁点 VA | `expected` | `asm` |
|---|---|---|---|
| `revoke`（静默） | `E+0x270` | `E00F0034` | `7F000014` |
| `revoke-keeptip` | `E+0x270`（还原 cbz） | `E00F0034` 或 `7F000014` | `E00F0034` |
| `revoke-keeptip` | `E+0xA04` | `60B600F9` | `7FB600F9` |

即 keeptip 点 = 静默点 `+ delta`，同一代内跨构建号恒定。这条推导也内建进了 CLI：`patch --variant keeptip --auto-locate` 在 config 缺 `revoke-keeptip` 时直接扫同一组签名算出补丁点（Swift 实现见 `Sources/WeChatTweak/RevokeLocator.swift`），所以**「这个构建号没收录 keeptip」不再是个需要等人补数据的死路**。

两个定位器（Python 的和 CLI 内建的）在第一个锚点上**同时接受原始 `cbz` 和已打静默补丁的 `b`**（每代各自的编码）——否则跑过 `--variant silent` 的机器（想换 keeptip 的正是这批人）会扫不到签名。

拿到条目后：`swift build -c release` → `wechattweak versions` 确认 → 打补丁后实测撤回。`versions`/`patch` **默认就读本仓库的本地 `config.json`**（先 cwd 再从可执行文件向上找），所以 `--append` 加进去的版本直接生效，不用再 `-c`；本地找不到才回退远程。

> 若定位器报「命中 0 处」或「命中多处」，说明该构建把 `parseRevokeXML` 重编译成了新的一代，需人工用 `lipo -thin arm64` 抽切片后复核几何特征，把新一代的五个参数加进 `tools/locate_revoke.py` 的 `GENERATIONS` 和 `RevokeLocator.swift` 的 `signatures`（两处必须同步）。最省力的线索是 fzlzjerry/wechat-antirecall 的 `patches.json`：它若已收录相邻构建号，新一代的编码可直接从那一条读出（2026-08-28 的 269579 就是这么定的）。手工兜底：补丁点 = 入口 `E + 0x270`，把那条 `cbz w0` 等长改成同目标的 `b`。

## 常见问题

- **打完补丁微信闪退 / 打不开（269579 起多人报告，#1038）**：2026-09-02 之前的版本重签名时把整个包的 entitlements 全抹掉了（沙盒、相机、麦克风、app-group、Team ID 全没），SIP 开启的 Mac 上 AMFI 直接把微信杀掉；维护者机器 SIP 关闭所以没发现。**已修**：现在逐组件保留原厂 entitlements 并注入 `cs.disable-library-validation` / `cs.allow-unsigned-executable-memory` 两个键（与 fzlzjerry/wechat-antirecall 同方案），重签名后逐项比对，丢一项就报错拒绝宣称成功。**已被老版本打坏的包救不回来**（entitlements 已从文件里删掉）：去 <https://mac.weixin.qq.com> 重装微信，拉最新代码 `swift build -c release`，再打一次。
- **`WeChat is still running`**：⌘Q 后微信要几秒才真正退出，且 helper 进程比主进程晚几秒；`pgrep -fl WeChat.app/Contents/MacOS` 没输出了再打。
- **防撤回用着用着又没了**：几乎一定是微信自动更新把整个 App 换了（`wechattweak versions` 看构建号是否变了）。2026-09-03 前的版本没有阻止更新，`defaults write com.tencent.xinWeChat SUEnableAutomaticChecks -bool NO` 也没用（微信每次启动把它改回来）。现在 `patch` 默认把更新入口钉死；重新打一次即可。之后想升级微信：去 <https://mac.weixin.qq.com> 下 dmg 覆盖安装，再打一次补丁。
- **SIP 开着 / 关着分别怎么办**：先 `wechattweak doctor`。命令一样，判据不同——见上方[安装 & 使用](#安装--使用)里的说明；SIP 开的机器 `Entitlements` 行是 `NONE` 就必须重装微信。

- **`Unsupported version`**：你的构建号不在 `config.json`。先 `python3 tools/sync_ref.py`（参考实现多半已收录），没有再 `python3 tools/locate_revoke.py --append`，然后 `swift build`。若加了本地条目仍报错，确认用的是本仓库编译出的二进制（默认已本地优先读 config，不必 `-c`）。
- **`config.json has no revoke-keeptip patch point for WeChat build XXXXXX yet`**：**不是你的版本做不了**，是这个构建号的 keeptip 补丁点还没被收录（早期条目从 issue 评论手工收录，只带了静默那一个点）。keeptip 点 = 静默点 `+ delta`（按代 `0x794` / `0x7a0`），可自动算出：加 `--auto-locate` 让工具当场扫，或先 `python3 tools/locate_revoke.py --append && swift build -c release` 固化进 config。
- **`sudo` 都报 `You don't have permission to save "wechat.dylib"`**：macOS 14+ 的 **App Management** 保护在拦（不认 `sudo`）。系统设置 → 隐私与安全性 → **App 管理**，打开你所用终端（Terminal/iTerm/VS Code）的开关，退出重开终端再打补丁。详见 [`docs/user-blockers.md`](docs/user-blockers.md)。

## 参考

- [微信 macOS 客户端拦截撤回功能实践](https://blog.sunnyyoung.net/wei-xin-macos-ke-hu-duan-lan-jie-che-hui-gong-neng-shi-jian/)（上游作者）
- [fzlzjerry/wechat-antirecall](https://github.com/fzlzjerry/wechat-antirecall)（微信 4.x 防撤回逆向方法参考）
- 上游项目：[sunnyyoung/WeChatTweak](https://github.com/sunnyyoung/WeChatTweak)

## License

[AGPL-3.0](LICENSE)（沿用上游）。
