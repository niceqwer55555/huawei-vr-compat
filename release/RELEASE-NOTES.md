# Release Notes · v1.0.0-sm8150

构建日期：2026-11-29　目标：一加 7T / SM8150 / Android 11 + 华为 VR Glass（CV10）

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
