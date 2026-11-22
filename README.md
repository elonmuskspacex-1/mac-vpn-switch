# 换线

Mac 菜单栏 App。在小火箭、mihomo、极连云之间查看状态、测速、手动切换，也可以打开自动换线。

仓库名：`mac-vpn-switch`  
显示名：换线  
包名：`local.huanxian.mac-vpn-switch`

默认用原生模式：换线自己读系统代理、本机监听端口、进程和 TUN，再用 `networksetup` 把系统代理指到这条线路的端口。不再调用 `vpn_ctl.sh`。旧配置里脚本路径以 `vpn_ctl.sh` 结尾的条目，下次打开会改成原生并清空脚本路径；你自己写的适配脚本会留着。订阅和账号密码可以保存，但只放在 macOS 钥匙串里，服务名是 `com.huanxian.app`。仓库、日志、配置文件和本机接口都不存放、也不返回这些明文。

| 界面名 | id | 本机代理端口 | 原生模式怎么判断、怎么切 |
| --- | --- | --- | --- |
| 小火箭 | `shadowrocket` | 1082（socks） | 系统 SOCKS 是 `127.0.0.1:1082`，或网络扩展 `MacPacketTunnel` 把默认路由指到 `utun` 的 `198.18.0.1/24`（系统代理可以是关的）。1082 由 `MacPacketTunnel` 监听不算被别人占用。切的时候打开 App，再把 SOCKS 指到 1082 |
| mihomo | `clash` | 7890（http），控制器 9090 | 系统 HTTP/HTTPS 是 `127.0.0.1:7890`。9090 用来看节点和刷新订阅。密钥按环境变量、钥匙串 `clash.apiSecret`、`clash.secret`、再从 mihomo 配置的 `secret:` 读取，只放在内存里，不写日志。401 显示「9090 需要密钥」，连不上才显示没有响应 |
| 极连云 | `jilianyun` | 运行时发现 | 找 `jilianyunCore` 的启动参数和它监听的端口。配置文件是加密的，不解密。读到控制器就列节点，读不到就按整个客户端。进程在但没监听，显示「客户端未连接」 |
| SwiftGate | `swiftgate` | 运行时发现，实测主端口 7898 | `core` 用 `-f -` 从标准输入读配置，磁盘上没有 config.yaml。`/version` 返回 Unauthorized 的端口是控制器，密钥不公开，也不去读 secure-storage。其余一排端口是每个节点一个监听，选择线路里显示成「节点 端口号」，点一下把系统代理指到那个端口；端口没了就回到 7898。 |

权限：改当前登录用户的系统代理通常不用管理员；如果 `networksetup` 报权限不足，界面会说明。小火箭的网络扩展只能你自己在系统设置里允许。`lsof` 看谁占着端口、访问本机 9090，都不用管理员。辅助功能是另一项授权，只在填写登录框时才会要。

线路列表在 `~/Library/Application Support/换线/clients.json`。不认识的 `mode` 字符串会原样保留，不会让整份列表读失败；运行时按原生处理。App 打开时如果还是旧的 `vpn_ctl.sh` 条目，会先把原文件备份成 `clients.json.huanxian-backup` 再改成原生。`huanxian detect` 和其他只读命令只在内存里看这份列表，不改磁盘。

## 安装

在 Mac 上：

```bash
cd ~/mac-vpn-switch
make install
open ~/Applications/换线.app
```

`make install` 只把 App 装到 `~/Applications/换线.app`。它不写 `~/.hermes`，不覆盖 `~/Library/Application Support/换线/` 里已有的 `clients.json` 和适配脚本，也不执行 `switch` 或 `activate`。

菜单栏没有 Dock 图标（`LSUIElement`）。图标文案是「换线·通」或「换线·断」，切换过程中是「换线·切」。

## 主窗口

点菜单里的「打开主窗口」。窗口里能看到：

