# 6DoF 识别修复（参照 Monado_CV10）

> 日期：2026-11-29
> 参照：`RayforLoy/Monado_CV10` 的 `Cv10KitCamera.java` / `Cv10KitReport.java` / `Cv10KitHid.java` / `Cv10KitTrackingService.java`
> 关联：`docs/6DoF-为什么没起来.md`、`docs/6DoF-软件栈.md`

## 一、根因（一句话）

**项目此前把 6DoF Kit 判成"Camera2 里没有模组相机"，是因为找错了格式和尺寸。** 按 `YUV_420_888 + 640×480` 找当然找不到；Monado 用真机证明模组实际是 **`LENS_FACING_EXTERNAL` 的 `Y8` / `1280×481` 单色相机**，且 HID 数据在 `12D1:3A09` 的 **interface 2**。

- 头文件里的模块 `12D1:3A09 6DoF Gaming Kit Par-CG012（Omnivision）` 就是它。
- 之前"只有 VideoControl、没有 VideoStreaming → `/dev/video` 无节点"的结论，在**华为私有 HAL 路径**下成立；但 **Camera2 走的是另一条路**（外置 Y8 相机），不需要等 UVC VideoStreaming 节点。这是本次修复的关键认知修正。

## 二、Monado 实测的硬件事实（可直接采纳）

| 项 | 值 | 来源 |
|---|---|---|
| 模组 VID/PID | `0x12D1:0x3A09` | `Cv10KitReport` |
| HID 接口 | interface **2**（HID class，中断 IN 端点） | `Cv10KitReport.HID_INTERFACE` |
| HID 报告长度 | 128 字节，小端 | `Cv10KitHid` |
| 头部 IMU 偏移 | `deviceNs`@12(u64)，acc@23/21/25(i16×0.000244×9.8)，gyro@30/28/32(i16×0.07×π/180) | `Cv10KitReport.Head` |
| 相机 facing | `LENS_FACING_EXTERNAL` | `Cv10KitCamera.find()` |
| 相机格式 | `ImageFormat.Y8` = `0x20203859` | `Cv10KitReport.FRAME_FORMAT` |
| 相机尺寸 | `1280×481` = 左右各 `640×480` + 1 行元数据 | `Cv10KitReport.FRAME_*` |
| 匹配唯一性 | 出现第二路同特征相机即判歧义 | `Cv10KitCamera.find()` |

## 三、本次改动

全部落在可编译的 `shell/` app 模块，新增/修改 8 个文件：

### 新增

| 文件 | 作用 |
|---|---|
| `KitCameraProbe.java` | 按 Y8/1280×481/EXTERNAL 精确识别 6DoF Kit 相机，提供 `find()` 与诊断 `describe()` |
| `pose/Kit6DofSource.java` | 从 3A09 HID interface 2 读 128B 报告 → 解析头部 IMU → 喂 `HeadPoseFusion`；提供 `isStreaming()` 判定 Kit 是否真在线；含 USB 权限请求入口 |

### 修改

| 文件 | 改动 |
|---|---|
| `CapabilityProbe.java` | 新增 `probeKit()`；`conclude()` 采纳 Kit 相机/USB 判据；修正原"无外接相机即不可行"的误判 |
| `AutoPoseSource.java` | 姿态优先级加入 `Kit6DofSource`（在 `TYPE_POSE_6DOF` 之后、`/dev/hwvr1` 之前）；新增兼容旧调用的构造重载 |
| `pose/PoseHub.java` | 构造 `AutoPoseSource` 时传入 `Kit6DofSource` |
| `ShellService.java` | USB receiver 增加 Kit 权限回执 action，收到后 `PoseHub.refresh()` 重选姿态源 |
| `ShellActivity.java` | 硬件诊断对话框加"授权6DoF Kit"按钮 |
| `KitProbe.java` | 订正"Camera2 里没有模组相机"的错误注释，指向 `KitCameraProbe` |

## 四、验证结果

1. **完整编译通过**：`javac -source 8 -target 8 -cp android.jar(API30)` 编译全部 42 个源文件，生成 99 个 class，0 错误。
2. **协议解析单元测试通过**：构造模拟 128B 报告验证 `parse()`：
   - `deviceNs` 递增判定正确；
   - `az ≈ 9.794 m/s²`（1g 重力方向正确）；
   - 重复时间戳被拒绝、递增被接受；
   - 结论 `PASS`。

## 五、仍需真机验证的部分（本环境无设备）

以下必须在一加 7T（SM8150 / Android 11）或原测试机上确认：

1. **相机识别**：打开"硬件诊断"，看 `== 6DoF Kit ==` 段是否出现 `判定=可用 id=X`。
   - 若否，说明该机 Camera2 未暴露外置 Y8 相机（HAL 差异），需看日志里逐相机的 `Y8= / 1280x481=`。
   - 这是 6DoF 能否自研的第一硬指标。
2. **USB 权限**：点"授权6DoF Kit"，允许后 `Kit6DofSource.isStreaming()` 是否变 true（日志出现"读到首帧 IMU"）。
3. **姿态源切换**：授权后 `PoseHub` 是否从手机 IMU 切到"6DoF Kit HID（在线，3DoF）"。
4. **6DoF 平移**：当前 `Kit6DofSource` 只做 3DoF（旋转）。真正的 6DoF 需要把 `KitCameraProbe` 找到的左右 640×480 帧喂进 VIO/SLAM（`libarvr_slam.so` 或自建），这是下一步；本修复先把"识别 + IMU 通路"打通，消除上层误判。

## 六、边界与注意

- 本修复**不依赖**华为 VR 服务 / `hivrar` HAL / root，纯标准 Android API（Camera2 + UsbManager），与系统版本无关。
- Monado 的 `Cv10KitSlam`（`libarvr_slam.so`）需要用户自行导入 ARM64 库，且其在 Fold7 上是"实验性、待真机验收"状态；本修复未引入该库，避免过度承诺。
- `Kit6DofSource` 的 gyro 符号/比例沿用 Monado `Head`（已在其 Fold7 上验证转头方向）；若实机转头方向相反，翻转 `gx/gy/gz` 符号即可。
