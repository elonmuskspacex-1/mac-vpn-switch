# 交给 Cursor 写

显示名：换线  
仓库：mac-vpn-switch  
路径：/Users/apple/mac-vpn-switch

## 做什么

Mac 菜单栏 App。点一下，在这三个已有客户端之间切换：

- 小火箭 `shadowrocket`，本机口 1082
- mihomo `clash`，本机口 7890，API 9090
- 极连云 `jilianyun`，本机口 7892

真正切换只调用这一条，不要重写切换逻辑，不要读订阅：

`~/.hermes/skills/devops/vpn-stability-agent/scripts/vpn_ctl.sh`

命令：

- `vpn_ctl.sh detect` 只读，输出 `KEY=VALUE`
- `vpn_ctl.sh switch clash|shadowrocket|jilianyun` 会改系统代理

菜单栏显示「换线·通」或「换线·断」。菜单里能切三个客户端、刷新、复制上次输出、退出。无 Dock 图标（LSUIElement）。

## 不要

- 不要把订阅 URL、secret、vpn.env 写进仓库
- 不要在测试或安装时执行 `switch`（会改皇上正在用的网）
- 不要新建节点、不要内置机场

## 验收

- `make test` 不联网也能过
- `make detect` 能打出当前客户端，且不改系统代理
- `make install` 装到 `~/Applications/换线.app`
- 提交信息用 `feat: 换线 Mac 菜单栏 VPN 切换`
- 写完把结果留在本目录，不要另开仓库
