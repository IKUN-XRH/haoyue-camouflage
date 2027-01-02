#!/system/bin/sh
# 查看/切换应用隐藏 UID 过滤开关；统一走 modctl（JSON 校验、毫秒+进程号备份、保留属主/标签）。
MODDIR=${MODDIR:-$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)}
exec "$MODDIR/bin/modctl" hide-uid "$@"
