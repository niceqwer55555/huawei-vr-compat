# Monado CV10 OpenXR runtime —— 源码编译版

从上游 [RayforLoy/Monado_CV10](https://github.com/RayforLoy/Monado_CV10) **源码直接编译**，非官方预编译 APK 的简单复制。

> **APK 获取**：按仓库惯例二进制不入库，编译出的 `Monado-CV10-src-built-arm64-v8a.apk`（9.2MB）随本时间戳 tag 的 **GitHub Release 附件**发布；SHA-256 见同目录 `SHA256SUMS`。

- 源码 commit：`0f2ac0d0cecf8dfddef0fbcff6dfcda79ffd6a69`（main 分支 shallow clone）
- 编译版本：`0.1.4-rc.9`（versionCode 112）—— 比官方发布的 rc.8 更新
- 包名：`org.cv10.monado.out_of_process`（正式版，非 preview）
- ABI：arm64-v8a
- 时间戳 tag：`monado-cv10-20261129-230759`

## 构建环境（全部在本沙箱实测成功）

| 组件 | 版本 |
|---|---|
| JDK | OpenJDK 17.0.21.1 (apt) |
| Android SDK Platform | 35 |
| Build Tools | 34.0.0 / 36.0.0 |
| NDK | 26.3.11579264 |
| CMake | 3.22.1 |
| Eigen | 5.0.0（Gradle 任务自动下载） |
| glslangValidator | 15.1.0 (apt) |
| Gradle | 8.12（wrapper，腾讯云镜像） |

## 构建命令

```bash
./gradlew --console=plain --no-daemon --max-workers=4 \
  -Pcv10Abi=arm64-v8a \
  :src:xrt:targets:openxr_android:packageOutOfProcessRelease
# 产物: src/xrt/targets/openxr_android/build/outputs/apk/outOfProcess/release/*-unsigned.apk
# zipalign -f -P 16 4  → apksigner sign (debug.keystore) → 本 APK
```

BUILD SUCCESSFUL：152 tasks executed。

## 验证结果

- 内置 6 个 native so：`libopenxr_monado.so` / `libopenxr_loader.so` / `libmonado-service.so` / `libcv10-kit-slam.so` / `libcv10-spatial-launcher.so` / `libzxingcpp_android.so`
- controller 交互 profile 实证存在：`/interaction_profiles/google/daydream_controller`、`/interaction_profiles/huawei/controller`、`/input/select/click`
- apksigner v2/v3 验签通过；zipalign 16K 页对齐校验通过
- SHA-256：`ba322e482935ef25a3efe021c0c2fb96583d7d0a229853c0f534cb8c7309c486`

## 边界

沙箱无真机，未做一加 7T / CV10 实机验收。安装与 OpenXR 手柄验证步骤见仓库 `release/OPENXR-验证指南.md`。
