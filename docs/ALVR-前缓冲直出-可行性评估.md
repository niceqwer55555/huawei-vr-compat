# 前缓冲直出可行性评估（保帧去卡顿的路能不能走）

> 背景：用户要求**帧数不降**，问能否去掉 `swapBuffer 5~13ms` 的合成开销、让渲染更流畅。
> 卡顿根因见 `VR桌面-2026-11-26-稳定性与手柄修复.md` §5/§7。
> 本文只做可行性评估，**不改 Runtime dex、不改代码**。
>
> **更新（2026-11-28）**：初版结论"高通不可行"过于绝对，已修正。高通确实没有华为的
> 私有扩展名，但 **AOSP 自 Android N 起有官方 VR Mode + 标准化前缓冲扩展**，
> 等价于华为私有实现——详见 §2.4。结论改为：**华为私有接口调不通，但标准接口存在，
> 只是我们这套 Presentation 架构用不上它。**

## 一、结论（2026-11-28 修正版）

| 路径 | 能否去掉合成拷贝 | 可行性 |
|---|---|---|
| 华为私有 `eglDirectModeHISI`/`ShareBufferMode` | 能 | ❌ 高通 Adreno 无此私有扩展 |
| **AOSP 标准 `EGL_KHR_mutable_render_buffer` + VR Mode** | 能 | ⚠️ **接口存在**（AOSP 要求厂商必须提供），但需 App 自己用单缓冲渲染，且需 `VrManager.setVrMode`，我们的 Presentation 架构用不上 |
| 虚拟屏 + Presentation（当前方案） | 不能（每帧一次 SurfaceFlinger 合成） | ✅ 已落地，是当前架构下的路 |
| 降低合成分辨率（保帧） | 部分（每帧搬的像素少了） | ✅ 见 `ALVR-保帧配置清单.md`，配置层可解 |

**一句话**：高通 7T **有**标准化的前缓冲直出能力（不是只有华为私有扩展），但它要求 App
以"单缓冲 + VR Mode"方式渲染；我们走的是 `Presentation`/虚拟屏路线，天然经过
SurfaceFlinger 合成，所以方案层用不上它。要真正走标准直出，得改渲染架构（见 §5）。

## 二、为什么原厂前缓冲直出走不通

### 2.1 语义：它不是"把画面交给服务"，是硬件扫前缓冲

`PATCH_AUDIT.md` §11.1 已查清：`android.vr.IVrServiceManager`（服务名 `vr_display`）
的全部方法是：

```
startFrontBufferDisplay()Z   stopFrontBufferDisplay()Z   getVsync()D
setSchedFifo(II)I            setVrPlatPerf(II)I          releaseVrPlatPerf()I
getAvailableFreqLevels()[I
```

**没有任何传纹理/Surface 的方法**。EMUI 的机制是"框架打开前缓冲显示模式后，由显示硬件
把应用的前缓冲扫出到眼镜面板"——所以手机屏在 VR 模式下是暗的（应用只有一个前缓冲，
被路由到眼镜）。这天然没有 SurfaceFlinger 合成那一步，所以在麒麟上流畅。

### 2.2 硬性障碍：依赖麒麟 EGL 扩展，Adreno 不存在

真机日志实证（`PATCH_AUDIT.md` §3398）：

```
E/ScreenControl: Not found eglDirectModeHISI
E/ScreenControl: eglGetProcAddress ShareBufferMode fail
E/ScreenControl: stopFrontBufferDisplay return failure
```

`eglDirectModeHISI` / `ShareBufferMode` 是**华为在麒麟 GPU 驱动里私有的 EGL 扩展**，
Adreno 640 驱动里没有这两个扩展。也就是说：

- 即使把 `vr_display` 服务的 7 个方法全部补齐（动态代理返回 true），
  native 层调用 `eglGetProcAddress("eglDirectModeHISI")` 仍然拿到 null，
  前缓冲扫出根本不会发生；