- 当前在用哪一条（由各脚本的 detect 汇总；有冲突会写出来），以及通或断
- 每条线路的本机端口、协议、最近一次延迟、脚本是否失败
- 测速、刷新、切换按钮
- 自动换线、开机自启、全局快捷键、外部控制、外部分析的开关
- 本机规则分析
- 切换记录，可以选中复制，也可以按按钮复制

菜单里可以切换已启用的线路、测速、刷新、开关自动换线、复制上次脚本输出和切换记录。

主窗口可以增删改线路并保存：id、显示名、本机端口、协议（http 或 socks）、可选 API 端口、是否启用、脚本路径、模式（原生、适配脚本或 vpn_ctl 兼容）。原生模式不需要脚本。取消勾选「启用」就不再检测、也不再自动选择这条线路。暂停的线路会显示「已暂停（3 次失败）」，可以按「取消暂停」，也可以直接按「切换」。

## 加一个新客户端

1. 复制仓库里的 `adapters/template.sh` 到 `~/Library/Application Support/换线/adapters/`，按注释实现 `detect` 和 `activate`，然后 `chmod +x`。不要把订阅、密钥、节点写进去。
2. 在换线主窗口里添加一条线路，模式选「适配脚本」，填上这个脚本的路径和 id，保存。

脚本约定：

- `脚本 detect` 只读，打印 `KEY=VALUE`。至少要有 `RUNNING=1|0`（进程是否在）和 `ACTIVE=1|0`（是否正是当前系统代理）。可选 `HEALTHY`、`PROXY`、`DETAIL`。
- `脚本 activate` 把系统代理切到这个客户端。换线切换时只调用目标线路的 activate，不自己实现切换。
- `脚本 deactivate` 可选。换线轮换时不调用它。
- 退出码 0 是成功。其它退出码、脚本不存在、不可执行或超时，都只记在这一条上，界面和切换记录里能看到脚本输出。

vpn_ctl 兼容模式没有单独的 activate：换线把 activate 映射成原来的 `vpn_ctl.sh switch <id>`。新安装和从 `vpn_ctl.sh` 迁过来的三条线路用原生模式，不走这个脚本。

## 测速

「测速」对已启用线路各自的 `127.0.0.1` 端口做探测，协议用线路里写的 http 或 socks。默认目标是 `www.gstatic.com:80/generate_204`，只用来测延迟，可以在配置文件里改 `probeTargetHost`、`probeTargetPort`、`probePath`。

测速不会调用 `vpn_ctl.sh switch`，也不会改系统代理。端口不是 `127.0.0.1` 时直接拒绝。

## 断线提醒

检测从「通」变成「断」时发一条 macOS 通知。打开 App 时如果本来就是断的，不会补发。第一次需要允许通知。

分析里出现抖动、延迟尖峰、可用率下降时也会通知。同一条异常一小时内只提醒一次。

## 连通检测和自动换线

自动换线默认开启。每条已启用线路通过自己的本机代理端口检测这些地址，单次超时 5 秒。200、204 和 3xx 算通：

- Google `https://www.google.com/generate_204`、YouTube `https://www.youtube.com/generate_204`、GitHub `https://github.com` 与 `https://api.github.com`，各 25 分。GitHub 两个地址按通过比例计分。
- AI 组 25 分，按通过比例：ChatGPT、Claude、Grok、Gemini、Cursor 官网和 `https://api2.cursor.sh`。
- 另外直连 `https://www.baidu.com`，不走代理，用来判断本地网络。本地网络断时只提示，不切换。

100 分是通，60 到 99 分是部分通，低于 60 分是断。同分先看平均延迟，再按 mihomo、小火箭、极连云。

当前线路大约每 30 秒测一次，备用线路每 5 分钟。切换之后、睡眠唤醒和网络变化会马上补测。评分和站点结果留在主窗口；把鼠标停在选择线路的一行上也能看到。选择线路按客户端分组，一行一个节点，右边是延迟，点一下就切。顶部只有「测速」。未连接、不在任何组、信息节点会灰掉。

