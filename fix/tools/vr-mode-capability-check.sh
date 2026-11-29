#!/bin/sh
# vr-mode-capability-check.sh —— 只读体检「高通 7T 上 AOSP 标准 VR Mode / 前缓冲直出能力」
#
# 用法：
#   sh fix/tools/vr-mode-capability-check.sh [serial]      # 默认 192.168.43.133:5555
#   ADB=/path/to/adb sh fix/tools/vr-mode-capability-check.sh <serial>
#
# 背景（见 docs/ALVR-前缓冲直出-可行性评估.md §2.4）：
#   华为用私有 eglDirectModeHISI，高通走 AOSP 标准：
#     - VrManager.setVrMode() + vr_module HAL（麒麟是 vr.kirin980.so）
#     - EGL_KHR_mutable_render_buffer 等扩展（在 libEGL_adreno.so 里）
#   底层 DRM/MSM + dma-buf 由 hotdogb 内核提供（已具备），本脚本只查用户空间能力。
#
# 六段判据：
#   A VR HAL      /vendor/lib*/hw/vr.*.so 是否存在（vr_module HAL 本体）
#   B VrManager   framework 里 android.os.VrManager + 服务是否注册
#   C EGL 扩展    libEGL*.so 里是否含 EGL_KHR_mutable_render_buffer 等标准扩展
#   D 显示模式    眼镜外接屏当前 mode 是否 3200x1600
#   E 内核档      WALT 调度 / gpu freq / thermal（hotdogb 内核能力）
#   F 综合判定    标准直出可行性分级 + 缺口清单
#
# 全部只读：不 setprop、不重建屏、不改内核参数、不发 USB 请求。
set -u

SERIAL="${1:-192.168.43.133:5555}"
if [ -n "${ADB:-}" ]; then
    ADB_BIN="$ADB"
elif command -v adb >/dev/null 2>&1; then
    ADB_BIN=adb
else
    ADB_BIN="D:/Tools/AndroidSDK/platform-tools/adb.exe"
fi

"$ADB_BIN" connect "$SERIAL" >/dev/null 2>&1
sh_shell() { "$ADB_BIN" -s "$SERIAL" shell "$1" 2>/dev/null | tr -d '\r'; }
say() { printf '\n=== %s ===\n' "$1"; }
pf()  { printf '    %-40s %s\n' "$1" "$2"; }

# 检查设备连通
if ! sh_shell 'echo ok' | grep -q ok; then
    echo "无法连接设备 $SERIAL，退出。"
    exit 1
fi

say "A. VR HAL（vr_module 本体，麒麟是 vr.kirin980.so）"
HAL64=$(sh_shell 'ls /vendor/lib64/hw/vr.*.so /vendor/lib/hw/vr.*.so /system/lib64/hw/vr.*.so 2>/dev/null')
HALLEGACY=$(sh_shell 'ls /vendor/lib64/hw/vr.* /vendor/lib/hw/vr.* 2>/dev/null')
if [ -n "$HAL64" ]; then
    pf "VR HAL:" "$HAL64"
    pf "判定:" "✅ 有标准 vr_module HAL"
else
    pf "VR HAL:" "（无 vr.*.so）"
    pf "legacy HAL:" "${HALLEGACY:-（无）}"
    pf "判定:" "❌ 无 VR HAL —— AOSP VrManager.setVrMode 拿不到 HAL 实现"
fi

say "B. VrManager framework / 服务"
# VrManager 是 API 30+ 引入；Android 11 (API 30) 起有
SDK=$(sh_shell 'getprop ro.build.version.sdk')
REL=$(sh_shell 'getprop ro.build.version.release')
pf "Android:" "$REL (SDK $SDK)"
if [ "${SDK:-0}" -ge 30 ] 2>/dev/null; then
    pf "VrManager API:" "✅ SDK>=30，framework 应有 android.os.VrManager"
else
    pf "VrManager API:" "❌ SDK<30，无标准 VrManager"
fi
# 通过 dumpsys 看 vr 服务是否注册（不同 ROM 名字可能是 vr / vrmanager）
VRDS=$(sh_shell 'dumpsys vr 2>/dev/null | head -8')
if echo "$VRDS" | grep -qiE "VrManager|VR Mode|not found|unknown"; then
    pf "dumpsys vr:" "$(echo "$VRDS" | head -3 | tr '\n' ' ')"
else
    pf "dumpsys vr:" "${VRDS:-（无输出/服务未注册）}"
fi
# 麒麟私有 HAL 痕迹（对照）
KIRIN=$(sh_shell 'ls /vendor/lib64/hw/*vr*.so /vendor/lib/hw/*vr*.so 2>/dev/null | grep -iE "vr\.|hivr" | head -5')
pf "VR/HIVR so:" "${KIRIN:-（无）}"

