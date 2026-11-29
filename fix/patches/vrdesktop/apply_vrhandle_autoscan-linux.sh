#!/bin/sh
# =============================================================================
# 华为 VR 手柄「开机自动 BLE 扫描 + 自动连接」补丁 —— Linux 离线重建版
#
#   sh fix/patches/vrdesktop/apply_vrhandle_autoscan-linux.sh [输出目录]
#
# 与 apply_vrhandle_allfix.sh 等价，但：
#   - 不依赖真机 adb（直接从仓库 原包/com.huawei.vrhandle.apk 打补丁）
#   - 不依赖 Windows/MSYS 盘符路径（纯 Linux 工具链）
#   - 一条命令产出签名补丁 APK + SHA256SUMS + README
#
# 依赖：JDK17（baksmali/smali/apksigner）、python3、unzip/zip、
#       tools/{baksmali-fat.jar,smali-fat.jar,apktool_2.10.0.jar}、
#       signing/hvr-compat-debug.jks、Android build-tools 的 zipalign/apksigner.jar
# 可用环境变量覆盖：JAVA / BUILD_TOOLS / ANDROID_JAR / BASE_APK / OUT
#
# 修复内容与真机版一致（详见同目录 apply_vrhandle_allfix.sh 头部注释）：
#   注入 AutoScanCompat（Service 两处 kick + 设备发现回调）、后台定位权限、
#   ActionBarEx/BuildEx 桩类，绕开华为 Nearby 依赖。
# =============================================================================
set -eu

ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
PATCHDIR="$ROOT/fix/patches/vrdesktop"
OUT="${OUT:-$ROOT/build/tmp/vrhandle-linux}"
BASE_APK="${BASE_APK:-$ROOT/原包/com.huawei.vrhandle.apk}"
KEYSTORE="$ROOT/signing/hvr-compat-debug.jks"

# --- 工具定位 ---
JAVA="${JAVA:-/usr/lib/jvm/java-17-openjdk-amd64/bin/java}"
[ -x "$JAVA" ] || JAVA=$(command -v java)
[ -n "$JAVA" ] || { echo "[FATAL] 找不到 java"; exit 1; }

