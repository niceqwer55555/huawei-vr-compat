#!/usr/bin/env bash
# 从源码编译 Monado CV10 OpenXR runtime（供 CI 与本地复用）
#
# 流程：clone 上游固定 commit → apply 本仓库维护的 6DoF 识别修复 patch
#       → 注入全套原厂 kit 资产（含 hand-config.bin，打通真 6DoF）
#       → gradle 编译 → zipalign + v2/v3 签名 → 输出 APK
#
# kit 资产来自 native/cv10-kit-sdk/（9 个原厂文件，从官方 rc.9 full 版提取，
# hand-config.bin SHA256=75de7b93... 已与源码硬编码校验值逐字节核对）。
# KIT_ASSETS 指向「包含 cv10-kit-sdk/ 子目录」的父目录（默认 $ROOT/native），
# 与 build.gradle 的 -Pcv10KitSdkAssets 约定一致。设为 none 则编译通用版。
#
# 依赖环境变量（CI 会提供，本地可覆盖）：
#   ANDROID_HOME    Android SDK 根目录
#   NDK              NDK 路径（默认 $ANDROID_HOME/ndk/26.3.11579264）
#   BUILD_TOOLS      build-tools 路径（默认 $ANDROID_HOME/build-tools/34.0.0）
#   JAVA_HOME        JDK 17
#   KEYSTORE         签名 keystore（默认仓库 signing/hvr-compat-debug.jks）
#   OUT_APK          输出 APK 路径
#   MONADO_COMMIT    上游 commit（默认 0f2ac0d...，即 rc.9）
#   MONADO_REPO      上游仓库（默认 RayforLoy/Monado_CV10）
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
PATCH="$SCRIPT_DIR/6dof-recognition-fix.patch"

MONADO_COMMIT="${MONADO_COMMIT:-0f2ac0d0cecf8dfddef0fbcff6dfcda79ffd6a69}"
MONADO_REPO="${MONADO_REPO:-https://github.com/RayforLoy/Monado_CV10.git}"
ANDROID_HOME="${ANDROID_HOME:-/usr/local/lib/android/sdk}"
NDK="${NDK:-$ANDROID_HOME/ndk/26.3.11579264}"
BUILD_TOOLS="${BUILD_TOOLS:-$ANDROID_HOME/build-tools/34.0.0}"
KEYSTORE="${KEYSTORE:-$ROOT/signing/hvr-compat-debug.jks}"
KIT_ASSETS="${KIT_ASSETS:-$ROOT/native}"
OUT_APK="${OUT_APK:-$SCRIPT_DIR/Monado-CV10-src-built-arm64-v8a.apk}"
KEYALIAS="${KEYALIAS:-hvrcompat}"
KEYPASS="${KEYPASS:-android}"
STOREPASS="${STOREPASS:-android}"

step() { echo "==> $*"; }
die()  { echo "[FATAL] $*" >&2; exit 1; }

[ -f "$PATCH" ] || die "缺少 patch: $PATCH"
command -v java >/dev/null || die "缺少 java"
command -v git >/dev/null || die "缺少 git"
[ -d "$NDK" ] || die "缺少 NDK: $NDK"
[ -f "$KEYSTORE" ] || die "缺少 keystore: $KEYSTORE"

WORK="${MONADO_WORK:-$(mktemp -d -t monado-build-XXXXXX)}"
step "工作目录: $WORK"

step "1/5 clone 上游源码（固定 commit $MONADO_COMMIT，浅克隆）"
git init -q "$WORK/monado"
cd "$WORK/monado"
git remote add origin "$MONADO_REPO"
# 浅 fetch 指定 commit；GitHub 允许按 SHA fetch（若失败则退回完整 clone）
if ! git fetch --depth 1 origin "$MONADO_COMMIT" 2>/dev/null; then
    echo "  按 SHA fetch 失败，改用完整 clone（较慢）"
    git fetch --unshallow origin 2>/dev/null || git fetch origin 2>/dev/null || true
    git fetch origin "$MONADO_COMMIT" || die "无法获取 commit $MONADO_COMMIT"
fi
git checkout -q FETCH_HEAD

step "2/5 apply 6DoF 识别修复 patch"
patch -p0 < "$PATCH" || die "patch 应用失败"
echo "  6DoF 识别修复已应用"

step "3/5 gradle 编译（arm64-v8a, outOfProcessRelease）"
export ANDROID_HOME ANDROID_SDK_ROOT="$ANDROID_HOME"
export PATH="$ANDROID_HOME/cmake/3.22.1/bin:$PATH"
chmod +x ./gradlew
# 注入 kit 资产（9 个原厂文件，含 hand-config.bin）——打通真 6DoF 手部平移
GRADLE_KIT_ARGS=""
if [ "$KIT_ASSETS" != "none" ]; then
    [ -f "$KIT_ASSETS/cv10-kit-sdk/hand-config.bin" ] \
        || die "kit 资产不完整: 缺 $KIT_ASSETS/cv10-kit-sdk/hand-config.bin"
    GRADLE_KIT_ARGS="-Pcv10KitSdkAssets=$KIT_ASSETS"
    echo "  已注入 kit 资产（含 hand-config.bin）: $KIT_ASSETS"
else
    echo "  KIT_ASSETS=none，编译不含 kit 的通用版"
fi
./gradlew --console=plain --no-daemon --max-workers=4 \
    -Pcv10Abi=arm64-v8a $GRADLE_KIT_ARGS \
    :src:xrt:targets:openxr_android:packageOutOfProcessRelease \
    || die "gradle 编译失败"

UNSIGNED="$(find src/xrt/targets/openxr_android/build/outputs/apk/outOfProcess/release -name '*-unsigned.apk' | head -1)"
[ -n "$UNSIGNED" ] || die "找不到未签名 APK"
echo "  未签名产物: $UNSIGNED ($(stat -c %s "$UNSIGNED") B)"

step "4/5 zipalign + v2/v3 签名"
ALIGNED="$WORK/aligned.apk"
"$BUILD_TOOLS/zipalign" -f -P 16 4 "$UNSIGNED" "$ALIGNED"
mkdir -p "$(dirname "$OUT_APK")"
"$BUILD_TOOLS/apksigner" sign \
    --v2-signing-enabled true --v3-signing-enabled true --v1-signing-enabled false \
    --ks "$KEYSTORE" --ks-key-alias "$KEYALIAS" \
    --ks-pass "pass:$STOREPASS" --key-pass "pass:$KEYPASS" \
    --out "$OUT_APK" "$ALIGNED"
"$BUILD_TOOLS/apksigner" verify --verbose "$OUT_APK"

step "5/5 校验 + SHA256"
echo "  产物: $OUT_APK ($(stat -c %s "$OUT_APK") B)"
sha256sum "$OUT_APK" | tee "$OUT_APK.sha256"
echo "完成。"