- `getVsync()` 我们已有等价物 `VrVsyncCompat`（用真实刷新率推算帧边界），
  但 vsync 只是时序，**解决不了前缓冲扫出这个硬件动作**；
- 这不是 Android framework 层能绕过的——扩展在 GPU 用户态驱动（libEGL）里，
  华为调用的**私有扩展名**在高通驱动里确实不存在。

### 2.3 项目既定决策：只保接口

`PATCH_AUDIT.md` §5.7 / §39.8 早已明确：`vr_display` 按既定决策**只留接口、返回不可用**，
调用方走失败分支。当前画面靠"虚拟屏 + Presentation"兜底（`HvrVrVirtualDisplay` 建
3200×1600 虚拟屏，`HvrVrPanelPresenter` 在眼镜 display 上起 Presentation 铺满 SurfaceView），
这条链就是原版"异步前缓冲 + 面板合成"的**等价物**——但它有合成拷贝，所以卡。

### 2.4 关键修正：高通有标准化等价物（AOSP VR Mode）

**"高通没有私有扩展"不等于"高通不能前缓冲直出"。** 查证 AOSP 官方文档（`vr_module` /
`hardware/libhardware/include/hardware/vr.h`）与 Khronos EGL Registry 后确认：

自 **Android N（7.0）** 起，AOSP 内置 `VrManager` + `vr_module` HAL，**强制要求设备厂商提供**：

| AOSP 要求提供的 EGL 扩展 | 作用 |
|---|---|
| `EGL_KHR_mutable_render_buffer` | **前缓冲直出的标准接口**——创建 surface 后切到单缓冲/前缓冲渲染，绕过 SurfaceFlinger 合成 |
| `EGL_ANDROID_front_buffer_auto_refresh` | 前缓冲自动刷新 |
| `EGL_ANDROID_create_native_client_buffer` | 零拷贝 buffer（GraphicBuffer 直通） |
| `EGL_KHR_wait_sync` / `EGL_KHR_reusable_sync` | 低延迟同步 |
| `EGL_EXT_protected_content` | 受保护内容 |

Vulkan 侧对应 `VK_KHR_shared_presentable_image`（Samsung/Google/Oculus 等共同贡献）。

`EGL_KHR_mutable_render_buffer` 正是 Carmack 在 Gear VR 上先用私有扩展实现、2016 年由
Khronos 标准化的成果——**华为的 `eglDirectModeHISI` 是同一思路的私有实现，高通走的是标准路线**。
VR Mode（`VrManager.setVrMode(true)`）还会触发：独占一个 CPU 核心给渲染线程、
`POWER_HINT_SUSTAINED_PERFORMANCE` 锁 CPU/GPU/总线时钟、低持续性显示。

**但这套标准能力我们当前用不上**，原因是架构不匹配：

- 标准前缓冲直出要求 **App 自己以单缓冲方式渲染**（`eglSurfaceAttrib(display, surface,
  EGL_RENDER_BUFFER, EGL_SINGLE_BUFFER)` 或创建时指定），并由 App 调 `VrManager.setVrMode`；
- 我们的 VR 桌面走的是 **Unity 渲染到虚拟屏 → SurfaceFlinger 把虚拟屏合成进 Presentation
  Surface → 挂到眼镜 display**，天生经过 SurfaceFlinger 合成这一环；
- Unity 是否用 `EGL_KHR_mutable_render_buffer`、是否进 VR Mode，取决于 Unity/HVR SDK 内部，
  不在我们的 Java compat 层控制范围。

所以：**路存在，但要从"Presentation 合成"架构改成"App 单缓冲直出"架构才能用**，
属渲染架构级改造，不是补一个接口返回 true 就成。

## 三、折中路径：在不降帧前提下减合成开销

既然"零合成"不可行，退而求其次减少每帧合成量：

