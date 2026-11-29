#!/bin/sh
# build-app.sh —— shell 模块的 Linux 编译打包（GitHub Actions 与本地共用）
#
# 与 build/build-app.ps1 等价：aapt2 编资源 → javac → d8 → 注入 classes.dex
# → zipalign → apksigner 签名。只用平台 API，无第三方依赖。
#
# 依赖环境变量（CI 里由 workflow 注入）：
#   ANDROID_JAR   android.jar 路径
#   BUILD_TOOLS   含 aapt2/zipalign/apksigner/d8 的目录
#   JAVA_HOME     JDK（含 javac/java）
#   OUT_APK       产物路径（可选，默认 build/out/com.hvr.shell-<rev>.apk）
#   REVISION      版本标记（默认 r1）
set -e

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SOURCE="$ROOT/shell"
REVISION="${REVISION:-r1}"
ANDROID_JAR="${ANDROID_JAR:?需要 ANDROID_JAR}"
BUILD_TOOLS="${BUILD_TOOLS:?需要 BUILD_TOOLS}"
: "${JAVA_HOME:?需要 JAVA_HOME}"

AAPT2="$BUILD_TOOLS/aapt2"
ZIPALIGN="$BUILD_TOOLS/zipalign"
APKSIGNER="$BUILD_TOOLS/apksigner"
D8="$BUILD_TOOLS/d8"
JAVAC="$JAVA_HOME/bin/javac"
KEYSTORE="$ROOT/signing/hvr-compat-debug.jks"

for f in "$AAPT2" "$ZIPALIGN" "$APKSIGNER" "$D8" "$JAVAC" "$ANDROID_JAR" "$KEYSTORE"; do
    [ -e "$f" ] || { echo "[FATAL] 缺少 $f" >&2; exit 1; }
done

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$STAGE/gen" "$STAGE/classes" "$STAGE/dex"

echo "==> aapt2 编译资源"
"$AAPT2" compile --dir "$SOURCE/res" -o "$STAGE/res.zip"

echo "==> aapt2 链接（生成 R.java + 基线 APK）"
"$AAPT2" link -o "$STAGE/base.apk" -I "$ANDROID_JAR" \
    --manifest "$SOURCE/AndroidManifest.xml" -R "$STAGE/res.zip" \
    --java "$STAGE/gen" --auto-add-overlay

echo "==> javac"
find "$SOURCE/java" "$STAGE/gen" -name '*.java' > "$STAGE/sources.txt"
echo "    源文件数: $(wc -l < "$STAGE/sources.txt")"
"$JAVAC" -nowarn -encoding UTF-8 -source 8 -target 8 \
    -classpath "$ANDROID_JAR" -d "$STAGE/classes" @"$STAGE/sources.txt"
echo "    class 数: $(find "$STAGE/classes" -name '*.class' | wc -l)"

echo "==> d8"
find "$STAGE/classes" -name '*.class' > "$STAGE/classes.txt"
{
    echo "--lib"; echo "$ANDROID_JAR"
    echo "--min-api"; echo "26"
    echo "--output"; echo "$STAGE/dex"
    cat "$STAGE/classes.txt"
} > "$STAGE/d8-args.txt"
"$D8" @"$STAGE/d8-args.txt"
[ -f "$STAGE/dex/classes.dex" ] || { echo "[FATAL] d8 未产出 classes.dex" >&2; exit 1; }

echo "==> 注入 classes.dex"
cp "$STAGE/base.apk" "$STAGE/with-dex.apk"
(cd "$STAGE/dex" && zip -q "$STAGE/with-dex.apk" classes.dex)

echo "==> 注入内置 ARM64 native 库（SLAM 主库 + JNI 桥，免手动导入）"
NATIVE_DIR="$ROOT/native/arm64-v8a"
SO_COUNT=0
mkdir -p "$STAGE/lib/arm64-v8a"
if [ -d "$NATIVE_DIR" ]; then
    for so in "$NATIVE_DIR"/*.so; do
        [ -e "$so" ] || continue
        cp "$so" "$STAGE/lib/arm64-v8a/"
        SO_COUNT=$((SO_COUNT + 1))
    done
fi
if [ "$SO_COUNT" -gt 0 ]; then
    # -r 递归目录、-0 = store（不压缩），native so 必须页对齐加载；zipalign -p 4 会做 4K 页对齐。
    (cd "$STAGE" && zip -q -r -0 "$STAGE/with-dex.apk" lib)
fi
echo "    内置 so 数: $SO_COUNT"

echo "==> zipalign"
"$ZIPALIGN" -f -p 4 "$STAGE/with-dex.apk" "$STAGE/aligned.apk"

PACKAGE="$("$AAPT2" dump packagename "$STAGE/base.apk" | head -1 | tr -d '\r')"
[ -n "$PACKAGE" ] || { echo "[FATAL] 读不出包名" >&2; exit 1; }
OUT_APK="${OUT_APK:-$ROOT/build/out/$PACKAGE-$REVISION.apk}"
mkdir -p "$(dirname "$OUT_APK")"

echo "==> 签名 ($PACKAGE)"
"$APKSIGNER" sign --ks "$KEYSTORE" --ks-key-alias hvrcompat \
    --ks-pass pass:android --key-pass pass:android \
    --out "$OUT_APK" "$STAGE/aligned.apk"

echo "==> 验签"
"$APKSIGNER" verify "$OUT_APK"

echo "OK  $OUT_APK  ($(wc -c < "$OUT_APK") bytes)"
