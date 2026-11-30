#!/bin/sh
# =============================================================================
# build-release.sh —— 一键编译并打包「HVR VR 框架 SM8150 版」完整发布包
#
# 产物：release/dist/cv10-monado-<VERSION>.tar.gz（+ .zip）
#
# VR 方案已切换为 Monado CV10 OpenXR runtime：原 com.hvr.shell 自定义 app
# 是失败的实验品，其源码与构建脚本已删除。现在唯一 VR 入口是 Monado CV10
# （源码编译版）+ Khronos Broker，由 OpenXR 应用提供桌面/手柄/6DoF 能力。
#
# 包内含：【Monado CV10 OpenXR runtime + Khronos Broker（主 VR 入口）】、
#        华为 VR 服务 12、换芯 dex、KSU/Magisk/LSPosed 模块、诊断工具、
#        native 库（6DoF Kit 资产）、技术文档与指导手册。
#
# 用法：
#   sh release/build-release.sh                    # 默认 VERSION=v1.0.0-sm8150
#   VERSION=v1.1.0 sh release/build-release.sh     # 指定版本
#   SKIP_BUILD=1 sh release/build-release.sh       # 跳过编译，仅组装已有产物
#
# 依赖（可用环境变量覆盖，脚本会自动探测沙箱/CI 常见路径）：
#   ANDROID_JAR  BUILD_TOOLS  D8_JAR  JAVA_HOME  NDK  AAPT2/ZIPALIGN/APKSIGNER
#   ANDROID_SDK_ROOT（CI 里由 setup-android 提供）
# =============================================================================
set -e

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REL="$ROOT/release"
VERSION="${VERSION:-v1.0.0-sm8150}"
PKGDIR="cv10-monado-${VERSION}"
OUT="$REL/dist"
STAGE="$OUT/$PKGDIR"
SKIP_BUILD="${SKIP_BUILD:-0}"

step() { echo; echo "===== $* ====="; }
die()  { echo "[FATAL] $*" >&2; exit 1; }

# ---------------------------------------------------------------------------
# 工具链探测：CI（ANDROID_SDK_ROOT + setup-java）与本地沙箱都能用
# ---------------------------------------------------------------------------
step "探测构建工具链"
: "${JAVA_HOME:=$(dirname "$(dirname "$(readlink -f "$(command -v javac)")")")}"
export JAVA_HOME
[ -x "$JAVA_HOME/bin/javac" ] || die "JAVA_HOME 无 javac: $JAVA_HOME"

# BUILD_TOOLS：优先环境变量，其次 SDK 目录下最高版本
if [ -z "$BUILD_TOOLS" ]; then
    for base in "$ANDROID_SDK_ROOT/build-tools" "$ANDROID_HOME/build-tools"; do
        [ -d "$base" ] || continue
        BUILD_TOOLS="$(ls -d "$base"/* 2>/dev/null | sort -V | tail -1)"
        break
    done
fi
# 沙箱兜底：此前实测可用的 build-tools
if [ -z "$BUILD_TOOLS" ] && [ -d /tmp/bt/x/android-14 ]; then
    BUILD_TOOLS=/tmp/bt/x/android-14
fi
[ -n "$BUILD_TOOLS" ] || die "找不到 build-tools，请设置 BUILD_TOOLS"
for t in aapt2 zipalign apksigner d8; do
    command -v "$t" >/dev/null 2>&1 && continue
    [ -e "$BUILD_TOOLS/$t" ] || die "build-tools 缺少 $t: $BUILD_TOOLS"
done

# ANDROID_JAR
if [ -z "$ANDROID_JAR" ]; then
    for base in "$ANDROID_SDK_ROOT/platforms" "$ANDROID_HOME/platforms"; do
        [ -d "$base" ] || continue
        ANDROID_JAR="$(ls -d "$base"/android-*/android.jar 2>/dev/null | sort -V | tail -1)"
        break
    done
fi
[ -z "$ANDROID_JAR" ] && [ -f "$ROOT/sdk30/android-11/android.jar" ] \
    && ANDROID_JAR="$ROOT/sdk30/android-11/android.jar"
[ -f "$ANDROID_JAR" ] || die "找不到 android.jar，请设置 ANDROID_JAR"

# D8_JAR（compat dex 用）
if [ -z "$D8_JAR" ]; then
    [ -f "$BUILD_TOOLS/lib/d8.jar" ] && D8_JAR="$BUILD_TOOLS/lib/d8.jar"
