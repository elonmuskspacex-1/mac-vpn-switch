# 换线 / mac-vpn-switch

Mac 菜单栏 App。只调用本机 `vpn_ctl.sh`，不保存订阅、密钥、节点名列表。

## Build & Test
- `make test` — 解析自测，不切网
- `make detect` — 读当前客户端，不切网
- `make install` — 装到 `~/Applications/换线.app`
- 不要在测试里跑 `switch`，那会改系统代理

## Git
- Conventional commits: `type(scope): message`
- Push to both GitHub and Gitea
