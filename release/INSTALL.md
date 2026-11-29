# CV10 Monado OpenXR 方案 · SM8150 版 安装与使用手册

> 适用：一加 7T / SM8150 / Android 11，配华为 VR Glass（CV10）或 CV10 6DoF Kit。
> 版本：`v2.0.0-sm8150`　构建日期：2026-11-29
>
> **v2.0.0（架构变更）**：删除失败的自定义 app `com.hvr.shell`（源码与构建脚本一并移除），VR 入口统一切换为 **Monado CV10 OpenXR runtime**（源码编译版）+ Khronos Broker。手柄/6DoF Kit 由 OpenXR 应用（如 `hello_xr`）通过标准交互 profile 枚举，不再依赖私有渲染链路。

本手册**如实区分「代码/编译已完成」与「真机待验」**。所有需要眼镜、相机、ARM64 设备的步骤都明确标注，请勿把「打包编译成功」等同于「真机功能已通过」。

---

## 0. 这套东西是什么、能做什么

本方案的 **VR 入口是 Monado CV10 OpenXR runtime**：装上后用 Khronos Broker 选中它，`hello_xr` 等 OpenXR 应用即可枚举到 HMD + controller（CF20 / 手机触控板 / 6DoF Kit）。另有可选换芯增强路线用于恢复华为原生桌面。

| 路线 | 产物 | 是否要 root | 说明 |
|---|---|---|---|
| **A. Monado OpenXR（核心）** | `openxr-runtime/Monado-CV10-arm64-v8a.apk` + Khronos Broker | ❌ 不需要 | 标准 OpenXR 运行时，向应用暴露 HMD + controller |
| **B. 原生桌面 + 换芯增强（可选）** | 华为原包 + `compat-sbs-panel-fix.dex` + 模块 | ✅ 需要 KSU/Magisk/LSPosed | 恢复华为原生桌面/视频/投屏，真机链路未验收 |

> 原 `com.hvr.shell` 独立 app 是失败实验品，已删除，不再随包分发；其"VR 桌面/双目渲染/6DoF 取数"能力由 Monado OpenXR runtime + OpenXR 应用承担。完整验证见 **[OPENXR-验证指南.md](OPENXR-验证指南.md)**。

---

## 1. 前置条件