fi
[ -z "$D8_JAR" ] && [ -f /tmp/r8.jar ] && D8_JAR=/tmp/r8.jar
[ -f "$D8_JAR" ] || die "找不到 r8/d8.jar，请设置 D8_JAR"

# NDK（桥编译用）
if [ -z "$NDK" ]; then
    for base in "$ANDROID_SDK_ROOT/ndk" "$ANDROID_HOME/ndk"; do
        [ -d "$base" ] || continue
        NDK="$(ls -d "$base"/* 2>/dev/null | sort -V | tail -1)"
        break
    done
fi
[ -z "$NDK" ] && [ -d "$ROOT/../android-ndk-r26c" ] && NDK="$ROOT/../android-ndk-r26c"

echo "JAVA_HOME   = $JAVA_HOME"
echo "BUILD_TOOLS = $BUILD_TOOLS"
echo "ANDROID_JAR = $ANDROID_JAR"
echo "D8_JAR      = $D8_JAR"
echo "NDK         = ${NDK:-<未设置,保留现有 so>}"

# 导出给子脚本
export ANDROID_JAR BUILD_TOOLS D8_JAR JAVA_HOME NDK

# ---------------------------------------------------------------------------
# 编译
# ---------------------------------------------------------------------------
if [ "$SKIP_BUILD" = "1" ]; then
    step "SKIP_BUILD=1，跳过编译，沿用现有产物"
else
    step "编译换芯 dex（SBS 面板修复）—— shell 已删除，这是唯一需要本地编译的组件"
    chmod +x "$ROOT/tools/build-compat-dex.sh"
    ANDROID_JAR="$ANDROID_JAR" D8_JAR="$D8_JAR" \
        OUT="$OUT/compat-sbs-panel-fix-$VERSION.dex" \
        sh "$ROOT/tools/build-compat-dex.sh"
fi

# ---------------------------------------------------------------------------
# 组装发布目录
# ---------------------------------------------------------------------------
step "组装发布目录: $STAGE"
rm -rf "$STAGE"
mkdir -p "$STAGE/apk" "$STAGE/modules" "$STAGE/tools" \
         "$STAGE/native/arm64-v8a" "$STAGE/docs" "$STAGE/原包说明" \
         "$STAGE/openxr-runtime"

# 华为 VR 服务 12：优先发布素材，其次上一级 vrservice12，最后原包回退
if [ -f "$REL/assets/华为VR服务-12.0.0.302.apk" ]; then
    cp -f "$REL/assets/华为VR服务-12.0.0.302.apk" "$STAGE/apk/华为VR服务-12.0.0.302.apk"
elif [ -f "$ROOT/../vrservice12/vrservice-12.0.0.302.apk" ]; then
    cp -f "$ROOT/../vrservice12/vrservice-12.0.0.302.apk" "$STAGE/apk/华为VR服务-12.0.0.302.apk"
else
    cp -f "$ROOT/原包/com.huawei.vrservice.apk" "$STAGE/apk/华为VR服务-12.0.0.302.apk"
fi
cp -f "$OUT/compat-sbs-panel-fix-$VERSION.dex" "$STAGE/apk/compat-sbs-panel-fix.dex"

# ===== 主 VR 入口：Monado CV10 OpenXR runtime + Khronos Broker =====
# 优先级：① 真6DoF完整版（识别修复 + 9个原厂kit资产含hand-config.bin）
#        ② 6DoF 识别修复版（仅 patch）③ 普通源码编译版 rc.9
#        ④ fetch-openxr-runtime.sh 下载的上游 rc.8 preview 回退。
# 6DoF 修复版去掉了 android_prober 里 6DoF 手柄创建对头显 position_tracking 的
# 错误依赖（消除启动竞态），见 monado-cv10-srcbuild/6DOF-STATUS.md。
FULL_RT="$ROOT/monado-cv10-srcbuild/Monado-CV10-6dof-full-arm64-v8a.apk"
SIXDOF_RT="$ROOT/monado-cv10-srcbuild/Monado-CV10-6dof-fix-arm64-v8a.apk"
BUILT_RT="$ROOT/monado-cv10-srcbuild/Monado-CV10-src-built-arm64-v8a.apk"
PREBUILT_RT="$REL/assets/Monado-CV10-0.1.4-rc.8-arm64-v8a.apk"
BROKER="$REL/assets/Khronos-OpenXR-Runtime-Broker-1.0.0.apk"