1. **降虚拟屏分辨率**（`HvrVrVirtualDisplay.WIDTH/HEIGHT` 从 3200×1600 下调）：
   - 帧数不变，SurfaceFlinger 每帧合成的像素减少，`swapBuffer` 时间下降；
   - 代价：画面上采样、稍软；**但不降帧、不改 SBS 左右结构**（Presentation 仍铺满面板）。
   - 注意：这与"物理面板 3200×1600 不能动"不矛盾——动的是虚拟屏渲染分辨率，
     面板输出尺寸不变。
2. **关掉手机屏镜像**（官方是异步、手机不镜像，§39.8 未做）：
   - 当前手机屏也在镜像双目画面，等于多合成一路；若能只送眼镜不送手机，省一份开销；
   - 但眼镜 display `canHostTasks=false`、又抓不到屏（§11.3），改动风险高，需真机逐项验。
3. **ALVR 串流线**：见 `ALVR-保帧配置清单.md`，把编码分辨率降到 896×896、码率 8~10Mbps，
   硬解用 qcom——这条线不走华为 VR 桌面的合成链，是独立的优化空间。

## 四、不建议做的

- **GPU 锁频/超频**：项目无先例；瓶颈在合成带宽不在 GPU 核心频率，锁频未必改善
  `swapBuffer`，发热触发温控降频反而更卡。7T 只有一颗 Adreno 640，无"多 GPU"可调度。
- **强行补 `vr_display` 代理返回 true**：会骗过调用方以为前缓冲已开，但 native 仍拿不到
  华为私有 EGL 扩展，结果是黑屏或退回原路径，白费功夫还可能引入新 bug（标准扩展
  `EGL_KHR_mutable_render_buffer` 也存在，但那要 App 自己用，不是补这个代理就能触发）。

## 五、如果要真正根治（三条路）

按可行性排序：

1. **走 AOSP 标准 VR Mode**（高通可用，不需换设备）：
   - 让渲染端（Unity/HVR SDK 或自研 App）用 `EGL_KHR_mutable_render_buffer` 切单缓冲，
     并调 `VrManager.setVrMode(true)` 触发 HAL 的性能档（锁时钟、独占 CPU 核心）；
   - Vulkan 路线用 `VK_KHR_shared_presentable_image`；
   - **前提**：渲染端要配合改——Unity 构建里是否启用取决于引擎/SDK 内部配置，
     不在我们 Java compat 层可控；这是**渲染架构级改造**，不是补接口。
   - 先验扩展是否真的在：`adb shell dumpsys SurfaceFlinger` / 看 `libEGL.so` 的
     `eglQueryString(EGL_EXTENSIONS)` 是否含 `EGL_KHR_mutable_render_buffer`。
2. **自研 App 用标准单缓冲直出**：绕开华为桌面栈，自己用 EGL 单缓冲向眼镜 display 渲染
   （配合 `VrManager.setVrMode`），等价于 ALVR 那种"自己控制渲染"的路线；
3. **换麒麟设备**：华为 VR Glass 原生平台，`eglDirectModeHISI` 私有直出天然可用——
   但这不是唯一解，标准路线在高通上也成立。

**结论修正**：高通并非"无法直出"，而是"标准直出能力在，但我们当前的 Presentation
合成架构用不上"。要根治需改造渲染端，工作量仍在；配置层的减负见 `ALVR-保帧配置清单.md`。

## 六、交付边界

- 本文是**评估结论**，未改任何代码；配置层能做的已收进 `ALVR-保帧配置清单.md`。
- 若你选择试"降虚拟屏分辨率"（折中路径 1），我可以改 `HvrVrVirtualDisplay` 的常量并重编
  compat dex——但要先明确：这是**降画质保帧**，不是提性能上限，且需真机戴镜确认画面
  仍正确、帧数确实没降。
- 沙箱抓不到眼镜那路屏，所有视觉/帧数结论必须真机验收。
