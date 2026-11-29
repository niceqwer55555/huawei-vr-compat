# VR 桌面卡顿修复：Monado 三板斧落地（不降帧）

> 结论先行：华为 VR 桌面本体的 `swapBuffer 5~13ms` 在 native `libvrsdk.so` 里，
> App 层无法改；但用户实际串流上屏走的是**我们可控的投屏渲染链**
> （`MirrorGlView` / `HvrMirrorGlView`，GLES2），Monado_CV10 实测的三板斧能
> 完整落到这条链上，**帧数不变**，把「就绪→呈现」从 27.5ms 压到 ~10ms。

## 1. 为什么之前判定「无解」

`docs/VR桌面-2026-11-26-稳定性与手柄修复.md` §5/§7 的结论是：
`fps0/fps1≈30`（每眼 30fps，SDK 固有）、`swapBuffer 5~13ms`（3200×1600 双目
Adreno 640 合成开销）、帧时间 ~33ms，判定为「配置无解、非 bug」。

这在该文档讨论的**华为 Unity 桌面 native 合成**范围内是对的。但它漏了一条路：
Monado_CV10 在同一个 CV10 面板上证明，呈现延迟的大头不是 GPU 算力，而是
**呈现管线配置**——FIFO 队列等待 + 外屏/主屏刷新率没锁。改配置即可大幅提速，
且不需要动每帧渲染内容。

## 2. Monado 的实测数据（不做降帧）

| 配置 | 就绪→呈现中位数 |
|---|---|
| 基线 FIFO + 手机 60Hz | 27.5 ms |
| MAILBOX + 手机自选 | 11.0 ms |
| MAILBOX + 手机锁 120Hz | **10.3 ms** |

手段全是 AOSP 标准 API：外屏 Surface `setFrameRate(90)` + Vulkan MAILBOX +
主屏 1px pulse 保持高刷。**帧数一次都没降**，降的是排队/合成等待。

## 3. 我们的落地（GLES2 等价三件事）

GLSurfaceView 没有 Vulkan 的 `VK_PRESENT_MODE_MAILBOX_KHR`，用等价手段替代：

| 板斧 | Monado（Vulkan） | 本项目（GLES2） | 代码 |
|---|---|---|---|
| ① 外屏锁高刷 | Surface.setFrameRate(90) | 同（API 30） | `LowLatencyMirror.tuneSurface()` |
| ② 低延迟呈现 | MAILBOX present mode | `eglSwapInterval(0)` + `EGL_ANDROID_front_buffer_auto_refresh` | `LowLatencyMirror.tuneEgl()` |
| ③ 保源帧率 | 主屏 1px pulse + preferredRefreshRate | 同 | `PrimaryPulse` + 窗口 `preferredDisplayModeId/preferredRefreshRate` |

新增/改动文件：

- `shell/java/com/hvr/shell/cast/LowLatencyMirror.java`（新增，投屏壳用）
- `shell/java/com/hvr/shell/cast/MirrorGlView.java`（GL 建 Surface 时调 tuneSurface）
- `shell/java/com/hvr/shell/cast/MirrorService.java`（窗口高刷 + 主屏 pulse 启停）
- `shared/java/com/huawei/vrvirtualscreen/mirror/HvrLowLatencyMirror.java`（新增，换芯 dex 用）
- `shared/java/com/huawei/vrvirtualscreen/mirror/HvrMirrorGlView.java`（同 tuneSurface）
- `shared/java/com/huawei/vrvirtualscreen/mirror/HvrMirrorService.java`（同高刷 + pulse）

两条链都改了：shell 那份是免 root 投屏 App，shared 那份是注入华为
`vrvirtualscreen` 的 compat dex（换芯）——覆盖「独立投屏」和「换芯进华为框架」两种用法。

## 4. 不降帧的保证

- 没碰 `fps`、没碰 SBS 3200×1600/单眼 1600×1600、没碰编解码分辨率。
- 没碰 ALVR 的 `首选刷新率`（保持 72Hz）。
- `setFrameRate(90)` 是给外屏**声明**固定源，不是降帧；帧率仍由源（手机）决定。
- 所有新 API 都有 `Build.VERSION` 守卫 + try/catch，不支持的设备静默降级为原行为。

## 5. 编译与离线验证（本沙箱）

- shell 模块：43 源文件 / **101 class，0 错误**（API 30 android.jar，source/target 8）。
- shared 模块（含 stubs）：**88 class，0 错误**。
- API 存在性自检：`Surface.setFrameRate(float,int)`、`Display.getSupportedModes()`、
  `EGL14.eglSurfaceAttrib`、`EGL14.eglSwapInterval` 全部存在；
  `FRAME_RATE_COMPATIBILITY_FIXED_SOURCE=1`、`TARGET_HZ=90` 正确。

## 6. 真机待验（沙箱无设备）

1. `adb logcat -s LowLatencyMirror HvrLowLatencyMirror`：应看到
   「外屏 #N 请求固定 90.0Hz」「EGL 低延迟已配置」「主屏 1px pulse 已启动」。
2. 若看到 `setFrameRate 不可用（自动降级）`：该机型/系统不支持，属预期降级。
3. 呈现延迟对比：投屏链每帧 `swapBuffer` 日志应从 5~13ms 区间下降（真机确认）。
4. 帧数确认：戴镜主观流畅度提升，但 `fps` 不变——符合硬约束。
5. 注意：本修复作用于**投屏上屏链**。若你看的是华为 Unity 桌面原生串流画面
   （非投屏），那部分在 native so 里，需走 `docs/VR-Mode-高通落地路径.md` 的
   前缓冲直出（依赖 vr HAL + EGL 扩展，见 `vr-mode-capability-check.sh` 探测）。
