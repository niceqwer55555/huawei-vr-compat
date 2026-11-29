# Monado_CV10 仓库分析（RayforLoy/Monado_CV10）

> 分析对象：<https://github.com/RayforLoy/Monado_CV10>
> 分析日期：2026-11-29
> 关联项目：本仓库（huawei-vr-compat-sm8150）——高通 SM8150 / 一加 7T 上的华为 VR Glass 适配

## 0. 一句话结论

这是**华为 VR Glass CV10 的 Android OpenXR 运行时**：它在一台普通 Android 手机（含高通骁龙机型）上，**绕开华为 VR 服务 / 华为 VR 桌面**，直接用标准 OpenXR 驱动 CV10 眼镜出图。它验证成功的显示管线与本项目的 SBS 结论高度一致——**3200×1600 横屏、左右各 1600×1600、SBS 分屏、逐眼旋转**。这是目前公开可查的、对本项目最有参考价值的完整实现，尤其是"外显识别 + 90Hz 保帧 + 前缓冲思路"三块。

## 1. 它是什么

| 项 | 内容 |
|---|---|
| 定位 | HUAWEI VR Glass CV10 的 Android OpenXR Runtime |
| 包名 | `org.cv10.monado.out_of_process`（预览版 `...launcher_preview`） |
| 上游 | Monado（freedesktop 开源 OpenXR 运行时），固定在提交 `ce2b721eb4ffcbd726fb88357625f55871a8f262` |
| 架构 | Monado 核心 + `history/cv10.patch` 定制 + Android 应用层（外显 Presentation、USB IMU、CF20 手柄、离线启动器） |
| 版本 | v0.1.4-rc.8（含 rc.1~rc.8）；最低 Android API 26，实测 arm64-v8a（骁龙/天玑/麒麟）；Android 11 = API 30 |
| 验证机 | Galaxy Z Fold7（SM-F9660，骁龙）、原厂 VL105 线 C9.53.6 + 5V 供电；已镜像 3200×1600 @ 90Hz |
| License | 仓库自身说明 + 上游 Monado 许可，见 LICENSE / REUSE |

关键点：**它不依赖华为 VR 服务 12.0.0.302，也不依赖华为 VR 桌面 `com.huawei.vrlauncherx`**。README 明确写道"尚未找到华为桌面应用的公开源码或允许 fork 的授权"，所以它选择从 OpenXR 标准层自建启动器（3D 菜单）。

## 2. 与本项目高度吻合的技术点

### 2.1 面板规格 = 本项目的 SBS 口径（强吻合）

`src/xrt/drivers/android/cv10_device.c`：

```c
const struct u_device_simple_info optics = {
    .display = {3200, 1600, 2.0f * cv10_eye_panel_meters, cv10_eye_panel_meters},
    .lens_horizontal_separation_meters = cv10_eye_panel_meters,
    .lens_vertical_position_meters = cv10_eye_panel_meters / 2.0f,
    .fov = {DEG_TO_RAD(cv10_fov_degrees), DEG_TO_RAD(cv10_fov_degrees)},
};
if (!u_device_setup_split_side_by_side(xdev, &optics)) ...
xdev->hmd->views[0].rot = u_device_rotation_left;
xdev->hmd->views[1].rot = u_device_rotation_right;
```

- 面板 **3200×1600**，单眼 **1600×1600**，`u_device_setup_split_side_by_side()` 即左右 SBS 分屏。
- 与本项目 `docs/SBS-PANEL-FIX.md` 的"横屏 SBS、单眼 1600×1600"口径完全一致。
- **逐眼旋转**（左 `rotation_left`、右 `rotation_right`）解释了为什么镜片里的画面方向需要各转 90°/270°——这正对应本项目此前"左右眼显示一样但要旋转方向"的讨论。

> 直接价值：本项目 `HvrMirrorGlView` 的双 viewport 同帧绘制，可对照它的 SBS 视图旋转参数校验"左右眼同帧但方向相反"的最终呈现。

### 2.2 外显识别 = 本项目 `HvrPanelFinder` 的另一条路（强参考）

`history/cv10.patch` 中 `MonadoView.java::findCv10()`：

```java
for (Display display : manager.getDisplays(DisplayManager.DISPLAY_CATEGORY_PRESENTATION)) {
    if (display.isValid() && "HUAWEIAV03".equalsIgnoreCase(display.getName().trim())) return display;
}
```