TUN 默认手动。每条线路有开、关两个按钮，选择线路的分组标题上也有。全局「自动 TUN」默认关闭。勾上之后，才在当前线路的系统代理不通、但本机端口还在时打开这一条的 TUN，切走时关掉。同一时间只留一个换线能控制的 TUN。小火箭和没有密钥的极连云只能看状态，开的时候会提示去客户端里手动关。SwiftGate 用辅助功能点「TUN 模式」，系统弹出授权时要点同意。`huanxian tun on|off` 和 `tun auto` 要先打开外部控制。

每条线路可以手动「启动 / 退出 / 重启」。全局「自动管理客户端」默认关闭，和自动 TUN 互不影响。关闭时，切换还是原来的样子，不会去退出任何客户端。打开之后，手动选线和自动换线走同一次切换：先确认没有放不掉的旧隧道，再启动还没起来的目标，代理读回正确之后才优雅退出其它已配置、并且身份明确的客户端。超时不强杀。隧道还在就停下来并写明，不报独占成功。独立 mihomo 没有启动入口，也不会按进程名去结束别的 mihomo。菜单上的当前线路按系统代理的实际端口显示；对不上记录时写「不一致」或「未知」。

会自动切走，而不是只发通知。通知只说明结果。触发条件：

1. 当前线路连续 3 次低于 60 分。
2. Google 或 YouTube 连续 3 次不通。
3. AI 组连续 3 次全不通。
4. 比最好的备用低 30 分以上，并持续 2 分钟。

两次自动切换至少间隔 3 分钟。10 分钟内切满 3 次后不会关掉自动模式，而是全量重测并选最高分，检测间隔放慢到 2 分钟。全部线路都不通、但本地网络正常时，每 1 分钟重测，谁先恢复就切过去。切完如果复查没有变好，会退回。手动切换后 30 分钟内不因为分差覆盖这次选择，但这条线路如果断了仍会切走。本机接口可以 `pin` 固定一条线路，规则相同。

一条线路连续 3 次被判为断或不可达（评分低于 60、客户端未连接、端口被别的进程占用、订阅里没有活节点）会标成暂停。界面写「已暂停（3 次失败）」和原因。自动换线不再选它。之后每 30 分钟最多做一次低成本探测：成功只恢复成候选，当前线路仍然正常时不会被它抢走；失败就再等 30 分钟。这个时间写在本机状态里，重启换线或开关自动选项都不会提前。电脑睡醒如果已经过点，只补这一次，不把欠下的次数补完。手动停用或手动暂停不会在 30 分钟后自己复活。选择线路窗口只做轻量延迟，不跑这轮评分。你可以按「取消暂停」，也可以直接手动切过去，手动切换会清掉这条的失败暂停。在设置里取消勾选「启用」，是另外一回事：这条线路不再参与检测和自动选择。

mihomo 的 9090 可以列出节点，并用它的 delay 接口逐个检测，不先改当前节点。真正切到某个节点是 `PUT /proxies/<组>`，这会改变 mihomo 正在用的节点，测试里被 `HUANXIAN_FORBID_SWITCH` 拦住。密钥只从环境变量 `HUANXIAN_CLASH_API_SECRET` 或应用支持目录的 `clash.secret` 读取。小火箭和极连云没有这样的节点接口时，按整个客户端检测和切换。

手动、自动、命令行和本机接口都走同一个切换函数，用同一把锁。日志里有时间、原线路、新线路、原因和脚本输出。

这些数字写在 `~/Library/Application Support/换线/config.json`：`detectIntervalSeconds`、`debounceFailures`、`cooldownSeconds`、`probeStaleSeconds`、`preferSlackMs`。改完重新打开 App。界面上的开关会立刻保存。

## 切换记录

每次真正调用了脚本的切换，以及外部请求被冷却或「目标刚刚测速失败」拒绝的情况，都会记下时间、来源、来去线路、原因、退出码和脚本输出。来源是：

- 手动·菜单
- 手动·窗口
- 手动·快捷键
- 外部·命令行
- 外部·接口
- 自动

记录在应用支持目录的 `logs.jsonl`，主窗口可以查看和复制。单条脚本输出最多保留 4000 字，文件最多保留最近 2000 条。

