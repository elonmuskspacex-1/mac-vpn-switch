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
| `status` | 当前状态 JSON |
| `speedtest` | 测三条本机端口，不改系统代理 |
| `switch shadowrocket\|clash\|jilianyun` | 手动外部切换 |
| `logs` | 最近切换记录 |
| `auto on` / `auto off` | 开关自动换线 |
| `analyze` | 分析报告 |
| `metrics` | 原始指标 |
| `detect` | 只读脚本输出，不走接口 |

`detect` 之外，App 没开或外部控制没开时：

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

拒绝时 `ok` 为 false。`error` 取值：

| error | 含义 |
| --- | --- |
| `unknown_client` | 不是三个客户端之一 |
| `already_active` | 已经在用这条 |
| `cooldown` | 冷却中，`retryAfterSeconds` 是剩余秒数 |
| `target_down` | 有一份新鲜测速，而且不可达 |
| `script_failed` | 脚本已执行但退出码不是 0 |

冷却默认 90 秒，从最近一次真正执行脚本开始算。不要立刻重试。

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

## curl

```bash
TOKEN=$(cat "$HOME/Library/Application Support/换线/token")
curl -s -H "Authorization: Bearer $TOKEN" http://127.0.0.1:12721/v1/status
curl -s -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  -d '{"client":"clash"}' http://127.0.0.1:12721/v1/switch
```

不要把令牌写进仓库、技能文件或聊天记录以外的公开位置。