再按 **3200×1600** 选 mode、`setFixedSize(3200,1600)`，用 `Presentation`（Activity 窗口）或 `TYPE_APPLICATION_OVERLAY`（服务窗口）投到外屏。

- 本项目的 `HvrPanelFinder` 走"按可视面积最大选面板"；它走"按显示名 `HUAWEIAV03` + 3200×1600 候选精确匹配"。两条路互补：**精确名字匹配更稳，面积兜底更通用**。
- README 明确：**Android 10/11 的运行时服务在授予"显示在其他应用上层"后可使用外显窗口**——这直接对应本项目一加 7T（Android 11）的场景，且是本仓库标注"仍待实机验证"的路径。

### 2.3 90Hz 保帧 = 本项目"帧数不能降"的落地手段（强参考）

三块补丁正是为了解决本项目关心的"保帧/前缓冲"问题：

| 补丁 | 作用 | 与本项目的关系 |
|---|---|---|
| `framevote90.patch` | API 30+ 对外屏 `HUAWEIAV03` 的 Surface 调 `setFrameRate(90, FIXED_SOURCE[, CHANGE_FRAME_RATE_ALWAYS])` | 让系统按 90Hz 给外屏供帧，等价于"保帧" |
| `primary-mailbox.patch` | CV10 合成默认用 `VK_PRESENT_MODE_MAILBOX_KHR`（省去 FIFO 等待），并给手机主窗口请求最高刷新率；保留显式 `XRT_COMPOSITOR_PRESENT_MODE` 覆盖与 FIFO 回退 | 这就是本项目"前缓冲直出"在 **AOSP 标准 Vulkan 层** 的可行实现路径 |
| `primary-pulse.patch` | 在手机主窗口内容区放 1×1 视图逐帧 invalidate，阻止系统把主屏降到 60Hz | 实测让图层就绪→呈现中位数从 **27.5ms 降到 10~11ms** |

实测数据（`history/README.md`，Fold7 + hello_xr + 外屏 3200×1600@90Hz）：

| 配置 | 图层不同呈现时间戳/秒 | 就绪→呈现中位数 | P95 |
|---|---:|---:|---:|
| 基线 FIFO，手机 60Hz | 60.32 | 27.5 ms | 31.2 ms |
| 修复版 MAILBOX，手机自选刷新率 | 60.31 | 11.0 ms | 14.7 ms |
| MAILBOX，会话期间手机锁 120Hz | 89.95 | 10.3 ms | 12.6 ms |

> 这是本项目 `docs/ALVR-保帧配置清单.md` 和 `ALVR-前缓冲直出-可行性评估.md` 一直在找的**证据级答案**：高通平台上"前缓冲/低延迟"不是靠华为私有接口，而是靠 (a) Surface `setFrameRate` 申报 90Hz、(b) Vulkan MAILBOX present mode、(c) 主屏保持高刷防止系统合成时钟锁 60Hz。三条全是 AOSP 标准 API，SM8150/一加 7T 可用。

### 2.4 IMU / HID 直读 = 不依赖华为服务的姿态来源

- USB 设备：`0x12d1:0x107e`（华为眼镜 HID），端点 `0x84` 连续送入设备时钟 + IMU 样本。
- 用 `m_imu_3dof` 融合成 3DoF 旋转姿态；头显未连接/无 USB 授权/报告中断时返回姿态无效标志。
- 另有 `Cv10PanelWake.java` 通过 PCUI 口唤醒镜片面板，且不阻塞 IMU 采集。

> 价值：本项目耳机端姿态若仍卡在华为服务，可参考这条"直接 USB HID 读 IMU"的路线；它已在骁龙 Fold7 上跑通，无需华为框架。

### 2.5 原厂光学参数（可直接复用）

`cv10_compute_distortion()` 从 P40 Pro+ 原厂运行时反推：

- 每眼水平/垂直 FOV 均 95°（本项目文档里也提到过 95°）。
- RGB 三通道径向畸变系数 `coefficients[] = {0.9989, 0.3699, -0.4853, 2.306, -3.277, 1.604}`，三通道半径 `radius_meters[3]`，逐眼光心偏移。
- 用 2178 个原厂网格顶点核对，归一化 UV 单轴最大误差约 0.0000092。
- 软件瞳距 55–80mm 可调（默认 63mm）。

