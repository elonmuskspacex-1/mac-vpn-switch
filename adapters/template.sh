#!/bin/sh
# 换线适配脚本模板
#
# 复制到仓库外再改，例如：
#   ~/Library/Application Support/换线/adapters/my-client.sh
# chmod +x 那个副本。
#
# 不要把订阅 URL、密钥、节点密码写进这个文件。
# 换线不会改写你已经放在应用支持目录里的脚本，make install 也不会。
#
# 约定（退出码 0 表示成功，其它退出码表示失败，stdout/stderr 会原样显示在换线里）：
#   detect      只读。打印 KEY=VALUE，不要改系统代理。
#   activate    把系统代理切到这个客户端。
#   deactivate  可选。不再使用这个客户端时调用；换线切换时只调用目标的 activate。
#
# detect 至少要有：
#   RUNNING=1|0    这个客户端的进程是否在跑
#   ACTIVE=1|0     它是否正是当前生效的系统代理
# 可选：
#   HEALTHY=1|0    线路是否通。不写时，ACTIVE=1 就用 RUNNING 当作通断
#   PROXY=http://127.0.0.1:端口
#   DETAIL=给人看的一句话

cmd="${1:-}"
case "$cmd" in
  detect)
    echo "RUNNING=0"
    echo "ACTIVE=0"
    echo "HEALTHY=0"
    echo "PROXY="
    echo "DETAIL=模板还没有接到真正的客户端"
    exit 0
    ;;
  activate)
    echo "DETAIL=请在 activate 里调用你的客户端，把系统代理切过来" >&2
    exit 1
    ;;
  deactivate)
    exit 0
    ;;
  *)
    echo "usage: $0 detect|activate|deactivate" >&2
    exit 2
    ;;
esac
