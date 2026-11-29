# CV10 Monado OpenXR 方案 · SM8150 版（`v1.0.0-sm8150`）

高通 SM8150 / 一加 7T / Android 11 + 华为 VR Glass（CV10）的 **OpenXR 运行时方案**：唯一 VR 入口是 **Monado CV10**（源码编译版）+ Khronos Broker。原 `com.hvr.shell` 自定义 app 是失败的实验品，其源码与构建脚本已删除，不再随包分发。

## 5 分钟上手

```bash
# 1) 电脑装好 adb，手机开 USB 调试，连上
adb devices

# 2) 一键安装（Broker + Monado runtime + 授权，无需 root）
sh 一键安装.sh

# 3) 打开 Khronos Broker → Installed Runtimes → 勾选 Monado CV10

# 4) 把眼镜接到手机 DP Alt Mode 的 Type-C 并允许 USB 访问，
#    用 hello_xr 验证手柄与 6DoF Kit 识别
```

完整说明见 **[INSTALL.md](INSTALL.md)**；手柄/6DoF 验证见 **[OPENXR-验证指南.md](OPENXR-验证指南.md)**。

## 包内容

| 目录 | 内容 |
|---|---|
| `openxr-runtime/Monado-CV10-arm64-v8a.apk` | **主 VR 入口**：Monado CV10 OpenXR runtime（源码编译版 rc.9，已签名） |
| `openxr-runtime/Khronos-OpenXR-Runtime-Broker-1.0.0.apk` | Khronos 官方 Runtime Broker |
| `apk/华为VR服务-12.0.0.302.apk` | 华为 VR 服务 12（可选增强） |
| `apk/compat-sbs-panel-fix.dex` | SBS 面板修复换芯 dex（原生桌面路线用） |
| `modules/hwvr_compat.zip` | KSU/Magisk 模块：重建 `/dev/hwvr1` HID 控制接口 |
| `modules/vrglass-autostart.zip` | 一加 7T 插眼镜自启动模块 |
| `tools/` | 显示/输入/VR-Mode/SLAM 诊断脚本 |
| `native/arm64-v8a/` | 6DoF Kit SLAM 库（供本地构建 Monado 时内置） |
| `docs/` | SBS、6DoF、保帧、Monado 等技术文档 |
| `一键安装.sh` / `INSTALL.md` / `OPENXR-验证指南.md` / `RELEASE-NOTES.md` | 用户入口与手册 |

## 方案说明

- **OpenXR 路线（本包核心）**：Monado CV10 作为系统 OpenXR 运行时，向 hello_xr 等应用暴露 HMD + controller（CF20 / 手机触控板 / 6DoF Kit），由 Broker 完成运行时选择。
- **换芯 dex（可选增强）**：给仍在使用华为原包的场景做 SBS 面板修复，需 root 与真机逐项验收。

## 真实性声明

编译、签名、打包、静态校验均已完成；**真机功能（controller 识别、6DoF 平移、呈现延迟）未在本沙箱验证**，需用户在一加 7T + CV10 上确认。Monado CV10 真 6DoF 平移依赖外置 Y8 双目 + 原厂 SLAM 库，上游标注"待真机验收"，详见 INSTALL.md 与 OPENXR-验证指南.md。
