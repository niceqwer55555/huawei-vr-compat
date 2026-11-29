#!/bin/sh
# =============================================================================
# 一键安装 —— HVR VR 框架 SM8150 版（一加 7T / SM8150 / Android 11）
#
# 面向用户的安装入口：把独立 VR 应用装进手机并按需授权。默认路线不需要 root，
# 装完即可用。KSU/Magisk/LSPosed 模块为可选增强（见 INSTALL.md）。
#
# 用法（在电脑上、本机装有 adb 的终端里执行）：
#   sh 一键安装.sh                      # 安装核心 APK + 基础授权
#   sh 一键安装.sh <设备序列号>          # 多设备时指定，如 192.168.1.5:5555
#   sh 一键安装.sh <serial> --with-service # 额外安装华为 VR 服务 12（增强）
#   sh 一键安装.sh <serial> --with-openxr # 核心 + Monado OpenXR runtime + Broker
#   sh 一键安装.sh <serial> --all        # 全部：核心 + 服务 + OpenXR runtime + 工具
#   sh 一键安装.sh <serial> --uninstall  # 卸载核心应用（回退）
# =============================================================================
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
SERIAL=""
MODE="core"
WANT_OPENXR=0
for a in "$@"; do
    case "$a" in
        --with-service) MODE="service" ;;
        --with-openxr)  WANT_OPENXR=1 ;;
        --all)          MODE="all"; WANT_OPENXR=1 ;;
        --uninstall)    MODE="uninstall" ;;
        -h|--help)      sed -n '2,18p' "$0"; exit 0 ;;
        *) [ -z "$SERIAL" ] && SERIAL="$a" ;;
    esac
done

step() { echo; echo "===== $* ====="; }

# --- 找 adb -----------------------------------------------------------------
ADB="$(command -v adb 2>/dev/null || true)"
if [ -z "$ADB" ]; then
    for c in /usr/bin/adb /usr/local/bin/adb "$HOME/platform-tools/adb" \
             /opt/platform-tools/adb; do
        [ -x "$c" ] && ADB="$c" && break
    done
fi
[ -n "$ADB" ] || { echo "[FATAL] 未找到 adb，请安装 platform-tools 并加入 PATH" >&2; exit 1; }
if [ -n "$SERIAL" ]; then
    ADB="$ADB -s $SERIAL"
    echo "目标设备: $SERIAL"
fi

step "检查设备连接"
$ADB devices | sed -n '2,$p' | grep -q 'device' \
    || { echo "[FATAL] 没有已授权的设备，请确认 USB 调试已开启并点过「允许」" >&2; exit 1; }
$ADB get-state >/dev/null 2>&1 || { echo "[FATAL] 设备不可用" >&2; exit 1; }
echo "设备: $($ADB getprop ro.product.model 2>/dev/null) / Android $($ADB getprop ro.build.version.release 2>/dev/null)"

APK="$HERE/apk/com.hvr.shell.apk"
SVC="$HERE/apk/华为VR服务-12.0.0.302.apk"
[ -f "$SVC" ] || SVC="$HERE/apk/华为VR服务.apk"

if [ "$MODE" = "uninstall" ]; then
    step "卸载核心应用"
    $ADB uninstall com.hvr.shell || true
    $ADB uninstall com.huawei.hvrsdkserverapp || true
    $ADB uninstall org.cv10.monado.out_of_process.launcher_preview 2>/dev/null || true
    echo "已卸载。Broker 与模块可在系统设置 / Magisk-KSU 里单独禁用。"
    exit 0
fi

step "安装核心 VR 应用 (com.hvr.shell)"
[ -f "$APK" ] || { echo "[FATAL] 缺少 $APK" >&2; exit 1; }
$ADB install -r -g "$APK"

