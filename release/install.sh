#!/bin/sh
# =============================================================================
# 一键安装 —— CV10 Monado OpenXR 方案（一加 7T / SM8150 / Android 11）
#
# 唯一 VR 入口是 Monado CV10 OpenXR runtime + Khronos Broker。
# 原 com.hvr.shell 自定义 app 是失败实验品，源码与构建已删除，不再安装。
#
# 用法（在电脑上、本机装有 adb 的终端里执行）：
#   sh 一键安装.sh                      # 安装 Broker + Monado runtime（核心）
#   sh 一键安装.sh <设备序列号>          # 多设备时指定，如 192.168.1.5:5555
#   sh 一键安装.sh <serial> --with-service # 额外安装华为 VR 服务 12（可选增强）
#   sh 一键安装.sh <serial> --all        # 全部：核心 + 服务 + 诊断工具
#   sh 一键安装.sh <serial> --uninstall  # 卸载 runtime/Broker（回退）
# =============================================================================
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
SERIAL=""
MODE="core"
for a in "$@"; do
    case "$a" in
        --with-service) MODE="service" ;;
        --all)          MODE="all" ;;
        --uninstall)    MODE="uninstall" ;;
        --with-openxr)  : ;;  # 兼容旧参数：Monado 现在就是核心，无需额外开关
        -h|--help)      sed -n '2,16p' "$0"; exit 0 ;;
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

SVC="$HERE/apk/华为VR服务-12.0.0.302.apk"
[ -f "$SVC" ] || SVC="$HERE/apk/华为VR服务.apk"

if [ "$MODE" = "uninstall" ]; then
    step "卸载 Monado runtime / Broker（com.hvr.shell 早已移除）"
    $ADB uninstall org.cv10.monado.out_of_process 2>/dev/null || true
    $ADB uninstall org.cv10.monado.out_of_process.launcher_preview 2>/dev/null || true
    $ADB uninstall org.khronos.openxr.runtime_broker 2>/dev/null || true
    echo "已卸载。KSU/Magisk 模块可在 Magisk-KSU 里单独禁用。"
    exit 0
fi

step "安装 Khronos OpenXR Runtime Broker"
BR="$HERE/openxr-runtime/Khronos-OpenXR-Runtime-Broker-1.0.0.apk"
[ -f "$BR" ] && { $ADB install -r -g "$BR" || echo "  Broker 安装失败（可手动装）"; } \
    || echo "  [WARN] 包内未附 Broker，跳过"

step "安装 Monado CV10 OpenXR runtime（主 VR 入口）"
RT="$HERE/openxr-runtime/Monado-CV10-arm64-v8a.apk"
[ -f "$RT" ] || { echo "[FATAL] 缺少 $RT（应是源码编译版 Monado CV10）" >&2; exit 1; }
$ADB install -r -g "$RT" \
    || { echo "  runtime 安装失败，尝试卸载旧签名后重装"; \
         $ADB uninstall org.cv10.monado.out_of_process.launcher_preview 2>/dev/null || true; \
         $ADB uninstall org.cv10.monado.out_of_process 2>/dev/null || true; \
         $ADB install -r -g "$RT" || echo "  [FATAL] runtime 仍失败"; }

step "USB / 蓝牙权限提示"
echo "  1) 连接眼镜时允许 USB 访问；2) 首次手柄扫描按系统提示允许附近设备/蓝牙。"
echo "  3) 打开 Khronos Broker → Installed Runtimes → 勾选 Monado CV10。"
echo "  4) 用 hello_xr 验证 controller 与 6DoF Kit，详见 OPENXR-验证指南.md"

if [ "$MODE" = "service" ] || [ "$MODE" = "all" ]; then
    step "安装华为 VR 服务 12.0.0.302（可选增强）"
    if [ -f "$SVC" ]; then
        $ADB install -r -g "$SVC" || echo "  服务包安装失败，可忽略（Monado 路线不依赖它）"
    else
        echo "  包内未附服务 APK，跳过"
    fi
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

step "启动 Monado CV10"
# 启动器入口以源码编译版为准；preview 包名作回退。
if $ADB shell pm resolve-activity --brief org.cv10.monado.out_of_process >/dev/null 2>&1; then
    $ADB shell monkey -p org.cv10.monado.out_of_process -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
else
    $ADB shell monkey -p org.cv10.monado.out_of_process.launcher_preview -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
fi
echo
echo "==================== 安装完成 ===================="
echo "把 CV10 / 华为 VR Glass 通过 DP 转到 Type-C 插到手机并允许 USB 访问。"
echo "打开 Khronos Broker 勾选 Monado CV10，再用 hello_xr 验证手柄与 6DoF Kit（见 OPENXR-验证指南.md）。"
echo "遇到问题时：sh tools/vr-display-check.sh <serial> 生成诊断，按 INSTALL.md 排查。"
