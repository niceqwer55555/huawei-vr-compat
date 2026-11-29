# Monado CV10 · 6DoF 手柄识别与平移：真实状态

> 2026-11-30。按用户要求核查「CV10 无法识别 6DoF 手柄」并评估「真 6DoF 平移」。
> 结论分三层，**如实区分「代码已修」「资产齐全」「真机/硬标定缺失」**。

## 1. 6DoF 手柄「识别不到」—— 根因已定位并修复（C 层）

解码 `0f2ac0d`（rc.9）源码，6DoF 手柄的创建条件在 `android_prober.c:79`：

```c
if (out_xdevs[0]->supported.position_tracking && cv10_kit_mode("handsRequested"))
    // 才创建左右 6DoF kit controller
```

**根因**：这是个错误的耦合。6DoF kit 手柄的位姿来自自己的 worker 线程
`kit_controller_reports() → readHand()`（`get_hand_pose_locked` 里所有 `!d->kit`
分支对 kit 手柄都跳过，位姿完全独立于头显）。但创建条件却依赖头显的
`position_tracking`，造成**启动竞态**：

- Java `Cv10KitTrackingService` 若在 `cv10_device_create()` 采样
  `trackingRequested()` 之后才启动 → 头显 `use_kit=false`、
  `position_tracking=false` → 即使 `handsRequested=true`，6DoF 手柄也**永不创建**，
  退化成 CF20 3DoF。

**修复**（`6dof-recognition-fix.patch`）：去掉 `position_tracking &&` 耦合，
只保留 `cv10_kit_mode("handsRequested")`。Java 层 `handsRequested() =
trackingHands && trackingRequested()` 已蕴含头显追踪条件，语义安全。
已应用 patch 并重新编译（见本目录 APK）。

**使用前提**（设计如此，非 bug）：必须先在 CV10 首页「Huawei 6DoF Kit」
里点 **Start OpenXR 6DoF kit**（`hands=true`），再进 OpenXR 应用；仅点
「头显定位」不会创建 6DoF 手柄。

## 2. 真 6DoF 平移 —— 资产盘点（8/9 齐全，缺 1 个硬标定文件）

`build.gradle:180` 要求 9 个原厂资产才能编译带 kit 的 SLAM 版本。核查结果：

| 资产 | 状态 | 来源 | 哈希校验 |
|---|---|---|---|
| `libarvr_slam.so` (12M) | ✅ 有 | 原包 `hvrsdkserverapp.apk` | 与源码期望一致 |
| `libVR6Dof.so` (6.2M) | ✅ 有 | 原包 | `92020423...` 一致 |
| `libc++_shared.so` | ✅ 有 | 原包 | `d5d0588b...` 一致 |
| `libhiai_ir.so` / `libhiai.so` / `libhcl.so` / `libhiai_hcl_model_runtime.so` | ✅ 有 | 原包 | 一致 |
| `SDmmm1_fp16_480_640.om` (356K, HIAI 手部模型) | ✅ **本次从原包 assets 根目录提取补齐** | 原包 | `46977ccf...` 一致 |
| `libcv10-kit-slam.so` (JNI 桥) | ✅ 有，已编译 | 自研 | — |
| **`hand-config.bin`** (手部标定配置) | ❌ **全盘没有** | 原厂 Kit 套件校准生成 | 硬校验 `75de7b93...` |

**这是硬障碍**：`hand-config.bin` 是**硬件标定产物**（按套件文档用真实 Y8 双目
+ 手柄光点校准生成），不是可从 APK 提取的通用文件；`Cv10KitHands.configured()`
和 `nativeOpen(..., parameters)` 都强依赖它且哈希硬校验。**任何离线手段都无法
凭空构造一个能通过校验的 `hand-config.bin`**。

此外 `docs/6DoF-为什么没起来.md` 记录：真机需算法拿到双目 `CameraNum=2`
（Y8 640×480@15Hz）视频节点；现场日志显示「没有 VS 接口 = 没有视频节点 =
算法没有输入」。这条相机链同样只能真机验证。

## 3. 结论

| 目标 | 状态 |
|---|---|
| 6DoF 手柄「被识别为 6DoF 控制器」（名字/位姿通道/POSITION_TRACKED_BIT） | ✅ C 层已修并重编译 |
| 6DoF 手柄「真平移」位姿 | ❌ 缺 `hand-config.bin`（硬件标定）+ 真机相机链未验 |
| 头显 6DoF SLAM 平移 | ⚠️ 主库齐全，但同样需真机双目+IMU 验收，上游自标「待真机验收」 |

**要真正拿到真 6DoF 平移，需要你提供/完成**：
1. 原厂 6DoF Kit 套件校准生成的 `hand-config.bin`（哈希须为 `75de7b93...`，
   或与 `Cv10KitHands.CONFIG_HASH` 匹配后自行重编译）；
2. 真机（一加 7T + CV10 + 6DoF Kit）上授权 USB、打开 Y8 双目相机、跑校准流程。

沙箱无 ARM64 设备/眼镜/相机，**所有真机 6DoF 位姿均未验收**。
