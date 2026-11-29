# Release Notes · v2.0.0-sm8150

构建日期：2026-11-29　目标：一加 7T / SM8150 / Android 11 + 华为 VR Glass（CV10）

## v2.0.0 变更：删除失败实验品 com.hvr.shell，Monado 成为唯一 VR 入口

用户判定 `com.hvr.shell` 自定义 app 无法使用，是失败的实验品。本次：

- **删除** `shell/` 全部源码（58 个文件）、`build/build-app.sh`、`build/build-app.ps1`、`build/build-slam-bridge.sh`。
- **VR 入口统一**为 Monado CV10 OpenXR runtime（源码编译版 rc.9，`org.cv10.monado.out_of_process`）+ Khronos Broker；手柄/6DoF Kit 由 OpenXR 应用经标准交互 profile 枚举。
- **发布脚本改造**：`build-release.sh` 不再编译 shell、产物包改名 `cv10-monado-*`；`install.sh` 默认装 Broker + runtime；CI workflow 同步；相关文档去除 shell 路线。
- **保留**：换芯 dex（`shared/java` → `compat-sbs-panel-fix.dex`）、KSU/LSPosed 模块、原包、6DoF SLAM 资产（`native/`）。

> 以下是历史版本记录（归档，描述的是已被删除的 shell 路线，保留供追溯）。

---

## v1.3.0 变更：修复「VR 桌面很卡」+「手柄识别不到」（借鉴上游 Monado_CV10）

