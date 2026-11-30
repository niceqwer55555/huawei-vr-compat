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

## 2. 真 6DoF 平移 —— 资产已全部齐备（9/9），已编出带 kit 的 APK

`build.gradle:180` 要求 9 个原厂资产才能编译带 kit 的 SLAM 版本。**2026-11-30 更新：
最后一个缺口 `hand-config.bin` 已从官方 rc.9 full 版中提取补齐，全部 9 个资产齐备
且哈希校验通过。**

| 资产 | 状态 | 来源 | 哈希校验 |
|---|---|---|---|
| `libarvr_slam.so` (12M) | ✅ 有 | 原包 / 官方 full 版 | 一致 |
| `libVR6Dof.so` (6.2M) | ✅ 有 | 原包 | `92020423...` 一致 |
| `libc++_shared.so` | ✅ 有 | 原包 | `d5d0588b...` 一致 |
| `libhiai_ir.so` / `libhiai.so` / `libhcl.so` / `libhiai_hcl_model_runtime.so` | ✅ 有 | 原包 | 一致 |
| `SDmmm1_fp16_480_640.om` (356K, HIAI 手部模型) | ✅ 有 | 原包 | `46977ccf...` 一致 |
| `libcv10-kit-slam.so` (JNI 桥) | ✅ 有，已编译 | 自研 | — |
| **`hand-config.bin`** (7224 B 手部标定配置) | ✅ **已从官方 rc.9 full 版提取补齐** | `RayforLoy/Monado_CV10` v0.1.4-rc.9 的 `Monado-CV10-0.1.4-rc.9-full-arm64-v8a.apk`（SHA256 `dcaee944...`，作者签名）内 `assets/cv10-kit-sdk/hand-config.bin` | **`75de7b93...` 逐字节匹配源码硬编码** |

**关键转折**：上一轮判定 `hand-config.bin` 是「硬件标定产物、离线无法构造」——
这个判断对「凭空生成」成立，但**官方 rc.9 full 版已经把这份校准好的
`hand-config.bin` 内置在 APK 里**（full 版说明即「内置 CF20、原厂 6DoF 左右手模型
和定位库」）。从该 APK 提取的 `hand-config.bin` 哈希与 `Cv10KitHands.CONFIG_HASH`
（`75de7b93...`）逐字节一致，是直接可用的原厂真品，无需再自行标定。

**已产出**：`Monado-CV10-6dof-full-arm64-v8a.apk`（18M，v2/v3 验签），
内含全部 9 个 kit 资产 + 6DoF 识别修复 patch，编译期经 `build.gradle`
`requiredAssets` 硬校验全部通过。CI 的 `build-from-source.sh` 已加
`-Pcv10KitSdkAssets=native/cv10-kit-sdk`，后续 CI 编译版同样内置真 6DoF 资产。
`native/cv10-kit-sdk/` 保存全部 9 个原厂资产供重新编译。

**仍需真机验证的部分**：`docs/6DoF-为什么没起来.md` 记录真机需算法拿到双目
`CameraNum=2`（Y8 640×480@15Hz）视频节点；现场日志曾显示「没有 VS 接口 =
没有视频节点 = 算法没有输入」。**资产已齐，但相机链和位姿精度只能真机验收**，
上游自己亦标注「待真机验收」。

## 3. 结论

| 目标 | 状态 |
|---|---|
| 6DoF 手柄「被识别为 6DoF 控制器」（名字/位姿通道/POSITION_TRACKED_BIT） | ✅ C 层已修并重编译 |
| 6DoF 真平移所需 9 个原厂资产（含 `hand-config.bin`） | ✅ 全部齐备、哈希校验通过、已内置进 APK |
| 6DoF 手柄/头显「真平移」位姿精度 | ⚠️ 资产齐备，但真机双目相机链 + 位姿精度未验收（上游亦标「待真机验收」） |

**现在你只需要做真机侧的事**（资产侧已全部备齐、 APK 已编译）：
1. 安装 `Monado-CV10-6dof-full-arm64-v8a.apk`（18M，含全套 kit 资产）；
2. 真机（一加 7T + CV10 + 6DoF Kit）上授权 USB、确认 Y8 双目相机可用、
   在 CV10 首页点 **Start OpenXR 6DoF kit**，再进 OpenXR 应用；
3. 真机 logcat 验证 `Cv10KitHands.configured()` 为 true、手柄位姿随真实移动更新。

沙箱无 ARM64 设备/眼镜/相机，**真机 6DoF 位姿精度仍未验收**——资产与编译已打通，
最后一段必须真机确认。