if [ -f "$FULL_RT" ]; then
    cp -f "$FULL_RT" "$STAGE/openxr-runtime/Monado-CV10-arm64-v8a.apk"
    sha256sum "$FULL_RT" | awk '{print $1"  Monado-CV10-arm64-v8a.apk"}' \
        > "$STAGE/openxr-runtime/Monado-CV10-SHA256SUMS"
    echo "  主 VR 入口 = 真6DoF完整版 Monado CV10 (识别修复 + 全套kit资产)"
elif [ -f "$SIXDOF_RT" ]; then
    cp -f "$SIXDOF_RT" "$STAGE/openxr-runtime/Monado-CV10-arm64-v8a.apk"
    # 只取 sha256sum 第一列（哈希），拼上包内目标文件名；勿用 sed s|.*/|（贪婪匹配会吃掉哈希）
    sha256sum "$SIXDOF_RT" | awk '{print $1"  Monado-CV10-arm64-v8a.apk"}' \
        > "$STAGE/openxr-runtime/Monado-CV10-SHA256SUMS"
    echo "  主 VR 入口 = 6DoF 识别修复版 Monado CV10 (rc.9 + 6dof patch)"
elif [ -f "$BUILT_RT" ]; then
    cp -f "$BUILT_RT" "$STAGE/openxr-runtime/Monado-CV10-arm64-v8a.apk"
    cp -f "$ROOT/monado-cv10-srcbuild/SHA256SUMS" "$STAGE/openxr-runtime/Monado-CV10-SHA256SUMS" 2>/dev/null || true
    echo "  主 VR 入口 = 源码编译版 Monado CV10 (rc.9)"
elif [ -f "$PREBUILT_RT" ]; then
    cp -f "$PREBUILT_RT" "$STAGE/openxr-runtime/Monado-CV10-arm64-v8a.apk"
    echo "  主 VR 入口 = 上游 rc.8 preview 版 Monado CV10"
fi

if [ -f "$BROKER" ]; then
    cp -f "$BROKER" "$STAGE/openxr-runtime/Khronos-OpenXR-Runtime-Broker-1.0.0.apk"
fi

if [ -f "$STAGE/openxr-runtime/Monado-CV10-arm64-v8a.apk" ] \
   && [ -f "$STAGE/openxr-runtime/Khronos-OpenXR-Runtime-Broker-1.0.0.apk" ]; then
    # Broker 哈希（上游固定包）+ runtime 哈希（本次实际入包的 APK，见上一步）
    grep -E 'Broker-1.0.0.apk' "$REL/assets/SHA256SUMS" \
        > "$STAGE/openxr-runtime/SHA256SUMS" 2>/dev/null || true
    cat "$STAGE/openxr-runtime/Monado-CV10-SHA256SUMS" \
        >> "$STAGE/openxr-runtime/SHA256SUMS" 2>/dev/null || true
    cat > "$STAGE/openxr-runtime/来源.txt" <<'EOF'
Monado CV10 OpenXR runtime —— 本方案的唯一 VR 入口
（原 com.hvr.shell 自定义 app 是失败实验品，已删除，由本 runtime 替代）

运行时: Monado CV10 (arm64-v8a)，优先源码编译版 rc.9 / org.cv10.monado.out_of_process
来源: https://github.com/RayforLoy/Monado_CV10
许可证: GPL-3.0（上游 Monado，基于 ce2b721）
用途: 向 OpenXR 应用暴露 HMD 与 controller（CF20 / 手机触控板 / 6DoF Kit）
Broker: org.khronos.openxr.runtime_broker（Khronos 官方，Apache-2.0）
校验: sha256sum -c SHA256SUMS（若两个 APK 都有上游校验行）
安装: 先装 Broker，再装 runtime，在 Broker 里勾选 Monado CV10。
验证: 用 hello_xr 确认 controller 与 6DoF Kit 识别，见 OPENXR-验证指南.md。
EOF
    echo "  OpenXR runtime + Broker 已入包（主 VR 入口）"
else
    echo "  [FATAL] 缺 Monado runtime 或 Broker：运行 release/fetch-openxr-runtime.sh，或放入 monado-cv10-srcbuild/ 编译版"
    exit 1
fi