按用户真机反馈修两个问题，做法借鉴上游 [RayforLoy/Monado_CV10](https://github.com/RayforLoy/Monado_CV10) 的成熟实现。

**手柄识别不到 —— 根因是运行时权限缺失（确定性 bug）**
- 原实现：Manifest 声明了 `ACCESS_FINE_LOCATION`，但**全项目没有一处运行时权限申请**。Android 6+ 的 BLE 扫描必须运行时授权，否则 `startScan()` 静默失败 → 永远发现不了 CF20。
- 修复（对齐上游 `Cv10ControllerActivity.requestScan`）：
  - Manifest 按 SDK 分层：≤30 用 `BLUETOOTH`/`ADMIN`/`ACCESS_FINE_LOCATION`（加 `maxSdkVersion=30`），≥31 用 `BLUETOOTH_SCAN`(neverForLocation)/`BLUETOOTH_CONNECT`。
  - `ShellActivity.onCreate` 运行时申请对应权限，`onRequestPermissionsResult` 回调里授权后重启手柄链路；桌面加「手柄权限」按钮供补授权。
  - `ControllerLink.startScan()` 无权限直接跳过并给出明确提示；`onScanFailed` 区分「权限问题」与「适配器问题」。
  - 名称识别扩展为 `HUAWEI CF20`/`Huawei Controller`/`Testmotion`（对齐上游），并优先取 `ScanRecord.getDeviceName()`——很多 CF20 只在广播包里带名字，`getName()` 返回 null。
- 边界：无权限时会明确提示，不再静默；真机仍需按提示授权后才能验证 CF20 上报。

**VR 桌面很卡 —— 多重性能热点**
- `StereoRenderer` 每 120 帧一次 `glReadPixels` 同步读回（每次强制 GPU 管线等待、数十毫秒卡顿）：改为默认关闭（`PIXEL_PROBE=false`），诊断时才开。
- 指针节流 60ms/6px → 120ms/10px：手柄触控板 100Hz 的微小抖动不再每次都触发整张桌面位图重建。
- 状态栏刷新 1200ms → 3000ms：静态桌面不必每 1.2 秒重建位图。
- 面板超采样 2x → 1.5x（2880×1620 → 2160×1215，面积降 44%）：GL 上传 + mipmap 开销显著下降，屏上仍锐利。

**注意**：本次只改 `com.hvr.shell`（VR 框架本体），不动 v1.2.0 集成的 Monado CV10 OpenXR runtime。上述均为代码/编译层修复，真机效果待用户按提示验收。

## v1.2.0 变更：集成官方 OpenXR runtime —— 让 OpenXR 真正识别 controller

回答「6DoF 手柄数据能被 OpenXR 识别吗」的**最后一环**：不再从零编译 Monado，而是直接集成上游已签名、已实测的 OpenXR runtime。

- **新增 `openxr-runtime/`**：`Monado-CV10-0.1.4-rc.8-arm64-v8a.apk`（GPL-3.0，`org.cv10.monado.out_of_process.launcher_preview`）+ `Khronos-OpenXR-Runtime-Broker-1.0.0.apk`（Apache-2.0），均按上游 SHA-256 校验通过（`ab964204…` / `010e67bd…`），仅原样分发。
- **确认含完整 native runtime**：APK 内 `libopenxr_monado.so`(2MB) + `libopenxr_loader.so` + `libmonado-service.so` + `libcv10-kit-slam.so`；strings 实证注册了 `/interaction_profiles/google/daydream_controller`、`/interaction_profiles/huawei/controller`、`/input/select/click` 等 controller 交互 profile——这是 OpenXR 能枚举并绑定 controller 的直接证据。
- **一键安装** `--with-openxr` / `--all` 自动装 runtime + Broker，失败时尝试卸载旧签名重装；`--uninstall` 一并清理。
- **新增 `OPENXR-验证指南.md`**：Broker 选择、hello_xr 对照测试、CF20/手机触控板/6DoF Kit 三种输入源、交互 profile、FAQ、真机验收清单。
- **新增 `fetch-openxr-runtime.sh`**：可复用下载/校验脚本（支持 `MIRROR=` 代理），CI 或他人补齐素材用。
- **边界（如实）**：上游在 Fold7 上有 hello_xr 出画/controller 实测；**一加 7T 未做真机验收**。runtime 集成 ≠ 真机通过，请按指南逐项验收。

> 一句话：v1.1.0 补了数据入口，v1.2.0 补齐 native runtime——OpenXR 识别手柄的整条链已在包内，剩真机验收。

## v1.1.0 变更：6DoF Kit 手柄数据链接入 OpenXR Java 层

回答「6DoF 手柄数据能被 OpenXR 识别吗」——补齐了数据链 Java 层，但**完整识别仍差 native runtime**：

- **新增 5 个 Monado 手柄类**编进 APK：`Cv10KitTrackingService`（提供 `readHand()` / `readPose()`）、`Cv10KitHands`（光学双手追踪 + 5 个 JNI native 方法）、`Cv10KitHandParameters`、`Cv10KitCamera`（外置 Y8）、`Cv10KitHid`（interface 2 读写）。JNI 桥 `libcv10-kit-slam.so` 已导出匹配的 5 个 `Cv10KitHands_native*` 符号。
- **Manifest** 补 `CAMERA` / `FOREGROUND_SERVICE_CAMERA` 权限与 `Cv10KitTrackingService` 前台服务声明。
- **自检** 新增 `SlamSelfTest.checkHands()`，硬件诊断里报告 JNI 桥加载、SDK 文件状态、OpenXR 取数入口是否编进包。
- **边界（如实）**：这使 Monado native runtime 通过 JNI 拉 `readHand()` 的**数据入口就绪**；但本项目**不含 native OpenXR runtime**（`cv10_device.c`/`cv10_controller.c` 那一层），因此 OpenXR 应用 presently 仍**无法在本包上枚举到 controller**。要真正识别需：① 真机导入手部 SDK 文件（hand-config.bin + 模型）；② 补齐并编译 Monado native runtime；③ 真机 Y8 + Kit IMU 产出有效位姿。

> 一句话：手柄数据链路的 Java 半程已通并进包，OpenXR 识别的 native 半程未做。

## 本次打包内容

- **独立 VR 应用 `com.hvr.shell`**：不依赖任何华为包，自带 VR 桌面、姿态融合、SBS 双目渲染（横屏 3200×1600 / 单眼 1600×1600 / 左右眼同帧）、手机触摸、CF20/CV10 手柄、本地视频。
- **华为 VR 服务 12.0.0.302**：换芯用最新服务包。
- **6DoF SLAM 内置**：10 个原厂 ARM64 库 + Monado JNI 桥（`libcv10-kit-slam.so`）直接打进 APK，免手动导入；主库 SHA-256 与 Monado 期望一致。
- **换芯 dex**：`compat-sbs-panel-fix.dex`，SBS 面板按可视面积/精确外显选择。
- **系统模块**：`/dev/hwvr1` HID 重建（KSU/Magisk）、插眼镜自启动、LSPosed 显示路由源码。
- **工具集**：显示/输入/VR-Mode/SLAM 诊断、启动桌面、点亮 EDID、一键安装。
- **指导手册**：INSTALL.md（两条路线 + FAQ + 已知边界）。

## 从近期提交继承的修复

- `69257cb` 内置原厂 6DoF SLAM 库，免手动导入
- `8b90c95` GitHub Actions 自动编译打包 + 输入链状态核查
- `e1ab074` Monado 保帧三板斧 + 6DoF Kit 识别修复
- `2269aed` AOSP VR Mode 能力探测 + 高通落地路径
- `14c2d40` ALVR 高通解码器 + 保帧配置

## 编译/静态校验（已完成）

- Java 48 源 → 124 class，0 错误；APK 约 23.7MB，v2/v3 签名验签通过，zipalign 页对齐通过。
- 11 个 so 全部注入 `lib/arm64-v8a/`，`libarvr_slam.so` 哈希逐字节一致。
- `libcv10-kit-slam.so` 导出 10 个 JNI 符号，与 Java 声明一一对应。
- 换芯 dex 由 `shared/java` 重新编译产出。

## 真机待验（沙箱无法完成，非本次交付可证明项）

1. 触摸 / CF20 / CV10 手柄在真机的实际导航与 Unity 原生注册。
2. 6DoF 双目 + IMU 的有效位姿（平移）。
3. 呈现延迟、90fps 稳定度、SBS 肉眼融合。
4. EDID 点亮 3200×1600@70 的长期稳定性。

详见 INSTALL.md 第 7 节与各 `docs/` 文档。

## 校验

`SHA256SUMS` 在发布包根目录，逐个文件核对：
```bash
sha256sum -c SHA256SUMS
```
