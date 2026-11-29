#!/bin/sh
# build-slam-bridge.sh —— 用 NDK 交叉编译 CV10 SLAM 的 JNI 桥（libcv10-kit-slam.so）
#
# 这个桥按 Monado 验证过的 ABI dlopen 原厂 libarvr_slam.so 并调用 GetSlamInterface()。
# 产物输出到 native/arm64-v8a/，随后由 build-app.sh 一并打进 APK。
#
# 依赖环境变量：
#   NDK         NDK 根目录（含 toolchains/llvm/prebuilt/*/bin）
#   ANDROID_API 目标 API（默认 26，需 >= 21）
set -e

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
NDK="${NDK:?需要 NDK 根目录}"
ANDROID_API="${ANDROID_API:-26}"

# 找 NDK 的 clang++（r25+ 提供按 ABI/API 命名的 wrapper，最稳）
BIN=""
for host in linux-x86_64 darwin-x86_64 windows-x86_64; do
    [ -d "$NDK/toolchains/llvm/prebuilt/$host/bin" ] && BIN="$NDK/toolchains/llvm/prebuilt/$host/bin" && break
done
[ -n "$BIN" ] || { echo "[FATAL] 在 $NDK 下找不到 toolchains/llvm/prebuilt/*/bin" >&2; exit 1; }
# 优先用目标 wrapper（已带 --target 与 sysroot），避免通用 clang++ 符号链接问题。
CLANGXX=""
for api in "$ANDROID_API" 26 24 21; do
    candidate="$BIN/aarch64-linux-android${api}-clang++"
    if [ -f "$candidate" ] && grep -q "clang" "$candidate" 2>/dev/null; then CLANGXX="$candidate"; break; fi
done
if [ -z "$CLANGXX" ]; then
    # 回退：通用 clang++ + 显式 --target
    CLANGXX="$BIN/clang++"
fi
[ -f "$CLANGXX" ] || { echo "[FATAL] 在 $BIN 下找不到 clang++" >&2; exit 1; }

SRC="$ROOT/shell/jni/cv10_kit_slam.cpp"
OUT_DIR="$ROOT/native/arm64-v8a"
OUT="$OUT_DIR/libcv10-kit-slam.so"
[ -f "$SRC" ] || { echo "[FATAL] 缺少桥源码 $SRC" >&2; exit 1; }
mkdir -p "$OUT_DIR"

echo "==> 编译 JNI 桥: $SRC"
echo "    clang++ : $CLANGXX"
echo "    目标    : aarch64-linux-android$ANDROID_API"
"$CLANGXX" \
    --target="aarch64-linux-android$ANDROID_API" \
    -std=c++17 -O2 -fPIC -shared \
    -Wall -Wextra \
    -I"$NDK/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/include" \
    "$SRC" \
    -ldl -llog -lc++ \
    -o "$OUT"

[ -f "$OUT" ] || { echo "[FATAL] 未产出 $OUT" >&2; exit 1; }
echo "==> 产物: $OUT ($(wc -c < "$OUT") bytes)"
file "$OUT" 2>/dev/null || true

echo "==> 导出符号确认"
"$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-nm" -D "$OUT" 2>/dev/null \
    | grep -E "Java_org_freedesktop|T GetSlam" | head -10 || true
echo "OK"