### 1.1 手机端
- 一加 7T（SM8150）或同平台机型，Android 11（建议 hotdogb 内核，已开启 DP Alt Mode / VR Mode）。
- 开发者选项 → **USB 调试**开启，首次连接点「允许」。
- 电脑装 [platform-tools](https://developer.android.com/tools/releases/platform-tools)（含 `adb`），并加入 PATH。
- 眼镜通过 **DP Alt Mode**（支持视频输出的 Type-C）接入手机；普通仅充电 Type-C 不行。

### 1.2 路线 B 额外需要
- KernelSU 或 Magisk（用于 `/dev/hwvr1` HID 重建模块）。
- LSPosed 框架（用于显示路由模块，可选）。
- 华为 VR 原包 6 个 + 华为 VR 服务 12（见 `原包说明/说明.txt`）。

---

## 2. 快速开始：路线 A（Monado OpenXR，5 分钟）

### 2.1 一键安装
在**电脑**上、发布包根目录执行：

```bash
sh 一键安装.sh                       # 单设备，装 Broker + Monado runtime
sh 一键安装.sh 192.168.1.5:5555      # 无线调试 / 多设备时指定
sh 一键安装.sh <serial> --with-service # 额外装华为 VR 服务 12（可选增强）
sh 一键安装.sh <serial> --all          # 全部：runtime + 服务 + 诊断工具
sh 一键安装.sh <serial> --uninstall    # 卸载 runtime/Broker 回退
```

脚本会自动：找 adb → 检测设备 → 装 Khronos Broker → 装 Monado CV10 runtime。装完后按下面 2.2 在 Broker 里选中运行时。

### 2.2 选中运行时并验证手柄
1. 打开 **Khronos OpenXR Runtime Broker** → Installed Runtimes → 勾选 **Monado CV10**。
2. 眼镜经 DP Alt Mode 的 Type-C 接入手机，弹出 USB 访问请求时点允许。
3. 手柄首次配对按系统提示允许蓝牙/附近设备权限。
4. 安装 Khronos `hello_xr`，在 Input 页确认 controller 出现、按键有响应。

完整步骤、三种输入源与 FAQ 见 **[OPENXR-验证指南.md](OPENXR-验证指南.md)**。

### 2.3 手动安装（不想跑脚本）
```bash
adb install -r -g openxr-runtime/Khronos-OpenXR-Runtime-Broker-1.0.0.apk
adb install -r -g openxr-runtime/Monado-CV10-arm64-v8a.apk
# 然后打开 Broker 勾选 Monado CV10
```

### 2.4 进入 VR
用 `hello_xr` 或 Monado 自带启动器进入 VR。显示几何由 Monado 管理（CV10 默认每眼 2240×2240，可在 Monado 设置里调整）。

---

## 3. 路线 B：原生桌面 + 换芯增强

> 这一节面向要恢复**华为原生 VR 桌面 / 视频 / 投屏**的用户。需要 root，步骤较多，请在了解风险后操作。

### 3.1 安装系统层模块
1. **KSU/Magisk 模块**（重建 `/dev/hwvr1`，按协议探测 HID 控制接口）：
   - Magisk → 模块 → 从本地安装 `modules/hwvr_compat.zip`，重启。
   - KernelSU 用户把 zip 内 `hwvr_compat/` 作为模块目录部署（或用 `ksud module install`）。
2. **一加 7T 自启动模块**（可选）：Magisk/KernelSU 安装 `modules/vrglass-autostart.zip`，实现插眼镜自动起桌面。
3. **LSPosed 显示路由模块**（可选）：安装后去 LSPosed 启用 `com.hvr.displayrouting`，勾选作用域（`android` + 华为 VR 包），重启相关进程。本发布包未预编译该模块 APK，源码在 `lsposed/hvr-display-routing/`，按仓库内 `lsposed/README.md` 编译。

### 3.2 安装华为原包 + 换芯 dex
1. 按 `原包说明/说明.txt` 备齐 6 个华为原包和华为 VR 服务 12。
2. 安装原包（同签名，用仓库内统一调试签名打包）：
   ```bash
   adb install -r 原包/com.huawei.hvrsdkserverapp.apk
   adb install -r 原包/com.huawei.vrlauncherx.apk
   adb install -r 原包/com.huawei.vrservice.apk
   adb install -r 原包/com.huawei.vrvirtualscreen.apk
   adb install -r 原包/com.huawei.vrhandle.apk
   adb install -r 原包/com.huawei.appmarket.vr.apk
   adb install -r apk/华为VR服务-12.0.0.302.apk
   ```
3. 换芯（注入 SBS 面板修复 dex，免重编整包）：
   ```bash
   # 仓库内提供工具（见 docs/SBS-VERIFY.md）：
   sh tools/apply-sbs-panel-fix.sh <serial> com.huawei.vrvirtualscreen
   sh tools/apply-sbs-panel-fix.sh <serial> com.huawei.vrlauncherx
   ```
   本包附的 `apk/compat-sbs-panel-fix.dex` 即换芯用的 dex。

### 3.3 启动原生桌面
```bash
sh 一键安装.sh <serial> --all        # 先把 tools/ 推到设备
sh 启动VR桌面.sh <serial> push       # 推启动脚本
sh 启动VR桌面.sh <serial>            # 在设备上以 root 执行
```
日志在设备 `/data/local/tmp/vr_desktop.log`。脚本会动态探测眼镜 displayId（**从不猜**）、设置 `hvr.radius` 消重影、跳过 6DoF 引导页、复位 VR 服务链。

---

## 4. 6DoF Kit 与 SLAM（状态：识别完成，平移待真机验收）

- 外置 6DoF Kit 的**识别已修复**：按 `12d1:3a09` HID interface 2 + `Y8/1280×481/LENS_FACING_EXTERNAL` 相机精确识别。首次插入会弹 USB 授权，请点允许。
- **旋转（3DoF）通路已打通**；**真正的 6DoF 平移需要把双目帧喂进 SLAM，本沙箱无法验收**（上游 Monado 亦标注"待真机验收"）。
- 自检（验证 Monado runtime 内 SLAM 库是否内置成功）：
  ```bash
  # 电脑上执行，传入 Monado 包名
  sh tools/verify-slam-builtin.sh <serial> org.cv10.monado.out_of_process
  ```
  或在 Monado 设置里查看 6DoF Kit 状态；有效位姿需在 OpenXR 应用里读 `/input/aim/pose` 的位置分量。
- 内置库 SHA-256（与 Monado 期望逐字节一致）：`2268ff5e2b26e67da395af6c57980f15f23e6199c4cb942d5fb959b3eb9b46a9`。
- 空白帧自检**不产生有效位姿**（预期），只证明库能加载、引擎能跑；有效位姿必须真机双目+IMU。详见 `docs/6DoF-SLAM库内置方案.md`。

### 4.1 关于「6DoF 手柄数据能否被 OpenXR 识别」（v1.2.0 已修复）

结论演进：
- **v1.1.0**：数据链 Java 层就绪并编进私有 app，但**不含 native OpenXR runtime**，OpenXR 应用无法枚举 controller。
- **v1.2.0**：集成上游已签名的 Monado CV10 OpenXR runtime + Khronos Broker，补齐 native runtime 那一半。
- **v2.0.0（当前）**：删除失败的私有 app `com.hvr.shell`，**Monado CV10（源码编译版）成为唯一 VR 入口**。runtime 内含 `libopenxr_monado.so`、`libopenxr_loader.so`、`libmonado-service.so`，注册 `/interaction_profiles/google/daydream_controller`（手机触控板）、`/interaction_profiles/huawei/controller`（CF20 / 6DoF Kit）、`/input/select/click`——**OpenXR 应用可枚举并绑定 controller**。

现在怎么做：
```bash
sh 一键安装.sh <serial>                     # 自动装 Broker + Monado runtime
# 然后打开 Khronos Broker → Installed Runtimes → 勾选 Monado CV10
# 再装 Khronos hello_xr，在 Input 页确认 controller 出现、按键有响应
```
**完整步骤、三种输入源、FAQ 与真机验收清单见 [OPENXR-验证指南.md](OPENXR-验证指南.md)**——这是判断"OpenXR 能否识别手柄"的唯一可信标准。

仍待真机验证的边界：一加 7T 上 hello_xr 枚举 controller、CF20/手机触控板实际响应、6DoF Kit 光学手部位姿（需从原厂 APK 导入 `hand-config.bin` + 手部模型）、6DoF 平移位姿。上游在 Fold7 上有实测记录，**一加 7T 未验**。

---

## 5. 验收清单

| 检查项 | 方法 | 期望 |
|---|---|---|
| Broker 安装 | `adb shell pm path org.khronos.openxr.runtime_broker` | 返回 base.apk 路径 |
| Runtime 安装 | `adb shell pm path org.cv10.monado.out_of_process` | 返回 base.apk 路径 |
| 签名有效 | `apksigner verify openxr-runtime/Monado-CV10-arm64-v8a.apk` | Verified v2/v3 |
| OpenXR 枚举 | Broker 选中 Monado 后跑 `hello_xr` | Input 页出现 controller |
| 显示几何 | `sh tools/vr-display-check.sh <serial>` | 外显 3200×1600 |
| VR Mode | `sh tools/vr-mode-capability-check.sh <serial>` | 高通低延迟路径可用 |
| SLAM 库 | `sh tools/verify-slam-builtin.sh <serial> org.cv10.monado.out_of_process` | 库存在、校验通过 |

---

## 6. 常见问题（FAQ）

**Q：装上打开是黑屏 / 没进眼镜？**
A：先确认是 DP Alt Mode 的 Type-C（能视频输出）；再 `sh tools/vr-display-check.sh <serial>` 看外显是否被识别为 `HUAWEIAV03` / 3200×1600。手机屏有画面、眼镜黑，多为面板选择/EDID 问题，见 `docs/SBS-VERIFY.md`。

**Q：画面很卡、掉帧？**
A：本方案坚持**不降帧**。确认已开 AOSP VR Mode / 低延迟路径（`tools/vr-mode-capability-check.sh`），源码里 `setFrameRate(90)` + `eglSwapInterval(0)` + 前缓冲自动刷新已启用。不要用任何"降到 72/60"的配置。

**Q：左右眼重影 / 双image？**
A：SBS 口径是横屏 3200×1600、单眼 1600×1600、左右眼同一帧。路线 B 需 `hvr.radius=0.032544`（启动脚本已设）。见 `docs/SBS-VERIFY.md`。

**Q：CF20 手柄连上但按键没反应？**
A：确认已在 Khronos Broker 勾选 Monado CV10，且手柄蓝牙/附近设备权限已授予；在 `hello_xr` Input 页观察 controller 是否出现。华为 Unity 原生桌面里 CF20 的原生控制器注册链仍未打通（真机未验），属已知边界。

**Q：6DoF 手柄能转动但没有平移？**
A：当前只做到识别 + IMU 旋转，真正的平移需真机双目 SLAM 验收（上游 Monado 亦标注待验收），见第 4 节。

**Q：如何卸载 / 回退？**
A：`sh 一键安装.sh <serial> --uninstall` 卸 Monado runtime 与 Broker；路线 B 的模块在 Magisk/KSU 里禁用，原包可 `adb uninstall` 后重装基线。

---

## 7. 已知边界（务必阅读）

1. 本发布包在**沙箱内完成编译、签名、打包与静态校验**；沙箱无 ARM64 一加 7T、无眼镜、无 Y8 相机，**所有真机功能（触摸点亮、手柄进 Unity、6DoF 平移、呈现延迟）需在真机确认**。
2. 路线 B 的 `*-full.apk` 补丁包需在 Windows 上用 apktool + 仓库补丁脚本重建（见仓库 `fix/一键修复VR框架.sh` 头部说明），本发布包只提供换芯 dex 与工具，**不含预编译的 full.apk**。
3. 华为原包受单文件体积限制，未直接塞进发布包，见 `原包说明/说明.txt`。
4. LSPosed 显示路由模块未预编译 APK，需按仓库源码编译。

技术细节入口见 `docs/` 目录与仓库根 `README.md`。
