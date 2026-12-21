# 换线本地接口

App 只在外部控制打开时监听 `127.0.0.1`。默认端口 `12721`。不要把端口改成对外网卡。

令牌文件：

```text
~/Library/Application Support/换线/token
```

请求头：

```text
Authorization: Bearer <令牌>
```

命令行会额外带 `X-Huanxian-Source: cli`。没有这个头的请求记为「外部·接口」。这两种来源都受冷却和目标测速保护。不能靠请求头把自己标成菜单或快捷键。

## 命令行

可执行文件：

```text
~/Applications/换线.app/Contents/MacOS/huanxian
```

| 命令 | 作用 |
| --- | --- |
| `status` | 当前状态 JSON，含每条线路的脚本错误 |
| `speedtest` | 测已启用线路的本机端口，不改系统代理 |
| `switch <线路 id>` | 调用该线路的 activate |
| `clients` | 线路列表 |
| `logs` | 最近切换和检测失败记录 |
| `auto on` / `auto off` | 开关自动换线 |
| `check` | 马上做一轮站点检测 |
| `pin <id>` / `pin off` | 固定一条线路，或取消固定 |
| `analyze` | 分析报告 |
| `metrics` | 原始指标 |
| `detect` | 汇总全部线路的 detect，只读 |
| `detect <线路 id>` | 只探测这一条，只读 |

外部控制关闭时，`status`、`clients`、`secrets`、`logs`、`metrics`、`analyze`、`check`、`detect` 在本机只读，不会切换，JSON 里 `source` 是 `local`，`switched` 是 false。`switch`、`pin`、`auto`、`refresh-sub`、`relogin` 仍然需要外部控制，并且 App 正在运行。App 没开或外部控制没开时，这些会改状态的命令返回：

```json
{"ok":false,"error":"app_not_running","message":"换线没有在运行，或外部控制没有在监听"}
```

或 `error` 为 `api_disabled`。退出码不是 0。

## status

`GET /v1/status`

```json
{
  "ok": true,
  "title": "换线·通",
  "active": "clash",
  "activeLabel": "mihomo",
  "healthy": true,
  "proxy": "http://127.0.0.1:7890",
  "autoSwitch": false,
  "apiEnabled": true,
  "apiPort": 12721,
  "version": "0.3.0",
  "build": "3",
  "cooldownRemainingSeconds": 0,
  "lines": [
    {"id": "shadowrocket", "label": "小火箭", "port": 1082, "active": false, "latencyMs": 40, "reachable": true}
  ]
}
```

`lines` 里还有 `apiPort`（只有 mihomo 为 9090）、`probedAt`。

## speedtest

`POST /v1/speedtest`

返回和 status 相同的快照，`lines[].latencyMs` 是这次的毫秒数。不可达时 `reachable` 为 false，`latencyMs` 为空。

## switch

`POST /v1/switch`

```json
{"client": "shadowrocket"}
```

成功：

```json
{"ok": true, "message": "已切换到小火箭", "log": {"source": "cli", "sourceLabel": "外部·命令行"}}
```

`setProxy` 退出码 0 还不够。读回的系统代理如果仍是旧端口，`ok` 为 false，原来的代理会尽量保持。退出其它客户端超时是 `error` 为 `partial`：代理可能已经指向新端口，但没有强行结束旧进程，也不算完全成功。

拒绝时 `ok` 为 false。`error` 取值：

| error | 含义 |
| --- | --- |
| `unknown_client` | 线路列表里没有这个 id，或 id 含有不允许的字符。不会执行脚本 |
| `disabled` | 这条线路已停用 |
| `already_active` | 已经在用这条 |
| `cooldown` | 冷却中，`retryAfterSeconds` 是剩余秒数 |
| `target_down` | 有一份新鲜测速，而且不可达 |
| `script_failed` | 没有发现可用端口，或系统代理读回不一致。`message` 写明原因。系统代理未改，或已尝试恢复 |
| `partial` | 代理已指向目标端口，但旧客户端退出超时。没有强行结束 |

`client` 必须是 `clients.json` 里的 id。原生模式由换线设置系统代理到该线路端口；适配脚本仍调用 `activate`；vpn_ctl 兼容模式仍映射成 `vpn_ctl.sh switch <id>`。连续 3 次断或不可达的线路会被暂停，自动切换不会选它。`POST /v1/unpause`，正文 `{"client":"<id>"}`，可以手动取消暂停。手动切换也会清掉这一条的暂停。

冷却默认 90 秒，从最近一次真正执行脚本开始算。不要立刻重试。

## check

`POST /v1/check` 马上检测。`POST /v1/pin` 正文 `{"client":"clash"}` 固定线路，`{"enabled":false}` 取消固定。

## subscriptions

`GET /v1/subscriptions` 返回通用订阅的名称、遮罩、分配到的客户端、节点数、剩余流量和到期时间。没有订阅全文。

