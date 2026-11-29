#!/bin/sh
# =============================================================================
# fetch-openxr-runtime.sh —— 下载并校验 Monado CV10 OpenXR runtime + Khronos Broker
#
# 这两个 APK 是从上游原样分发的已签名二进制（不进 git，产物走 Release）：
#   - Monado-CV10-0.1.4-rc.8-arm64-v8a.apk  (GPL-3.0)
#   - Khronos-OpenXR-Runtime-Broker-1.0.0.apk (Apache-2.0)
# 下载后按上游 SHA256SUMS 校验，失败即以非 0 退出，避免把坏包打进发布件。
#
# 用法：
#   sh release/fetch-openxr-runtime.sh
#   MIRROR=https://gh.dpik.top sh release/fetch-openxr-runtime.sh  # 网络受限时用镜像
# =============================================================================
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
ASSETS="$HERE/assets"
mkdir -p "$ASSETS"
cd "$ASSETS"

TAG="v0.1.4-rc.8"
BASE="https://github.com/RayforLoy/Monado_CV10/releases/download/$TAG"
# 镜像前缀：直接拼在 github.com URL 前（ gh.dpik.top 等代理支持此形式 ）
PREFIX="${MIRROR:-}"

fetch() {
    url="$BASE/$1"
    [ -n "$PREFIX" ] && url="$PREFIX/$url"
    echo "下载 $1 ..."
    curl -fsSL --retry 3 --retry-delay 2 --max-time 480 "$url" -o "$1" \
        || { echo "[FATAL] 下载失败: $1" >&2; return 1; }
    echo "  size=$(wc -c < "$1") bytes"
}

# 上游 SHA256SUMS 含 3 个文件，我们只需其中两个 APK
fetch "SHA256SUMS"
fetch "Monado-CV10-0.1.4-rc.8-arm64-v8a.apk"
fetch "Khronos-OpenXR-Runtime-Broker-1.0.0.apk"

echo "校验上游 SHA256SUMS ..."
grep -E 'Broker-1.0.0.apk|arm64-v8a.apk' SHA256SUMS > /tmp/hvr-apks.sha256
( cd "$ASSETS" && sha256sum -c /tmp/hvr-apks.sha256 )
echo "OK: runtime 与 Broker 校验通过，可用于 build-release.sh"
