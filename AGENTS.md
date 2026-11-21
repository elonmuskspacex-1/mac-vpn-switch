# 换线 / mac-vpn-switch

Mac 菜单栏 App，带主窗口。只调用本机 `vpn_ctl.sh`，不保存订阅、密钥、节点名列表。

逻辑在 `Sources/HuanxianCore`（Linux 上 `swift test` 能编）。AppKit 界面在 `Sources/Huanxian`。线路在应用支持目录的 `clients.json`，每条一个适配脚本；默认三条走现有 `vpn_ctl.sh` 兼容模式。订阅和密码只进钥匙串 `com.huanxian.app`，不要写进仓库、日志或接口。

## Build & Test
- `make test` — `swift test`，不切网。Mac 上还会再编一次 App
- `make detect` — 读当前客户端，不切网
- `make install` — 装到 `~/Applications/换线.app`，不写 `~/.hermes`
- 不要在测试里跑 `switch`，那会改系统代理
- 外部令牌和 AI 密钥只在 `~/Library/Application Support/换线/`

## Git
- Conventional commits: `type(scope): message`
- Push to both GitHub and Gitea