`POST /v1/subscriptions` 正文 `{"label":"主订阅","url":"https://…","clients":["clash","shadowrocket"]}`。`clients` 只能是 `clash` 和 `shadowrocket`。写入钥匙串。

`POST /v1/subscriptions/inspect` 正文 `{"id":"…"}` 直连拉取一次，更新节点数和流量。

`POST /v1/subscriptions/import` 正文 `{"id":"…","confirm":false}` 只返回将要做的事。`confirm` 为 true 才会备份并写入 mihomo，或打开小火箭。

`POST /v1/subscriptions/delete` 正文 `{"id":"…"}`。

## clients

`GET /v1/clients`

返回线路列表：id、显示名、端口、`protocol`（http 或 socks）、可选 `apiPort`、`enabled`、`order`、`mode`（`native`、`adapter` 或 `vpn_ctl`）、`scriptPath`。状态里的 `paused` 和 `pauseReason` 表示这条线路是否已暂停。

## detect one

`POST /v1/detect`

```json
{"id": "clash"}
```

只跑这一条的 detect，不调用 activate。`ok` 为 false 时 `message` 是脚本错误或输出。命令行对应 `huanxian detect clash`。不带 id 的 `huanxian detect` 汇总全部已启用线路，同样只读。

## logs

`GET /v1/logs?limit=100`

`logs` 是结构化记录，`text` 是可复制的纯文本。

## auto

`POST /v1/auto`

```json
{"enabled": true}
```

返回更新后的 status。

## analyze

`GET /v1/analyze`

```json
{"ok": true, "report": {"source": "rules", "recommended": "clash", "reasons": [], "lines": [], "anomalies": []}}
```

`source` 为 `rules` 表示本机规则，为 `external` 表示这次参考了外部分析。线路数字始终来自本机记录。外部分析关闭时不会发网络请求。

## metrics

`GET /v1/metrics?limit=200`

```json
{"ok": true, "probes": [], "detects": [], "switches": []}
```

`probes` 含 `client`、`reachable`、`latencyMs`、`at`。`detects` 含 `active`、`healthy`、`at`。给 Hermes 或 Grok Bot 自己做判断，再调用 `switch`。这里没有订阅和密钥。

## monitor

本地 24 小时监控只读，走已经在跑的检测，不会另外再开一轮轮询，也不会因为这次查询去测速、切线、启停客户端或改 TUN。不会调用外部分析。

`GET /v1/monitor`

`health` 只有四种：`fresh`（测量还在有效期内）、`stale`（有过测量但已过期）、`untested`（还没有测过）、`offline`（进程不在或这次明确失败）。`up` 只在 `fresh` 或 `offline` 时有真假；`stale` 和 `untested` 的 `up` 是空的，不能当成健康。`aiCalled` 固定是 false。响应里没有令牌、订阅地址或脚本输出。

`notification`：`granted` 表示系统通知权限已经允许；`denied` 表示未授权，异常只留在本机；`unknown` 表示还没确认。未授权时不会假装已经弹出通知。

```json
{
  "ok": true,
  "summary": "在看 3 条。离线 0，过期 1，未测 1，这次没通过 0。系统通知权限尚未确认。",
  "lines": [
    {"id": "clash", "label": "mihomo", "health": "fresh", "up": true, "checkedAt": "2026-11-24T00:00:00Z", "paused": false}
  ],
  "anomalies": [],
  "notification": "unknown",
  "aiCalled": false
}
```

`GET /v1/monitor/log?limit=20&before=2026-11-24T00:00:00Z`

`limit` 缺省 20，只能是 1 到 50。`before` 如果带了，必须是 ISO8601。返回这一时刻之前的记录，最多 50 条。记录只保留 24 小时，并且最多 500 条。同一轮检测只记一条，睡醒不会把错过的次数补记完。

10 秒内同一进程最多 30 次监控查询，超过返回 `429`，`error` 是 `rate_limited`。

电脑睡眠或关机时换线进程不在跑，这段时间没有监控记录。

```bash
TOKEN=$(cat "$HOME/Library/Application Support/换线/token")
curl -s -H "Authorization: Bearer $TOKEN" http://127.0.0.1:12721/v1/monitor
curl -s -H "Authorization: Bearer $TOKEN" "http://127.0.0.1:12721/v1/monitor/log?limit=20"
```

外部控制关闭时，`huanxian monitor` 只说明本机不会测速或切线，不读取订阅。

## curl

```bash
TOKEN=$(cat "$HOME/Library/Application Support/换线/token")
curl -s -H "Authorization: Bearer $TOKEN" http://127.0.0.1:12721/v1/status
curl -s -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  -d '{"client":"clash"}' http://127.0.0.1:12721/v1/switch
```

不要把令牌写进仓库、技能文件或聊天记录以外的公开位置。