BUILD_TOOLS="${BUILD_TOOLS:-$ROOT/../android-sdk/build-tools/36.0.0}"
# 常见位置兜底
if [ ! -x "$BUILD_TOOLS/zipalign" ]; then
    for c in /root/.codebuddy/artifact/*/android-sdk/build-tools/36.0.0 "$HOME/Android/Sdk/build-tools/36.0.0"; do
        [ -x "$c/zipalign" ] && BUILD_TOOLS="$c" && break
    done
fi
[ -x "$BUILD_TOOLS/zipalign" ] || { echo "[FATAL] 找不到 zipalign（设 BUILD_TOOLS）"; exit 1; }
[ -f "$BUILD_TOOLS/lib/apksigner.jar" ] || { echo "[FATAL] 找不到 apksigner.jar"; exit 1; }

BAK="$ROOT/tools/baksmali-fat.jar"; SMA="$ROOT/tools/smali-fat.jar"; APKTOOL="$ROOT/tools/apktool_2.10.0.jar"
for j in "$BAK" "$SMA" "$APKTOOL"; do [ -f "$j" ] || { echo "[FATAL] 缺少 $j"; exit 1; }; done
[ -f "$KEYSTORE" ] || { echo "[FATAL] 缺少签名密钥 $KEYSTORE"; exit 1; }
[ -f "$BASE_APK" ] || { echo "[FATAL] 缺少原包 $BASE_APK"; exit 1; }
for f in inject_autoscan.py replace_dex.py patch_manifest_bgloc.py replace_manifest.py AutoScanCompat.smali; do
    [ -f "$PATCHDIR/$f" ] || { echo "[FATAL] 缺少补丁脚本 $f"; exit 1; }
done

# apktool framework（首次需装一次）
FW="$ROOT/tools/framework"
for fw in framework-res.apk 1.apk 2.apk; do
    [ -f "$FW/$fw" ] && "$JAVA" -jar "$APKTOOL" if "$FW/$fw" >/dev/null 2>&1 || true
done

rm -rf "$OUT"; mkdir -p "$OUT/smali"
step() { echo; echo "===== $* ====="; }

step "1/7 提取原包 dex"
python3 - "$BASE_APK" "$OUT" <<'PY'
import sys, zipfile
from pathlib import Path
apk, out = sys.argv[1], Path(sys.argv[2])
with zipfile.ZipFile(apk) as z:
    dexes = [n for n in z.namelist() if n.endswith('.dex')]
    for n in dexes:
        (out / n).write_bytes(z.read(n))
        print(' ', n, len(z.read(n)))
    if len(dexes) != 1:
        raise SystemExit('[FATAL] 预期单 dex，实际 %d' % len(dexes))
PY

step "2/7 baksmali 反编译"
"$JAVA" -jar "$BAK" d "$OUT/classes.dex" -o "$OUT/smali/classes.dex" >/dev/null 2>&1
SM="$OUT/smali/classes.dex"
[ -f "$SM/com/huawei/vrhandle/service/VRHandleService.smali" ] || { echo "[FATAL] 找不到 VRHandleService.smali"; exit 1; }

step "3/7 注入 AutoScanCompat + kick + 桩类"
python3 "$PATCHDIR/inject_autoscan.py" "$SM" "$PATCHDIR/AutoScanCompat.smali"
mkdir -p "$SM/com/huawei/android/app" "$SM/com/huawei/android/os"
cp -f "$PATCHDIR/stubs/com/huawei/android/app/ActionBarEx.smali" "$SM/com/huawei/android/app/" 2>/dev/null || true
[ -f "$PATCHDIR/stubs/com/huawei/android/os/BuildEx.smali" ] && cp -f "$PATCHDIR/stubs/com/huawei/android/os/BuildEx.smali" "$SM/com/huawei/android/os/BuildEx.smali"
if [ -f "$PATCHDIR/stubs/com/huawei/android/os/BuildEx\$VERSION.smali" ]; then
  python3 - "$PATCHDIR/stubs/com/huawei/android/os/BuildEx\$VERSION.smali" "$SM/com/huawei/android/os/BuildEx\$VERSION.smali" <<'PY'
import sys, re
src=open(sys.argv[1],encoding='utf-8').read()
out=re.sub(r'(\.method private static readEmuiSdkInt\(\)I\n    \.registers \d+\n).*?(\n    return v0\n\.end method)',r'\1\n    const/4 v0, 0x0\n\2',src,count=1,flags=re.S)
open(sys.argv[2],'w',encoding='utf-8').write(out)
assert 'readEmuiSdkInt' in out and 'const/4 v0, 0x0' in out
PY
fi

step "4/7 smali 回编译 dex"
"$JAVA" -jar "$SMA" a "$SM" -o "$OUT/classes.dex.new" >/dev/null 2>&1
[ -f "$OUT/classes.dex.new" ] || { echo "[FATAL] smali 回编译失败"; exit 1; }

step "5/7 替换 dex"
python3 "$PATCHDIR/replace_dex.py" "$BASE_APK" classes.dex "$OUT/classes.dex.new" "$OUT/unsigned.apk"

step "6/7 Manifest 后台定位权限"
rm -rf "$OUT/mnf"
"$JAVA" -jar "$APKTOOL" d -f -s -o "$OUT/mnf" "$BASE_APK" >/dev/null 2>&1
python3 "$PATCHDIR/patch_manifest_bgloc.py" "$OUT/mnf"
"$JAVA" -jar "$APKTOOL" b "$OUT/mnf" -o "$OUT/mnf/built.apk" >/dev/null 2>&1
unzip -p "$OUT/mnf/built.apk" AndroidManifest.xml > "$OUT/manifest.axml"
python3 "$PATCHDIR/replace_manifest.py" "$OUT/unsigned.apk" "$OUT/manifest.axml" "$OUT/unsigned2.apk"

step "7/7 zipalign + 签名 + 校验"
"$BUILD_TOOLS/zipalign" -p -f 4 "$OUT/unsigned2.apk" "$OUT/aligned.apk"
FINAL="$OUT/com.huawei.vrhandle-autoscan.apk"
"$JAVA" -jar "$BUILD_TOOLS/lib/apksigner.jar" sign \
    --ks "$KEYSTORE" --ks-pass pass:android --key-pass pass:android \
    --v1-signing-enabled true --v2-signing-enabled true --out "$FINAL" "$OUT/aligned.apk"
"$JAVA" -jar "$BUILD_TOOLS/lib/apksigner.jar" verify --verbose "$FINAL" 2>&1 | grep -iE 'Verifies|v2 scheme' | head -3
(cd "$OUT" && sha256sum "$(basename "$FINAL")" > SHA256SUMS)
cp -f "$ROOT/fix/patches/vrdesktop/VRHANDLE-AUTOSCAN-README.md" "$OUT/README.md" 2>/dev/null || true

echo
echo "[完成] $FINAL"
echo "  $(cat "$OUT/SHA256SUMS")"
echo "[验收] 真机上按 README 补权限并触发扫描，看 AutoScanCompat / mDeviceInfoList size"
