# AOSP 标准 VR Mode 在 7T（hotdogb / SM8150）上的落地路径

> 目标：**帧数不降**，去掉 `swapBuffer 5~13ms` 的 SurfaceFlinger 合成开销。
> 方案：走 AOSP 标准 VR Mode（`EGL_KHR_mutable_render_buffer` 前缓冲直出），
> 而非华为私有 `eglDirectModeHISI`。
> 本文给出**内核侧 vs 用户空间分工**、可行性判据、落地步骤。不改代码，
> 探测脚本见 `fix/tools/vr-mode-capability-check.sh`。

## 一、hotdogb 内核已具备的底层能力（实测查证）

查证 `hotdogb-boot/kernel`（Linux 4.14.190）+ `defconfig/sm8150-perf_defconfig.custom`：

| 能力 | 内核节点 | 状态 |
|---|---|---|
| DRM/KMS 输出 | `CONFIG_DRM=y`、`CONFIG_DRM_MSM=y`、`drm_dev_register` | ✅ |
| dma-buf 零拷贝 | `msm_gem_prime.c`：`prime_handle_to_fd`/`prime_fd_to_handle`、`dma_buf_attach/map` | ✅ |
| 原子提交/page flip | `sde_crtc.c`：`drm_atomic_commit` | ✅ |
| SDE/DP 显示引擎 | `CONFIG_DRM_SDE_RSC`、DP 驱动（已有 4-lane 补丁） | ✅ |
| WALT 调度 | `CONFIG_SCHED_WALT=y`、`CONFIG_SCHED_CORE_CTL` | ✅ |
| CPU/GPU 调频 | `CONFIG_CPU_FREQ_GOV_SCHEDUTIL`、`devfreq`、thermal 节点 | ✅ |
| VR 手柄 | `CONFIG_HID_QVR=y` | ✅ |

**结论：前缓冲直出所需的内核底层（DRM/KMS + dma-buf + atomic commit + 调频/调度）
在 hotdogb 内核里全部具备，内核侧不需要为新方案重编。** 已有 DP 4-lane 补丁保证
3200×1600@70 的带宽。

## 二、缺口全在用户空间（关键）

AOSP VR Mode 的「前缓冲直出」不是内核功能，而是**用户空间两件事**：

1. **`vr_module` HAL**（`/vendor/lib64/hw/vr.<ro.hardware>.so`）：
   - 麒麟设备上是 `vr.kirin980.so`（`vr_set_vr_mode`）；
   - 高通 7T 上大概率**没有**——AOSP 要求厂商实现，但很多高通机型没预装这个 HAL。
   - 没有它，`VrManager.setVrMode(true)` 拿不到 HAL 实现，性能档（锁时钟/独占核心）不触发。
2. **`EGL_KHR_mutable_render_buffer` 等扩展**（在 `libEGL_adreno.so` 里）：
   - AOSP 要求厂商提供，Adreno 驱动通常**支持**（这是高通 VR/GEAR VR 路线的基础）；
   - 但「库里有字符串」≠「运行时可用」，要 `eglQueryString(EGL_EXTENSIONS)` 实测。

**先跑探测脚本确认这两项在不在**：
```sh
sh fix/tools/vr-mode-capability-check.sh <serial>
```
输出 A/B/C 段分别给出 HAL、VrManager、EGL 扩展的结论，F 段给综合判定。

## 三、三种探测结果对应的落地路径

### 结果 A：HAL + EGL 扩展都在
全链路齐备。让渲染端接入标准直出：
- `VrManager.setVrMode(true)` 触发性能档；
- 渲染 surface 用 `eglSurfaceAttrib(display, surface, EGL_RENDER_BUFFER, EGL_SINGLE_BUFFER)`
  或创建时指定 `EGL_SINGLE_BUFFER`，切到前缓冲；
- Vulkan 路线用 `VK_KHR_shared_presentable_image`。
- **前提**：渲染端可控。Unity/HVR SDK 内部是否走这条路由引擎配置决定；
  若是自研 App（如 ALVR 那种），改起来最直接。

### 结果 B：EGL 扩展在，缺 vr HAL
前缓冲切换本身可能仍可用（不依赖 HAL），只是没有独占核心/锁时钟的性能档：
- 渲染端直接用 `EGL_SINGLE_BUFFER` 切单缓冲，跳过 `setVrMode`；
- 性能档可手动补：`VrManager.setVrMode` 失败时，用 root 写 sysfs 锁 gpu freq
  （`sys/class/kgsl/kgsl-3d0/devfreq/min_freq = max_freq`）——但注意发热反噬风险，
  这是实验项，不是首选。

### 结果 C：HAL 和 EGL 扩展都缺
标准直出在 7T 上不可用（厂商没实现）。只剩：
- 配置层减负（`ALVR-保帧配置清单.md`）；
- 或自研 App 用软件方式直接向眼镜 display 渲染（仍受合成链限制）。

## 四、hotdogb 内核侧要不要改？

**不需要为新方案重编内核。** 底层能力齐全。可选优化（都不是必须）：

1. **DP 4-lane 已打**——保证 3200×1600@70 带宽，无需再动。
2. **如需性能档**：`CONFIG_SCHED_WALT` 已在，VR 模式独占核心由用户空间
   `setVrMode` → HAL → cpuset 完成，内核只需提供 cpuset 节点（标准 4.14 都有）。
3. **如走内核级前缓冲扫描**（极少见）：需 DRM atomic commit 直接把 GEM buffer
   扫到 DP connector——内核已有 `drm_atomic_commit` + `msm_gem_prime`，理论可行，
   但要写内核模块，工作量远超本项目，且属于「结果 C 都没扩展时」的兜底，不推荐。

## 五、推荐执行顺序（不降帧优先）

1. **先探测**（只读）：`sh fix/tools/vr-mode-capability-check.sh <serial>`；
2. **按结果 A/B/C 选路径**：有扩展就改渲染端用 `EGL_SINGLE_BUFFER`；
3. **改渲染端**：优先自研 App（ALVR 线可控），Unity/HVR SDK 线次之；
4. **真机验帧**：戴镜确认帧数没降、画面无撕裂（`EGL_SINGLE_BUFFER` 可能撕裂，
   需配合 strip rendering / 扫描线同步，见 Khronos 扩展说明）；
5. **仍不行** → 回配置层减负，别硬啃硬件层。

## 六、边界

- 本文基于 AOSP 官方文档（`vr_module` HAL / `source.android.com`）+ Khronos EGL Registry
  + hotdogb 内核源码实测，未改任何代码。
- 探测脚本只做**静态预筛**（so 里找字符串），扩展是否真能用要
  `eglQueryString(EGL_EXTENSIONS)` 运行时确认。
- 沙箱抓不到眼镜那路屏、读不到真机 EGL/帧数——所有结论必须你插镜实测。
