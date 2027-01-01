# WeChatTweak for WeChat 4.x: anti-recall on macOS, from the command line

**English** · [中文说明](../README.md) · [Full documentation](../README_EN.md)

Keep recalled messages in WeChat 4.x on your Mac. This is a fork of [sunnyyoung/WeChatTweak](https://github.com/sunnyyoung/WeChatTweak), which covers WeChat 3.8.x; the fork adds the 4.x builds.

Mac 微信 4.x 防撤回命令行工具，派生自上游 WeChatTweak。支持的版本、安装和用法看[中文说明](../README.md)；不想用终端，就用图形界面 [WeChatUnrevoke](https://github.com/zengtianli/WeChatUnrevoke)。

## Install

```bash
brew install zengtianli/tap/wechattweak
wechattweak doctor     # read only: is this WeChat build supported?
wechattweak patch      # quit WeChat first; add sudo if it says permission denied
wechattweak restore    # undo
```

Prefer a window? [WeChatUnrevoke](https://github.com/zengtianli/WeChatUnrevoke) is the same engine with one button:

<p align="center"><a href="https://github.com/zengtianli/WeChatUnrevoke"><img src="https://raw.githubusercontent.com/zengtianli/WeChatUnrevoke/main/docs/media/demo-en.gif" width="800" alt="WeChatUnrevoke, the graphical app for this engine: check the WeChat build, enable anti-recall, protection active"></a></p>

## What it does

- `--variant silent`, the default, keeps the message and shows no notice. `--variant keeptip` keeps the recall notice too.
- Checks the original bytes before writing. On a build it does not know, it stops with an error and changes nothing.
- Signs WeChat again with its entitlements kept, so it still opens with SIP on.
- Blocks WeChat’s own updater, because an update removes the patch. Use `--no-block-update` to leave it alone.
- `wechattweak clone` makes a second WeChat with its own login.

Support goes by build number, not version name. See the [list of builds](../README_EN.md#supported-versions).

This is an unofficial tool with no connection to Tencent. It modifies WeChat on your Mac, so weigh the risk yourself.

## Credits and license

The original WeChatTweak is by [Sunny Young](https://github.com/sunnyyoung) and [contributors](https://github.com/sunnyyoung/WeChatTweak/graphs/contributors). The 4.x keep notice approach references [fzlzjerry/wechat-antirecall](https://github.com/fzlzjerry/wechat-antirecall). Licensed under [AGPL-3.0](../LICENSE), same as upstream.