# native 库（备查 / 手动导入回退路径）
cp -f "$ROOT"/native/arm64-v8a/*.so "$STAGE/native/arm64-v8a/" 2>/dev/null || true

# 模块：KSU/Magisk hwvr_compat（用已验证的 zip；缺则从源码现打）
if [ -f "$ROOT/build/hwvr_compat.zip" ]; then
    cp -f "$ROOT/build/hwvr_compat.zip" "$STAGE/modules/hwvr_compat.zip"
elif [ -d "$ROOT/ksu/hwvr_compat" ]; then
    (cd "$ROOT/ksu" && zip -q -r "$STAGE/modules/hwvr_compat.zip" hwvr_compat)
fi
# 一加 7T VR 桌面自启动模块
if [ -d "$ROOT/17t/modules/vrglass-autostart-new" ]; then
    (cd "$ROOT/17t/modules" && zip -q -r "$STAGE/modules/vrglass-autostart.zip" vrglass-autostart-new)
fi

# 工具脚本（面向用户的一键安装 + 诊断工具）
cp -f "$REL/install.sh"             "$STAGE/一键安装.sh" 2>/dev/null || true
cp -f "$REL/启动VR桌面.sh"           "$STAGE/启动VR桌面.sh" 2>/dev/null || true
for t in \
    "$ROOT/17t/tools/_patch/start_vr_desktop.sh" \
    "$ROOT/fix/tools/vr-display-check.sh" \
    "$ROOT/fix/tools/vr-desktop-view-check.sh" \
    "$ROOT/fix/tools/vr-input-check.sh" \
    "$ROOT/fix/tools/vr-mode-capability-check.sh" \
    "$ROOT/fix/tools/vr-overlay-mode.sh" \
    "$ROOT/fix/tools/verify-slam-builtin.sh" \
    "$ROOT/fix/tools/grant-vr-perms.sh" \
    "$ROOT/fix/tools/hwvr1-check.sh" \
    "$ROOT/fix/light-on.sh" \
    "$ROOT/fix/ttyusb-compat.sh"; do
    [ -f "$t" ] && cp -f "$t" "$STAGE/tools/$(basename "$t")"
done
chmod +x "$STAGE"/*.sh "$STAGE/tools"/*.sh 2>/dev/null || true

# 文档
for d in \
    "$ROOT/docs/SBS-VERIFY.md" \
    "$ROOT/docs/VR桌面-保帧落地-Monado三板斧.md" \
    "$ROOT/docs/6DoF-识别修复-Monado方案.md" \
    "$ROOT/docs/6DoF-SLAM库内置方案.md" \
    "$ROOT/docs/输入链状态核查-2026-11-29.md" \
    "$ROOT/docs/VR-Mode-高通落地路径.md" \
    "$ROOT/docs/Monado-CV10-仓库分析.md"; do
    [ -f "$d" ] && cp -f "$d" "$STAGE/docs/$(basename "$d")"
done

# 手册与版本说明
cp -f "$REL/INSTALL.md"          "$STAGE/INSTALL.md"
cp -f "$REL/README.md"           "$STAGE/README.md"
cp -f "$REL/RELEASE-NOTES.md"    "$STAGE/RELEASE-NOTES.md"
cp -f "$REL/OPENXR-验证指南.md"  "$STAGE/OPENXR-验证指南.md"
cp -f "$REL/原包说明.txt"         "$STAGE/原包说明/说明.txt"

# ---------------------------------------------------------------------------
# 校验和 + 打包
# ---------------------------------------------------------------------------
step "生成 SHA256SUMS"
(cd "$STAGE" && find . -type f ! -name SHA256SUMS -print0 \
    | sort -z | xargs -0 sha256sum > SHA256SUMS)
sha256sum "$STAGE/SHA256SUMS" >/dev/null

step "打包 tar.gz / zip"
TAR="$OUT/$PKGDIR.tar.gz"
(cd "$OUT" && tar czf "$PKGDIR.tar.gz" "$PKGDIR")
if command -v zip >/dev/null 2>&1; then
    (cd "$OUT" && zip -q -r "$PKGDIR.zip" "$PKGDIR")
    ZIP="$OUT/$PKGDIR.zip"
fi

echo
echo "==================== 发布包完成 ===================="
ls -lh "$TAR" ${ZIP:-}
echo "目录: $STAGE"
sha256sum "$TAR" ${ZIP:-}
