#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""服务端设备列表注入：让 hvrsdkserverapp 的 getCurrentDevices() 返回头显 + 左右手柄。

这是「华为 Unity 桌面手柄识别不到」的最后一公里补丁。

根因（2026-11-30 从原包 com.huawei.hvrsdkserverapp.apk 解码确认）：
  手柄数据进 VR SDK 的服务端链路：
    VrInteractiveDeviceManager.getCurrentDevices()  (launcherx/hvrframework 侧)
      -> ArvrRuntimeInternalInterface.getCurrentDevices()  (AIDL)
      -> service.d.getCurrentDevices() -> service.f.getCurrentDevices()
      -> ArvrRuntimeModuleManager.getCurrentDevices()  返回字段 a:List<DeviceInfo>
  字段 a 由 ArvrRuntimeModuleManager.i() 生成，三个设备（USB HELMET / 左 / 右
  VISUAL CONTROLLER）的 deviceState 完全由字段 u:[Z 的 u[0]/u[1]/u[2] 决定。
  u[] 由 native 层 initModuleManagerNative() 之后的硬件事件（华为 EMUI 的
  USB/HID 设备回调）经 setDeviceStatus(IZ) 置位——高通通用安卓没有这个
  native 事件源，u[] 恒为 false，于是三个设备 state 恒为 0，Unity 侧
  ThirdPartyController.getValidIndices() 拿不到有效控制器，报
  "Right controller is not available"。

补丁：在 i() 里新建 ArrayList 之后，强制 u[0]=u[1]=u[2]=true。
  这样三个 DeviceInfo 的 deviceState 都为 1（连接态），deviceType/degressOfFreedom
  沿用原值（手柄 type=1、6DoF 字段=6，与实际 CF20 3DoF 有出入但 Unity 只按
  state 判定有效性，见 11-26 文档；如需 3DoF 可另行把 6 改成 3）。

配套补丁（同一条链，缺一不可，见 README）：
  - fix_device_list_gate.py  : vrframework 侧打开 mStatus/hw6DofHeader 门槛
  - fix_bind_runtime_service.py : VrFramework.init 里绑定 ArvrRuntimeService
  - 本脚本                    : hvrsdkserverapp 侧注入真实设备列表

用法：
  python3 force_device_list.py <原包hvrsdkserverapp.apk> <输出 APK>

产物：同目录 <输出>.sha256；不改动原包，不上传任何设备数据。
"""

import io
import os
import sys
import shutil
import tempfile
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
BAKSMALI = ROOT / "tools" / "baksmali-fat.jar"
SMALI = ROOT / "tools" / "smali-fat.jar"
JAVA = os.environ.get("JAVA_BIN", "java")
APKSIGNER = os.environ.get(
    "APKSIGNER",
    "/root/.codebuddy/artifact/2f8a7d30-9c21-4f0b-1d80-2501fa2e8000/"
    "android-sdk/build-tools/36.0.0/apksigner",
)
ZIPALIGN = os.environ.get(
    "ZIPALIGN",
    "/root/.codebuddy/artifact/2f8a7d30-9c21-4f0b-1d80-2501fa2e8000/"
    "android-sdk/build-tools/36.0.0/zipalign",
)

CLASS = "com/huawei/hvrsdkserverapp/module/ArvrRuntimeModuleManager.smali"
# 锚点：i() 里新建 ArrayList 并赋给字段 a 之后的那一行（全文件唯一）
ANCHOR = (
    "    iput-object v0, p0, Lcom/huawei/hvrsdkserverapp/module/"
    "ArvrRuntimeModuleManager;->a:Ljava/util/List;\n"
)
# 在 u[] 三个元素上强制写 true。v1 此时恒为 1（i() 开头 const/4 v1,0x1），
# v3/v4 是 i() 未使用的寄存器（registers=8，v0-v7）。
INJECT = """    iput-object v0, p0, Lcom/huawei/hvrsdkserverapp/module/ArvrRuntimeModuleManager;->a:Ljava/util/List;

    # ---- force device list: u[0]=u[1]=u[2]=true (no native HAL on QCOM) ----
    iget-object v3, p0, Lcom/huawei/hvrsdkserverapp/module/ArvrRuntimeModuleManager;->u:[Z
    const/4 v4, 0x1
    aput-boolean v4, v3, v2
    aput-boolean v4, v3, v1
    const/4 v3, 0x2
    aput-boolean v4, v3, v3
    # ---- end force device list ----
"""


def run(cmd, **kw):
    r = subprocess.run(cmd, shell=True, capture_output=True, text=True, **kw)
    if r.returncode != 0:
        raise RuntimeError(
            "cmd failed: %s\nstdout=%s\nstderr=%s" % (cmd, r.stdout, r.stderr)
        )
    return r


def main():
    if len(sys.argv) != 3:
        print(__doc__)
        sys.exit(2)
    src = Path(sys.argv[1]).resolve()
    dst = Path(sys.argv[2]).resolve()
    for f in (BAKSMALI, SMALI, Path(APKSIGNER), Path(ZIPALIGN)):
        if not Path(f).exists():
            raise SystemExit("缺少工具: %s（可用环境变量指定）" % f)
    if not src.exists():
        raise SystemExit("找不到输入 APK: %s" % src)

    work = Path(tempfile.mkdtemp(prefix="devlist_"))
    dexdir = work / "dex"
    smali = work / "smali"
    dexdir.mkdir()
    print("[1/6] 从 APK 提取 classes*.dex")
    run('unzip -o -q "%s" "classes*.dex" -d "%s"' % (src, dexdir))
    dexes = sorted(dexdir.glob("classes*.dex"))
    if not dexes:
        raise SystemExit("APK 内无 classes*.dex")

    target_dex = None
    for d in dexes:
        outdir = smali / d.stem
        run('"%s" -jar "%s" d "%s" -o "%s"' % (JAVA, BAKSMALI, d, outdir))
        if (outdir / CLASS).exists():
            target_dex = d
            break
    if target_dex is None:
        raise SystemExit("未找到类 %s" % CLASS)
    print("  目标 dex: %s" % target_dex.name)

    smalifile = smali / target_dex.stem / CLASS
    text = io.open(smalifile, encoding="utf-8").read()
    # 只在 i() 方法体内替换：定位 i() 方法块
    ms = text.index(".method private i()V")
    me = text.index(".end method", ms)
    block = text[ms:me]
    if "force device list" in block:
        raise SystemExit("已打过补丁（检测到 force device list 标记）")
    if block.count(ANCHOR) < 1:
        raise SystemExit("锚点不在 i() 方法体内")
    # 只替换 i() 块里第一处锚点
    newblock = block.replace(ANCHOR, INJECT, 1)
    if newblock == block:
        raise SystemExit("REPLACE_FAILED")
    text = text[:ms] + newblock + text[me:]
    io.open(smalifile, "w", encoding="utf-8", newline="\n").write(text)
    print("[2/6] smali 注入完成")

    print("[3/6] smali 重编译为 dex")
    newdex = work / (target_dex.stem + ".new.dex")
    run('"%s" -jar "%s" assemble "%s" -o "%s"'
        % (JAVA, SMALI, smali / target_dex.stem, newdex))

    print("[4/6] 替换 dex 进 APK（保持其余条目原样）")
    workapk = work / "repacked.apk"
    import zipfile
    dex_entry = target_dex.name  # classes.dex
    with zipfile.ZipFile(src, "r") as zin, \
         zipfile.ZipFile(workapk, "w", zipfile.ZIP_DEFLATED) as zout:
        for item in zin.infolist():
            data = zin.read(item.filename)
            if item.filename == dex_entry:
                data = newdex.read_bytes()
                print("  替换条目: %s (%d -> %d B)"
                      % (dex_entry, item.file_size, len(data)))
            zout.writestr(item, data)

    print("[5/6] zipalign + v2 重签（复用统一调试签名）")
    aligned = work / "aligned.apk"
    run('"%s" -f 4 "%s" "%s"' % (ZIPALIGN, workapk, aligned))
    keystore = os.environ.get(
        "KEYSTORE", str(ROOT / "signing" / "hvr-compat-debug.jks")
    )
    keypass = os.environ.get("KEYPASS", "android")
    storepass = os.environ.get("STOREPASS", "android")
    alias = os.environ.get("KEYALIAS", "hvrcompat")
    if not Path(keystore).exists():
        raise SystemExit(
            "缺少签名 keystore: %s（设 KEYSTORE 环境变量，或用 fix/ 生成的统一调试签名）"
            % keystore
        )
    dst.parent.mkdir(parents=True, exist_ok=True)
    run('"%s" sign --v2-signing-enabled true --v1-signing-enabled false '
        '--ks "%s" --ks-key-alias "%s" --ks-pass pass:%s --key-pass pass:%s '
        '--out "%s" "%s"' % (APKSIGNER, keystore, alias, storepass, keypass, dst, aligned))

    print("[6/6] 校验")
    r = run('"%s" verify --verbose "%s"' % (APKSIGNER, dst))
    import hashlib
    digest = hashlib.sha256(dst.read_bytes()).hexdigest()
    Path(str(dst) + ".sha256").write_text(
        "%s  %s\n" % (digest, dst.name), encoding="utf-8"
    )
    print("\n完成: %s (%d B)" % (dst, dst.stat().st_size))
    print("SHA256: %s" % digest)
    print("\n" + r.stdout)


if __name__ == "__main__":
    main()