step "基础授权"
# 悬浮窗（后台启动 VR 界面）、通知、安装未知来源
$ADB shell pm grant com.hvr.shell android.permission.SYSTEM_ALERT_WINDOW 2>/dev/null || true
$ADB shell appops set com.hvr.shell SYSTEM_ALERT_WINDOW allow 2>/dev/null || true
$ADB shell appops set com.hvr.shell MANAGE_EXTERNAL_STORAGE allow 2>/dev/null || true
$ADB shell appops set com.hvr.shell REQUEST_INSTALL_PACKAGES allow 2>/dev/null || true
$ADB shell settings put secure enabled_accessibility_services \
    com.hvr.shell/com.hvr.shell.HvrInputService 2>/dev/null || true
$ADB shell settings put secure accessibility_enabled 1 2>/dev/null || true
echo "授权完成（无障碍若未生效，去 设置→无障碍 手动打开「HVR 手柄全局接管」）"

if [ "$MODE" = "service" ] || [ "$MODE" = "all" ]; then
    step "安装华为 VR 服务 12.0.0.302（增强）"
    if [ -f "$SVC" ]; then
        $ADB install -r -g "$SVC" || echo "  服务包安装失败，可忽略（独立应用路线不依赖它）"
    else
        echo "  包内未附服务 APK，跳过"
    fi
fi

if [ "$WANT_OPENXR" = "1" ]; then
    step "安装 Monado CV10 OpenXR runtime + Khronos Broker"
    RT="$HERE/openxr-runtime/Monado-CV10-0.1.4-rc.8-arm64-v8a.apk"
    BR="$HERE/openxr-runtime/Khronos-OpenXR-Runtime-Broker-1.0.0.apk"
    [ -f "$BR" ] && { $ADB install -r -g "$BR" || echo "  Broker 安装失败（可手动装）"; } \
        || echo "  [WARN] 包内未附 Broker，跳过"
    if [ -f "$RT" ]; then
        $ADB install -r -g "$RT" \
            || { echo "  runtime 安装失败，尝试卸载旧签名后重装"; \
                 $ADB uninstall org.cv10.monado.out_of_process.launcher_preview 2>/dev/null || true; \
                 $ADB install -r -g "$RT" || echo "  [WARN] runtime 仍失败"; }
    else
        echo "  [WARN] 包内未附 runtime APK，跳过"
    fi
    echo "  下一步：打开 Khronos Broker → Installed Runtimes → 勾选 Monado CV10 Preview"
    echo "  然后用 hello_xr 验证 controller，详见 OPENXR-验证指南.md"
fi

if [ "$MODE" = "all" ]; then
    step "推送诊断工具到设备 /data/local/tmp"
    $ADB shell mkdir -p /data/local/tmp/hvrfix/tools
    for t in "$HERE"/tools/*.sh; do
        [ -f "$t" ] || continue
        $ADB push "$t" "/data/local/tmp/hvrfix/tools/$(basename "$t")" >/dev/null
        $ADB shell chmod 755 "/data/local/tmp/hvrfix/tools/$(basename "$t")"
    done
    echo "工具已推送。模块（hwvr_compat.zip / vrglass-autostart.zip）请在 Magisk/KSU 里手动安装，见 INSTALL.md。"
fi

step "启动 VR 应用"
$ADB shell am force-stop com.hvr.shell 2>/dev/null || true
$ADB shell monkey -p com.hvr.shell -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 \
    || $ADB shell am start -n com.hvr.shell/.ShellActivity >/dev/null 2>&1 || true
echo
echo "==================== 安装完成 ===================="
echo "把 CV10 / 华为 VR Glass 通过 DP 转到 Type-C 插到手机，桌面会自动进入 VR 模式。"
if [ "$WANT_OPENXR" = "1" ]; then
    echo "OpenXR：打开 Khronos Broker 勾选 Monado CV10 Preview，再用 hello_xr 验证手柄（见 OPENXR-验证指南.md）。"
fi
echo "遇到问题时：sh tools/vr-display-check.sh <serial> 生成诊断，按 INSTALL.md 排查。"