## 开机自启

主窗口里打开「开机自启」。优先用 macOS 13 的 `SMAppService`。如果系统不接受临时签名的 App，就退回 LaunchAgent：

`~/Library/LaunchAgents/local.huanxian.mac-vpn-switch.plist`

plist 里只有 App 可执行文件路径，没有订阅、密钥或令牌。

## 全局快捷键

默认打开。`⌃⌥⌘S`（Control、Option、Command 和 S）按已启用线路的排序切到下一条，记为手动切换，不受冷却限制。可以在主窗口关掉。

## 账号与订阅

菜单「账号与订阅」里，mihomo、小火箭、极连云可以分别保存订阅链接和账号密码。点保存后写入钥匙串。界面只显示「已保存」和遮罩：订阅只留协议和主机名，密码固定显示为圆点。可以替换或删除。

查找本机 mihomo 配置时，只读 `proxy-providers` 里的 `url`。先列出遮罩后的主机名，你点保存才会写入钥匙串。小火箭和极连云没有公开、可靠的配置读取方式，不能从它们的界面里自动抄订阅，也不会拦截你在别的 App 里的输入。

通用订阅也只放在钥匙串里，一条地址可以同时分给 mihomo 和小火箭。SwiftGate 和极连云没有公开、可靠的订阅导入方式，不放进分配列表。换线拉取订阅时不走系统代理，用来显示节点数、剩余流量和到期时间（`subscription-userinfo`）。认 Clash 完整配置和 base64 节点列表。

导入前会先确认。mihomo 会把现有配置备份成 `.huanxian-backup`，写入 proxy-provider，把 `proxy` 设为 `DIRECT`，并在规则最前面加入这条订阅域名的 `DIRECT`，避免订阅被送进坏节点。写完再用本机 9090 刷新。小火箭用 `shadowrocket://add/sub://` 打开并请求导入。

更新已保存的 mihomo 订阅时，优先调用本机 `9090` 刷新，不改配置文件。极连云若要重新登录，会用辅助功能把钥匙串里的账号密码填进登录窗口。第一次会请你在系统设置里允许辅助功能。窗口标题和输入框名称写在 `~/Library/Application Support/换线/login-forms.json`，默认值还没有在真实的极连云窗口上核对过。

所有线路都不通、但百度直连正常，或者检测输出里出现 `AUTH=expired` 时，会先尝试更新订阅或重新登录，再测一次。两次尝试至少间隔 10 分钟。失败会发通知，请你到设置页重新填写，新内容覆盖旧的。

本机接口只能看是否已保存，以及触发更新或重新登录：

```bash
"$BIN" secrets
"$BIN" refresh-sub
"$BIN" relogin jilianyun
```

`secrets` 的 JSON 只有布尔值，没有链接和密码。

## 外部控制

给本机上的 Hermes、Grok Bot 或其他助手用。默认关闭，主窗口里可以一键关掉或打开。

安全设计：

- 只绑定 `127.0.0.1`，拒绝 `0.0.0.0` 和其他地址。连上来的对端也必须是 127.0.0.0/8。
- 首次启动生成 32 字节随机令牌，写在 `~/Library/Application Support/换线/token`，权限 `600`。目录权限 `700`。令牌不进仓库，界面不明文展示，可以点「复制令牌」。
- 每个请求都要 `Authorization: Bearer <令牌>`。比较时走固定长度异或，避免按内容提前返回。
- 命令行和接口发起的切换记为外部来源，与自动换线共用冷却。目标如果有一份新鲜测速而且不可达，就拒绝，不调用脚本。
- 同一时间脚本调用会串行。接口一次处理一个连接，测速和切换进行时，下一个请求会等这次结束。
- `switch` 的 id 必须是线路列表里的一条。接口不能读取钥匙串里的订阅或密码。

默认端口 `12721`，在主窗口改完点「应用端口」。也写在 `config.json` 的 `apiPort`。

命令行（输出 JSON，除了 `detect`）：