say "C. EGL 扩展（前缓冲直出的关键，在 libEGL 驱动里）"
# 找 Adreno EGL 库
EGLLIBS=$(sh_shell 'ls /vendor/lib64/egl/libEGL*.so /vendor/lib/egl/libEGL*.so /system/lib64/libEGL*.so 2>/dev/null')
pf "EGL 库:" "${EGLLIBS:-（未找到 libEGL*.so）}"
# 用 strings 或 grep -a 在 so 里找扩展名（strings 不一定有，grep -a 兜底）
check_ext() {
    ext="$1"
    found=0
    for lib in $EGLLIBS; do
        if sh_shell "grep -a -o '$ext' $lib 2>/dev/null" | grep -q "$ext"; then
            found=1
            break
        fi
    done
    if [ "$found" = 1 ]; then
        pf "$ext" "✅ 存在"
    else
        pf "$ext" "❌ 未找到"
    fi
}
check_ext "EGL_KHR_mutable_render_buffer"
check_ext "EGL_ANDROID_front_buffer_auto_refresh"
check_ext "EGL_ANDROID_create_native_client_buffer"
check_ext "EGL_KHR_wait_sync"
check_ext "EGL_KHR_reusable_sync"
# 顺带查华为私有扩展（对照，预期没有）
check_ext "eglDirectModeHISI"
check_ext "ShareBufferMode"

say "D. 眼镜外接屏当前 mode"
DMODE=$(sh_shell 'dumpsys display 2>/dev/null | grep -iE "HUAWEIAV03|3200x1600|1920x1080|mode=" | head -12')
pf "display mode:" "${DMODE:-（未取到）}"

say "E. 内核 / 调度 / GPU 档（hotdogb 内核能力）"
KVER=$(sh_shell 'uname -r')
pf "kernel:" "$KVER"
WALT=$(sh_shell 'ls /proc/sys/kernel/sched_walt* /proc/sys/kernel/sched_*boost* 2>/dev/null | head -5')
pf "WALT 节点:" "${WALT:-（无 WALT sysfs 节点）}"
GPUMIN=$(sh_shell 'cat /sys/class/kgsl/kgsl-3d0/devfreq/min_freq 2>/dev/null')
GPUMAX=$(sh_shell 'cat /sys/class/kgsl/kgsl-3d0/devfreq/max_freq 2>/dev/null')
pf "GPU min/max freq:" "${GPUMIN:-?} / ${GPUMAX:-?}"
GPUGOV=$(sh_shell 'cat /sys/class/kgsl/kgsl-3d0/devfreq/governor 2>/dev/null')
pf "GPU governor:" "${GPUGOV:-?}"
THERM=$(sh_shell 'cat /sys/class/thermal/thermal_zone0/temp 2>/dev/null')
pf "thermal_zone0:" "${THERM:-?} m°C"

say "F. 综合判定"
HAS_HAL=0; [ -n "$HAL64" ] && HAS_HAL=1
HAS_MRB=0
for lib in $EGLLIBS; do
    sh_shell "grep -a -o 'EGL_KHR_mutable_render_buffer' $lib 2>/dev/null" | grep -q "EGL_KHR_mutable_render_buffer" && HAS_MRB=1
done
if [ "$HAS_HAL" = 1 ] && [ "$HAS_MRB" = 1 ]; then
    echo "    [A] 标准 VR Mode 全链路齐备（HAL + EGL 扩展）——"
    echo "        可让渲染端（Unity/HVR SDK 或自研 App）用 EGL_KHR_mutable_render_buffer"
    echo "        切单缓冲 + VrManager.setVrMode，走标准前缓冲直出（不降帧）。"
elif [ "$HAS_MRB" = 1 ]; then
    echo "    [B] EGL 标准扩展在，但缺 vr_module HAL ——"
    echo "        setVrMode 可能拿不到 HAL 实现；前缓冲切换本身仍可能可用（App 侧）。"
    echo "        可尝试：不依赖 HAL，直接在渲染端用 EGL_SINGLE_BUFFER 切单缓冲。"
elif [ "$HAS_HAL" = 0 ] && [ "$HAS_MRB" = 0 ]; then
    echo "    [C] 标准 VR HAL 与 EGL 扩展都缺 ——"
    echo "        AOSP 标准直出在 7T 上不可用（厂商未实现 vr HAL / EGL 扩展）。"
    echo "        只剩配置层减负（ALVR-保帧配置清单.md）或自研 EGL 直出 App。"
fi
echo "    注：库里字符串存在≠运行时可用，最终要渲染端 eglQueryString(EGL_EXTENSIONS)"
echo "        实测确认；本脚本只做静态预筛，不改任何设置。"
echo
