# HVR VR 框架 · SM8150 版（`v1.0.0-sm8150`）

高通 SM8150 / 一加 7T / Android 11 + 华为 VR Glass（CV10）的 VR 兼容框架**完整发布包**：独立 VR 应用（内置 6DoF SLAM）、华为 VR 服务 12、换芯 dex、KSU/Magisk/LSPosed 模块、诊断工具与指导手册，已编译签名打包。

## 5 分钟上手

```bash
# 1) 电脑装好 adb，手机开 USB 调试，连上
adb devices

# 2) 一键安装（核心 APK + 授权 + 启动，无需 root）
sh 一键安装.sh

# 3) 把眼镜接到手机 DP Alt Mode 的 Type-C，自动进入 VR 桌面
```

完整说明见 **[INSTALL.md](INSTALL.md)**。遇到黑屏/卡顿/手柄/6DoF 问题，先查其中第 6 节 FAQ。

## 包内容

| 目录 | 内容 |
|---|---|
| `apk/com.hvr.shell.apk` | **核心独立 VR 应用**（不依赖华为包，内置 11 个 ARM64 so 含 SLAM），已签名 |
| `apk/华为VR服务-12.0.0.302.apk` | 华为 VR 服务 12（可选增强） |
| `apk/compat-sbs-panel-fix.dex` | SBS 面板修复换芯 dex（原生桌面路线用） |
| `modules/hwvr_compat.zip` | KSU/Magisk 模块：重建 `/dev/hwvr1` HID 控制接口 |
| `modules/vrglass-autostart.zip` | 一加 7T 插眼镜自启动模块 |
| `tools/` | 显示/输入/VR-Mode/SLAM 诊断与启动脚本 |
| `native/arm64-v8a/` | 11 个 ARM64 库（备查 / 手动导入回退） |
| `docs/` | SBS、6DoF、保帧、Monado 等技术文档 |
| `一键安装.sh` / `启动VR桌面.sh` | 用户入口脚本 |
| `INSTALL.md` / `RELEASE-NOTES.md` / `SHA256SUMS` | 手册、版本说明、校验和 |

## 两条路线

- **路线 A（推荐）**：只装 `com.hvr.shell.apk`，无需 root，装开即用 —— 真正的"安装就能用"。
- **路线 B（进阶）**：华为原包 + 换芯 dex + KSU/Magisk/LSPosed 模块，恢复原生桌面/视频/投屏，需 root 与真机逐项验收。

## 真实性声明

编译、签名、打包、静态校验均已完成；**真机功能（触摸、手柄、6DoF 平移、呈现延迟）未在本沙箱验证**，需用户在一加 7T + CV10 上确认。详见 INSTALL.md 第 7 节「已知边界」。