> 价值：这些是实测标定值，比本项目自己估算的畸变/FOV 精确得多，可直接用于 CALIBRATION 文档或 GL 双画的正确性校验。

## 3. 对一加 7T（SM8150 / Android 11）的可移植性判断

| 维度 | 判断 |
|---|---|
| ABI | arm64-v8a，一加 7T 支持 ✓ |
| Android 版本 | 最低 API 26；实测 Android 11(API30)~16；**Android 10/11 外显路径本仓库标注"待实机验证"** ⚠ |
| 外显模式 | 需手机进入"已镜像"外接显示 3200×1600@90Hz；一加 7T 需确认 DP Alt Mode / 外接显示栈能出该模式 ⚠ |
| Vulkan | 需 `VK_PRESENT_MODE_MAILBOX_KHR` + 图形/计算共用队列；Adreno 640 支持，但 MAILBOX 是否可用需实机确认 ⚠ |
| USB HID | `0x12d1:0x107e` 眼镜直连 + USB 授权；需要 OTG/DP 共存，一加 7T 需验证 ⚠ |
| 华为服务依赖 | **无**——这是它最大优势，绕开 `huawei-vr-compat` 换芯 dex 那条复杂链路 ✓ |

结论：它不是"直接刷到一加 7T 就能用"的方案，但它把本项目最难的三件事（SBS 出图、外显识别、90Hz 保帧低延迟）**用标准 Android + Vulkan + OpenXR 全部实现并给出实测数据**。本项目可把它当"参考实现 + 可对比基线"，而不是替换现有 dex 换芯方案。

## 4. 建议的落地动作（按优先级）

1. **抄显示路径**：把 `findCv10()` 的"名字 `HUAWEIAV03` + 3200×1600 mode"精确匹配补进 `HvrPanelFinder`，与现有面积兜底并用。
2. **抄保帧路径**：在现有 VR 桌面/串流链路里按 `framevote90.patch` + `primary-mailbox.patch` 补三件事：外屏 Surface `setFrameRate(90)`、Vulkan/EGLSwapchain 优先 MAILBOX（对应本项目 EGL 侧的 `EGL_ANDROID_front_buffer_auto_refresh` 评估）、主屏保持高刷（1px pulse）。
3. **抄光学参数**：把 95° FOV + RGB 畸变系数写进本项目 CALIBRATION 文档；校验 `HvrMirrorGlView` 逐眼旋转方向。
4. **对比验证**：用本仓库的 `apk/archive/Monado-CV10-*.apk`（已有编译产物）在一加 7T 上做一次对照——若其 hello_xr 能出图，则证明问题在华为服务层而非硬件；若不能出图，重点查外显模式与 USB HID。
5. **线缆固件**：它内置 VL105 C9.49.6/52.6/53.6 及"供电修改版 + 锁定 DP Pin C 版"，与本项目 `docs/线缆固件OTA-能不能骗.md`、`HDMI黑屏-EDID修复.md` 直接相关，可作为黑屏/供电问题的排查手段。

## 5. 风险与边界

- 该仓库 README 有大量"待实机复测"标注，Fold7 90Hz/120Hz 结论是骁龙新旗舰 + 三星外显模式下的实测，**不能默认平移到一加 7T**。
- 它的目标是 OpenXR 应用（hello_xr / Pocket XR / ALVR），与本项目"华为 VR 桌面 + 华为 VR 服务 12.0.0.302"是两条路线；前者绕开华为服务，后者适配华为服务。二者是互补参考，不是替代。
- `history/cv10.patch` 只适配其固定的 Monado 提交，直接套用会冲突；正确做法是按补丁**语义**移植到本项目的 Java/GL 层。

## 附：关键文件清单（已下载到本地分析目录）

- `history/cv10.patch`（40KB，主补丁：外显识别/Presentation/USB/HID/包名）
- `history/framevote90.patch`、`primary-mailbox.patch`、`primary-pulse.patch`（保帧三件套）
- `src/xrt/drivers/android/cv10_device.c/.h`（SBS 面板 + 逐眼旋转 + 畸变 + 刷新率）
- `src/xrt/drivers/android/cv10_pose_models.c/.h`、`cv10_controller.c`、`android_prober.c`
- `README.md`、`history/README.md`（验收记录与实测数据）