```bash
BIN=~/Applications/换线.app/Contents/MacOS/huanxian
"$BIN" status
"$BIN" speedtest
"$BIN" switch clash
"$BIN" logs
"$BIN" auto on
"$BIN" auto off
"$BIN" analyze
"$BIN" metrics
"$BIN" detect
```

`detect` 直接跑只读检测，不经过接口，也不改系统代理。其余命令要求 App 正在运行且外部控制已打开。CLI 自己读支持目录里的端口和令牌，并带上 `X-Huanxian-Source: cli`。

接口都在 `http://127.0.0.1:12721`：

| 方法 | 路径 | 作用 |
| --- | --- | --- |
| GET | `/v1/status` | 当前线路、三条状态、开关 |
| POST | `/v1/speedtest` | 测速，不切换 |
| POST | `/v1/switch` | 正文 `{"client":"clash"}` |
| GET | `/v1/logs?limit=100` | 切换记录 |
| POST | `/v1/auto` | 正文 `{"enabled":true}` |
| GET | `/v1/analyze` | 分析报告。外部分析打开时会调用它，否则只有本机规则 |
| GET | `/v1/metrics?limit=200` | 原始测速、检测和切换记录，给外部助手自己分析 |

业务上的拒绝（冷却、未知线路）也返回 HTTP 200 和 `{"ok":false,"error":"..."}`。未带令牌是 401。CLI 在 `ok` 不是 true 时退出码为 1。

```bash
TOKEN=$(cat "$HOME/Library/Application Support/换线/token")
curl -s -H "Authorization: Bearer $TOKEN" http://127.0.0.1:12721/v1/status
```

更完整的字段说明在 `integrations/API.md`。Hermes 技能示例在 `integrations/hermes/SKILL.md`，需要的话自己复制到 `~/.hermes/skills/huanxian/`。

## 分析

App 把测速和检测记在应用支持目录的 `probes.jsonl`、`detects.jsonl`。本机规则不联网，看最近 7 天（没有近 7 天的数据就用全部）：

- 每条线路的样本数、可用率、中位延迟、P95、抖动（P95 减中位）、断线次数
- 抖动达到 150 ms 且样本不少于 5 次，标成经常抖动
- 按本机小时看哪条更稳（该小时至少 2 个样本）
- 首选：可用率优先，再看中位延迟，抖动大的减分。完全没测通就不推荐

主窗口展示这些结论。自动换线选线时会参考首选。

## 外部分析

默认关闭。这是一个可选的 OpenAI 兼容接口，不是换线必需的。

打开前要填 `http` 或 `https` 地址。密钥只从这两处读，不会写进仓库或配置 JSON：

- 环境变量 `HUANXIAN_AI_API_KEY`
- `~/Library/Application Support/换线/ai.key`（一行，建议权限 600）

发出去的内容只有聚合后的可用率、延迟、断线次数和最近的测速是否成功。不发送订阅、令牌、脚本原文或代理地址。模型如果推荐了三条线路之外的名字，会被丢掉。调用失败就继续用本机规则。自动换线不会为了分析去执行 `switch`。

## 开发

```bash
make test     # swift test，不联网也能过，不执行 switch
make detect   # 只读当前客户端
make install  # 安装到 ~/Applications/换线.app
```

逻辑在 `Sources/HuanxianCore`，可以用 `swift test` 在 Linux 上跑。菜单栏、主窗口、通知、全局快捷键和登录项在 `Sources/Huanxian`，需要 Mac 上的 AppKit。

测试里的切换用注入的假脚本。真脚本路径上还有一道 `HUANXIAN_FORBID_SWITCH=1`：`make test` 和 `make detect` 会带上它。正常打开 App 时没有这个变量，手动切换可以执行。

支持目录可以用 `HUANXIAN_SUPPORT_DIR` 指到别处，测试会这么做。日常使用不用设。

## 不做

- 不内置节点，不内置订阅链接，不读取 `vpn.env`
- 不替代小火箭、mihomo 或极连云本身
- 不在测试或安装时执行 `switch`
- 不在安装时改写 `~/.hermes`
