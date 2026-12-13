---
name: huanxian
description: 查询和控制本机「换线」App（小火箭、mihomo、极连云）。用命令行查状态、测速、切换、看日志、开关自动换线、读取分析、查看订阅是否已保存、触发更新订阅或重新登录。不要读取订阅和密码，不要调用 vpn_ctl.sh switch。
---

# 换线

用户要看当前 VPN 线路、测延迟、换线、查看切换记录，或让你根据延迟做选择时使用。

查状态、线路、订阅是否保存、日志、检测，外部控制关掉也能在本机只读，不会切换。`switch`、`pin`、`auto`、`refresh-sub`、`relogin` 需要换线已经打开，并且主窗口里的「外部控制」是开的。安装 App 不会自动安装这份技能。

## 命令

可执行文件：

```bash
~/Applications/换线.app/Contents/MacOS/huanxian
```

输出是 JSON。

```bash
~/Applications/换线.app/Contents/MacOS/huanxian status
~/Applications/换线.app/Contents/MacOS/huanxian speedtest
~/Applications/换线.app/Contents/MacOS/huanxian analyze
~/Applications/换线.app/Contents/MacOS/huanxian metrics
~/Applications/换线.app/Contents/MacOS/huanxian logs
~/Applications/换线.app/Contents/MacOS/huanxian auto on
~/Applications/换线.app/Contents/MacOS/huanxian auto off
~/Applications/换线.app/Contents/MacOS/huanxian check
~/Applications/换线.app/Contents/MacOS/huanxian pin clash
~/Applications/换线.app/Contents/MacOS/huanxian pin off
~/Applications/换线.app/Contents/MacOS/huanxian secrets
~/Applications/换线.app/Contents/MacOS/huanxian refresh-sub
~/Applications/换线.app/Contents/MacOS/huanxian relogin jilianyun
~/Applications/换线.app/Contents/MacOS/huanxian switch clash
```

`switch <id>` 会让换线按这条线路的模式切换。默认是原生模式，由换线自己改系统代理，不再调用 `vpn_ctl.sh`。id 必须已经在换线的线路列表里。不要自己执行 `vpn_ctl.sh switch`、`networksetup` 或适配脚本的 `activate`。连续失败 3 次的线路会暂停，自动换线不会再选它。

只读探测一条线路：

```bash
~/Applications/换线.app/Contents/MacOS/huanxian detect clash
```

`detect` 不带参数会汇总全部已启用线路，仍然只读。

## 规则

- 先 `status` 或 `speedtest`，再决定要不要 `switch`。
- 外部切换和自动换线共用冷却，默认 90 秒。返回 `error` 为 `cooldown` 时看 `retryAfterSeconds`，到时间再试一次。
- `target_down` 表示这条线刚刚测速失败，换一条测通的。
- `speedtest` 和 `metrics` 不会改系统代理。
- 不要执行 `vpn_ctl.sh switch`，不要读订阅 URL、`vpn.env` 或节点密码。`secrets` 只告诉你有没有保存，不能用来取出内容。
- 订阅过期或要重新登录时，用 `refresh-sub` 或 `relogin`，不要自己打开钥匙串。通用订阅的全文不在接口里，导入要在换线窗口里确认。
- 令牌在 `~/Library/Application Support/换线/token`。命令行会自己读。不要把令牌写进技能、仓库或日志。
- 要自己判断时用 `metrics`。要本机规则的结论时用 `analyze`。

## 放进 Hermes

把本目录复制为 `~/.hermes/skills/huanxian/`。不要期待 `make install` 会做这件事。
