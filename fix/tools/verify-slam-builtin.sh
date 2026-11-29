#!/system/bin/sh
# verify-slam-builtin.sh —— 真机上验证 SLAM 库是否已内置、能否加载
# 用法：adb push 到手机后 `sh verify-slam-builtin.sh <包名>`，或直接在手机终端跑。
PKG="${1:-org.cv10.monado.out_of_process}"
echo "=== 6DoF SLAM 内置库真机自检 ==="
echo "包名: $PKG"

BASE=$(pm path "$PKG" 2>/dev/null | head -1 | sed 's/package://')
echo "APK: $BASE"
[ -n "$BASE" ] || { echo "[失败] 未找到包 $PKG"; exit 1; }

echo ""
echo "--- 1) APK 内是否含内置 so ---"
# 用 unzip -l（若有）或直接看 nativeLibraryDir
NATIVE_DIR=$(dirname "$BASE")/lib/arm64-v8a
# Android 5+ 解压 so 到 /data/app/<pkg>-xxx/lib/arm64-v8a
for d in /data/app/*${PKG}*/lib/arm64-v8a "$NATIVE_DIR"; do
    [ -d "$d" ] || continue
    echo "nativeLibraryDir: $d"
    for so in libarvr_slam.so libcv10-kit-slam.so libVR6Dof.so libc++_shared.so; do
        if [ -f "$d/$so" ]; then
            echo "  ✓ $so ($(stat -c %s "$d/$so" 2>/dev/null) bytes)"
        else
            echo "  ✗ $so 缺失"
        fi
    done
done

echo ""
echo "--- 2) 主库 SHA-256（期望 2268ff5e...b46a9）---"
LIB=$(find /data/app -path "*${PKG}*/lib/arm64-v8a/libarvr_slam.so" 2>/dev/null | head -1)
if [ -n "$LIB" ]; then
    sha256sum "$LIB" 2>/dev/null || echo "（手机无 sha256sum，请用 app 内『SLAM自检』按钮查看哈希）"
else
    echo "未找到 libarvr_slam.so，或在非标准路径。"
fi

echo ""
echo "--- 3) App 自检入口（推荐）---"
echo "打开 HVR Shell → 硬件诊断：报告末尾『6DoF SLAM 内置库』应显示 存在:是 / 校验:通过"
echo "点『SLAM自检』按钮：应显示桥 dlopen 成功、SLAM init/start 成功、接受 6 条 IMU + 2 帧。"
echo ""
echo "--- 4) 真机 6DoF 还需 ---"
echo "· 插上 6DoF Kit (12D1:3A09) 并授权 USB"
echo "· Camera2 打开 LENS_FACING_EXTERNAL / Y8 / 1280x481 相机"
echo "· 读定位器校准生成真实 slam-params.bin（非自检用的全零参数）"
echo "· 送真实 IMU + 双目帧，观察有效位姿"
