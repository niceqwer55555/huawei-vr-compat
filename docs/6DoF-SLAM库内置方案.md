# 6DoF SLAM 库内置方案（免手动导入）

> 更新日期：2026-11-29
> 状态：代码实现 + 静态/编译验证完成；**真机 6DoF 位姿未验收**（无 ARM64 设备/眼镜模组）

## 1. 结论先行：库从哪来、固件/网上有没有

| 问题 | 答案 |
|---|---|
| SLAM 库从哪获取 | 华为私有库 `libarvr_slam.so`，唯一可靠来源是原厂 `com.huawei.hvrsdkserverapp.apk` 的 `assets/arm64-v8a/` |
| 固件里有没有 | 有，但不在系统分区，而在独立的"华为 VR SDK 服务"APK 内。项目 `原包/com.huawei.hvrsdkserverapp.apk`（64MB）已含全部所需库 |
| 网上有没有 | 无公开分发渠道。Monado 作者明确要求用户自行从原厂 APK 导入；仅能搜到开发教程和 Steam PC 版 `arvr_slam.dll`（非 ARM64） |
| 一加 7T 官方 OTA 里有没有 | 没有。那是高通 OxygenOS，不含华为 VR SDK 私有库 |

## 2. 关键事实

- `libarvr_slam.so` 是 ARM64、导出 `GetSlamInterface`、只依赖系统库（android/log/EGL/GLESv3/z/dl/m/c）——**头部 SLAM 主库自包含**，不依赖 HiAI 那一组。
- 项目内 APK 解出的库 SHA-256 与 Monado 源码硬编码的期望值**逐字节一致**：`2268ff5e2b26e67da395af6c57980f15f23e6199c4cb942d5fb959b3eb9b46a9`。另外 6 个 HiAI/VR6Dof 依赖库也全部匹配。
- 因此本项目直接采用这份已验证的库，无需再找其他来源。

## 3. 做了什么（免导入）

1. **库内置**：从 `原包/com.huawei.hvrsdkserverapp.apk` 提取 10 个 ARM64 库到 `native/arm64-v8a/`（含 libarvr_slam.so 主库 + libVR6Dof/hiai 等，头部 SLAM 只需主库，其余为后续手柄 6DoF 预留）。
2. **JNI 桥内置**：把 Monado 的 `cv10_kit_slam.cpp`（GPL-3.0）纳入 `shell/jni/`，用 NDK 交叉编译成 `libcv10-kit-slam.so`。该桥按已验证 ABI `dlopen` 主库并调用 `GetSlamInterface()`。
3. **加载器改造**：`Cv10KitSlam.module()` 优先从 APK 安装后的 `nativeLibraryDir` 取库（安装即解压，无需手动选文件），SHA-256 校验保留；`filesDir` 导入路径作为回退。
4. **打包链**：`build/build-app.sh` 在签名前把 `native/arm64-v8a/*.so` 以 stored 方式注入 APK 的 `lib/arm64-v8a/`，`zipalign -p 4` 做页对齐。
5. **自检入口**：UI 新增"SLAM自检"按钮 + 硬件诊断报告追加 SLAM 库状态。公开门面 `SlamSelfTest`：
   - `checkLibrary()`：库路径/存在性/哈希/ABI 静态检查（任何设备可跑）。
   - `runEngine()`：加载桥 → dlopen 主库 → init/start → 送合成 IMU + 空白双目帧，验证 ABI 与依赖链完整。
6. **CI**：`.github/workflows/build.yml` 增加 `ndk;26.3.11579264` 安装 + 桥编译步骤，产物 APK 自动含 so。

## 4. 验证结果

- **Java 编译**：48 源文件 → 124 class，0 错误（API 30 android.jar，source/target 8）。含新搬入的 4 个 Monado 类 + `SlamSelfTest` 门面。
- **库完整性**：10 个 so 全部提取，SHA-256 与 Monado 期望的 7 个全部吻合。
- **ABI 符号**：`libarvr_slam.so` = ELF aarch64、导出 `GetSlamInterface`（`nm -D` 确认）、NEEDED 仅系统库。
- **JNI 桥编译**：✅ NDK r26c 交叉编译成功，`libcv10-kit-slam.so` 69KB ARM64，导出 10 个 JNI 符号（nativeOpen/Imu/Stereo/Pose/Close × Slam/Hands），与 Java 声明一一对应。
- **完整 APK 打包**：✅ 23.7MB，11 个 so（10 原厂库 + 1 JNI 桥）全部注入 `lib/arm64-v8a/`；`zipalign -c -p 4` 通过（so 页对齐）、apksigner v2+v3 验签通过、dex 含全部 SLAM 类；APK 内 `libarvr_slam.so` 哈希与期望逐字节一致。
- **离线参数生成**：`Cv10KitSlamParameters.encode()` 原样搬自 Monado（Fold7 协议向量已验证）。

## 5. 真机待验（无法在沙箱完成）

沙箱无 ARM64 设备、无眼镜模组、无 Y8 相机，以下必须在真机确认：

1. 安装内置 APK 后，硬件诊断里"6DoF SLAM 内置库"是否显示"存在: 是 / 校验: 通过"。
2. 点"SLAM自检"：桥能否 dlopen 主库、引擎能否 init/start 并接受 6 条 IMU + 2 帧空白双目。
3. 插上 6DoF Kit（`12D1:3A09`）、授权 USB、Camera2 能否打开 `LENS_FACING_EXTERNAL / Y8 / 1280×481` 相机。
4. 读定位器校准 → 生成真实 `slam-params.bin` → 送真实 IMU + 双目 → 观察是否有有效位姿输出。

> 说明：步骤 2 的空白帧自检**不会产生有效位姿**（这是预期），只证明"库能加载、引擎能跑"。真正 6DoF 平移必须有真实双目+IMU，见步骤 3-4。Monado 作者也标注"Fold7 的外接 Y8、HiAI 和有效 OpenXR 位姿待验证"。

## 6. 相关文件

- `native/arm64-v8a/*.so`：内置库（10 个）
- `shell/jni/cv10_kit_slam.cpp`：JNI 桥源码
- `shell/java/org/freedesktop/monado/openxr_runtime/`：Cv10KitSlam / Cv10KitReport / Cv10KitCalibration / Cv10KitSlamParameters / SlamSelfTest
- `build/build-slam-bridge.sh`：桥编译脚本
- `build/build-app.sh`：APK 打包（含注入 so）
- `.github/workflows/build.yml`：CI 自动编译
