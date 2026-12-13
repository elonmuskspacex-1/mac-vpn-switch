# 换线 / mac-vpn-switch

Mac 菜单栏 App，带主窗口。默认原生模式：自己看系统代理和本机端口，用 `networksetup` 切换。旧的 `vpn_ctl.sh` 条目会迁到原生。自定义适配脚本仍可保留。订阅和密码只进钥匙串 `com.huanxian.app`。

逻辑在 `Sources/HuanxianCore`（Linux 上 `swift test` 能编）。AppKit 界面在 `Sources/Huanxian`。连续 3 次断或不可达的线路会暂停，自动换线跳过它，探测退避到最多 30 分钟。通用订阅只进钥匙串，只能分配给 mihomo 和小火箭。

## Build & Test
- `make test` — `swift test`，不切网。Mac 上还会再编一次 App
- `make detect` — 读当前客户端，不切网
- `make install` — 装到 `~/Applications/换线.app`，不写 `~/.hermes`
- 不要在测试里跑 `switch`，那会改系统代理
- 外部令牌和 AI 密钥只在 `~/Library/Application Support/换线/`

## Git
- Conventional commits: `type(scope): message`
- Push to both GitHub and Gitea
