#!/bin/sh
# =============================================================================
# 启动VR桌面 —— 在已安装模块的设备上重建华为 VR 3D 桌面会话
#
# 这是 17t/tools/_patch/start_vr_desktop.sh 的用户入口副本。它只在「走原生
# 华为桌面 + 换芯路线」时需要；若你用的是 Monado CV10 OpenXR 路线，直接用
# hello_xr / Monado 启动器即可，不必运行本脚本。
#
# 前置：设备需 root（KSU/Magisk），且 /data/local/tmp 下已备好对应库与工具
#       （详见 INSTALL.md「原生桌面路线」一节）。
#
# 用法：
#   sh 启动VR桌面.sh                 # 本机 adb 单设备
#   sh 启动VR桌面.sh <serial>        # 指定设备
#   sh 启动VR桌面.sh <serial> push   # 先把本脚本推到设备再执行
# =============================================================================
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
SERIAL=""
ACTION="run"
for a in "$@"; do
    case "$a" in
        push) ACTION="push" ;;
        -h|--help) sed -n '2,16p' "$0"; exit 0 ;;
        *) [ -z "$SERIAL" ] && SERIAL="$a" ;;
    esac
done
ADB="$(command -v adb || true)"
[ -n "$ADB" ] || { echo "[FATAL] 未找到 adb" >&2; exit 1; }
[ -n "$SERIAL" ] && ADB="$ADB -s $SERIAL"

SRC="$HERE/tools/start_vr_desktop.sh"
[ -f "$SRC" ] || SRC="$HERE/启动VR桌面.sh"
[ -f "$SRC" ] || { echo "[FATAL] 找不到 start_vr_desktop.sh" >&2; exit 1; }

if [ "$ACTION" = "push" ]; then
    $ADB push "$SRC" /data/local/tmp/start_vr_desktop.sh >/dev/null
    $ADB shell chmod 755 /data/local/tmp/start_vr_desktop.sh
    echo "已推送到 /data/local/tmp/start_vr_desktop.sh"
    echo "在设备上执行：su -c 'sh /data/local/tmp/start_vr_desktop.sh'"
else
    echo "在设备上运行启动脚本（需要 root）："
    $ADB shell "su -c 'sh /data/local/tmp/start_vr_desktop.sh'" 2>/dev/null \
        || $ADB shell "sh /data/local/tmp/start_vr_desktop.sh"
    echo "完成。日志：/data/local/tmp/vr_desktop.log"
fi
