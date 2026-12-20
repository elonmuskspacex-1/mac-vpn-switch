# 换线

Mac 专用 VPN 切换。菜单栏点一下，在小火箭、mihomo、极连云之间换。

仓库名：`mac-vpn-switch`  
显示名：换线

本程序不存订阅、不存密钥。真正换线仍走本机已有脚本：

`~/.hermes/skills/devops/vpn-stability-agent/scripts/vpn_ctl.sh`

## 装上

```bash
cd ~/mac-vpn-switch
make install
open ~/Applications/换线.app
```

菜单栏出现「换线·通」或「换线·断」。点开可切到小火箭 / mihomo / 极连云。

## 命令行（不改网）

```bash
make test
make detect
```

`switch` 会改系统代理，菜单里点了才执行。

## 不做

- 不内置节点、不内置订阅链接
- 不替代小火箭或 Clash 本体
- 极连云没有控制器时，脚本只能拉起 App，不能按名换节点

## 许可

[![License: MITNC-1.0](https://img.shields.io/badge/License-MITNC--1.0-red.svg)](LICENSE)

本仓库使用 MIT + NO CLAUDE License（`MITNC-1.0`，SPDX: `LicenseRef-MITNC-1.0`），详见 [LICENSE](LICENSE)。
