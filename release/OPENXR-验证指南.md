# OpenXR 手柄识别验证指南

> 适用：一加 7T / SM8150 / Android 11 + 华为 VR Glass（CV10）
> 发布包：v1.2.0-sm8150 起内置官方 **Monado CV10 OpenXR runtime** + Khronos Broker

---

## 0. 这份指南解决什么问题

v1.1.0 之前，本项目只有 `com.hvr.shell`——一个**私有渲染链路**的独立 VR 应用，
手柄数据虽然能读出来（Java 层 `readHand()/readPose()` + JNI 桥），但**没有 OpenXR
runtime**，所以 OpenXR 应用（如 `hello_xr`）根本枚举不到 controller。

**v1.2.0 的修复**：不再从零编译 Monado，而是直接集成上游
[RayforLoy/Monado_CV10](https://github.com/RayforLoy/Monado_CV10) 已编译签名的
OpenXR runtime APK。它是独立的 OpenXR 运行时，与 `com.hvr.shell` **并存不冲突**：

| 组件 | 包名 | 角色 |
|---|---|---|
| `com.hvr.shell`（本包） | `com.hvr.shell` | 独立 VR 桌面、SBS 渲染、6DoF 取数、诊断 |
| Monado CV10 runtime | `org.cv10.monado.out_of_process.launcher_preview` | **OpenXR 运行时**，向 OpenXR 应用暴露 HMD/controller（v0.1.4-rc.8 整合预览版，含启动器） |
| Khronos Runtime Broker | `org.khronos.openxr.runtime_broker` | 选择哪个运行时生效 |
| 华为 VR 服务 12 | `com.huawei.hvrsdkserverapp` | 原生桌面/换芯路线（可选增强） |

> runtime APK 已验证含完整 native OpenXR 运行时：`libopenxr_monado.so`、
> `libopenxr_loader.so`、`libmonado-service.so`，以及交互 profile
> `/interaction_profiles/google/daydream_controller`、`/interaction_profiles/huawei/controller`、
> `/input/select/click`——这是 OpenXR 应用能枚举并绑定 controller 的直接证据。

装上后，OpenXR 应用由 Monado 提供 controller，不再依赖 `com.hvr.shell` 的私有链路。

**来源与许可**：Monado CV10 runtime 来自上游 `v0.1.4-rc.8` 发布页，GPL-3.0；
本包只做原样分发，未修改其代码。校验和见包内 `openxr-runtime/SHA256SUMS`。

---

## 1. 一键安装（推荐）

发布包解压后，在**电脑**上（已装 adb）执行：

```bash
sh 一键安装.sh <设备序列号> --with-openxr
```

或装全部（核心 + 服务 + runtime + Broker + 工具）：

```bash
sh 一键安装.sh <设备序列号> --all
```

脚本会自动：
1. 安装 `com.hvr.shell` 并授权；
2. 安装 `Monado-CV10-0.1.4-rc.8-arm64-v8a.apk`；
3. 安装 `Khronos-OpenXR-Runtime-Broker-1.0.0.apk`；
4. 尝试用 `am start` 打开 Broker 的选择页（首次需手动确认，见下节）。

### 手动安装（脚本不生效时）

```bash
adb install -r apk/com.hvr.shell.apk
adb install -r openxr-runtime/Monado-CV10-0.1.4-rc.8-arm64-v8a.apk
adb install -r openxr-runtime/Khronos-OpenXR-Runtime-Broker-1.0.0.apk
```

> 覆盖更新须保持相同签名。若提示 `INSTALL_FAILED_UPDATE_INCOMPATIBLE`，先
> `adb uninstall org.cv10.monado.out_of_process.launcher_preview` 再装。

---

## 2. 关键一步：在 Broker 里选中 Monado CV10

OpenXR loader 靠 Broker 决定用哪个运行时。**不选中，应用就会报
`XR_ERROR_RUNTIME_UNAVAILABLE`**。

1. 打开 **Khronos OpenXR Runtime Broker**；
2. 进入 **Installed Runtimes**；
3. 勾选 **Monado CV10 Preview**（本包集成的是 v0.1.4-rc.8 整合预览版，
   Broker 里显示为 `Monado CV10 Preview`；若只装了稳定版则选 `Monado CV10`）；
4. 返回，确认该条目显示为 Active。

同时确认：手机的 **USB 主机模式**可用、CV10 通过 DP→Type-C 接好、外显已点亮。

---

## 3. 用 hello_xr 验证 controller 枚举

这是判断"OpenXR 能否识别手柄"的**唯一可信标准**——不是看应用自己的日志。

1. 从上游 Release 下载 Khronos 官方
   [`hello_xr-OpenGLES-release-1.1.65.apk`](https://github.com/KhronosGroup/OpenXR-SDK-Source/releases/download/release-1.1.65/hello_xr-OpenGLES-release-1.1.65.apk)
   并安装（未随本包分发，避免第三方二进制混入）。
2. 插好眼镜、点亮外显，打开 `hello_xr`。
3. 观察：
   - 应用进入 **FOCUSED**；
   - 外显出现左右眼双目画面；
   - 在 `hello_xr` 的 **Input** 页能看到 controller 条目（左右手），
     且按 CF20 扳机/触控板或滑动手机触控板时，状态值变化。

### 判定

| 现象 | 结论 |
|---|---|
| hello_xr 枚举到 controller，按键有响应 | ✅ OpenXR 手柄识别成功 |
| 进入 FOCUSED、有画面，但 Input 无 controller | ⚠️ 运行时/HMD 正常，输入源未接好 → 查第 4 节 |
| `XR_ERROR_RUNTIME_UNAVAILABLE` | ❌ Broker 没选运行时 → 回第 2 节 |
| 停在启动画面 | 回第 2 节确认 Broker，再重试；部分机型需先开 Broker 再返回 |
| 黑屏无双目方块 | 查外显模式是否 3200×1600 @ 90Hz、USB 是否 2A 供电 |

> 上游在 Galaxy Z Fold7 上用同样的 runtime 实测过 `hello_xr` 出画与 controller；
> **一加 7T / SM8150 上尚未做真机验收**，本节是复现步骤而非已通过结论。

---

## 4. 三种输入源与各自验证

Monado CV10 runtime 支持三种输入，OpenXR 应用看到的是统一 controller 设备：

### 4.1 CF20 蓝牙手柄
- 连上 CF20 后自动接管指针；确认键选择，返回键关菜单，横滑触控板翻页。
- 交互 profile：`XR_HUAWEI_controller_interaction`（Home/返回/音量/二值扳机/触控板 XY/握持与瞄准姿态）
  以及简化绑定 `select/click`。
- 在 hello_xr Input 页看 select/click 是否随扳机变化。

### 4.2 手机触摸屏（触控板）
- 交互 profile：`/interaction_profiles/google/daydream_controller`。
- `/input/trackpad` 读 XY（右、上为正），`/touch` 接触，`/click` 轻点确认，
  `/input/select/click` 也接收轻点。
- 手机与 CF20 可分别占左右手，在 runtime 的 3D 菜单里可交换。

### 4.3 华为 6DoF Kit（定位交互套件）
- 需在 runtime 的 **设备 → Huawei 6DoF Kit** 里按提示完成连接与校准读取。
- 头部 6DoF 依赖用户自行导入原厂 ARM64 `libarvr_slam.so`（本包 `native/arm64-v8a/`
  已内置一份，哈希与 Monado 期望一致）；手部光学追踪还需 `hand-config.bin` +
  手部模型文件，**本包未含**，须从原厂 APK 提取。
- 头手完整 6DoF 上游也标注"尚待真机验收"——不要把它当成已验证功能。

> 本包 `com.hvr.shell` 的硬件诊断框里有 **OpenXR 手柄链路自检**，可确认
> JNI 桥加载与 SDK 文件状态；但它只证明数据入口就绪，**不能替代 hello_xr 枚举验证**。

---

## 5. 常见问题

| 问题 | 处理 |
|---|---|
| Broker 里看不到 Monado CV10 Preview | 确认 runtime APK 装成功、ABI 为 arm64-v8a；`adb shell pm list packages \| grep cv10` |
| 提示签名冲突 | 先卸载旧 runtime 再装；预览版与正式版签名不同，不能互相覆盖 |
| hello_xr 有画面但无 controller | 按第 4 节逐项接输入源；CF20 需配对、6DoF Kit 需授权 USB |
| 外显黑屏 | 外显模式设 3200×1600 @ 90Hz；用原厂 2A 线并外接 5V 供电 |
| 手机被后台冻结 | 关闭电池优化/允许后台运行；部分三星机型需 Shizuku（一加 7T 通常无此问题） |
| 想回到私有 VR 桌面 | 直接打开 `com.hvr.shell`；两条路线互不干扰 |

---

## 6. 验证边界（如实声明）

- ✅ **已做**：下载上游已签名 runtime + Broker，校验 SHA-256，集成进发布包，
  编写本指南与一键安装脚本。
- ❌ **未做（沙箱无设备）**：一加 7T 真机安装、Broker 选中、hello_xr 枚举 controller、
  CF20/手机触控板/6DoF Kit 实际响应、6DoF 平移位姿、呈现延迟。

请把本指南当作**可执行的验收清单**，而不是"已通过"的报告。任一步失败，
把 `hello_xr` 的输入页截图 + `adb logcat` 发回，可继续定位。
