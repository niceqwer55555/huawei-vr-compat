# 手柄识别修复：服务端设备列表桥（AIDL）

> 2026-11-30。目标：让一加 7T 上**华为 Unity VR 桌面**能识别出 CF20 手柄
> （消除 `Right controller is not available`）。本文是**从原包解码确认根因后**
> 产出的补丁，附离线构建与真机验收步骤。**真机未验**（沙箱无设备），
> 请勿把"离线构建通过"当成"真机已修好"。

## 1. 根因（解码证据，非推测）

从 `原包/com.huawei.hvrsdkserverapp.apk` 反编译，手柄设备列表的完整链路是：

```
Unity ThirdPartyController.getValidIndices()
  -> VrInteractiveDeviceManager.getCurrentDevices()        [launcherx/hvrframework]
  -> ArvrRuntimeInternalInterface.getCurrentDevices()      [AIDL 跨进程]
  -> service.d.getCurrentDevices() -> service.f.getCurrentDevices()
  -> ArvrRuntimeModuleManager.getCurrentDevices()          [服务端，返回字段 a:List<DeviceInfo>]
```

字段 `a` 由 `ArvrRuntimeModuleManager.i()` 生成，三个设备的 `deviceState`
完全由 `u:[Z` 的 `u[0]/u[1]/u[2]` 决定：

| u 索引 | 设备名 | deviceType | 说明 |
|---|---|---|---|
| u[0] | HUAWEI USB HELMET | 2 | 头显 |
| u[1] | HUAWEI VISUAL CONTROLLER LEFT | 1 | 左手柄 |
| u[2] | HUAWEI VISUAL CONTROLLER RIGHT | 1 | 右手柄 |

`u[]` 唯一写入口是 `setDeviceStatus(IZ)`，而它在 **Java 层没有任何调用点**，
也不在 AIDL 接口里——由 native 层 `initModuleManagerNative()` 之后的华为硬件
事件回调（EMUI 的 USB/HID 设备状态）通过 JNI 置位。高通通用安卓没有这个
native 事件源 → `u[]` 恒为 false → 三个设备 state 恒为 0 → Unity 拿不到
有效控制器。这与 11-26 文档 `§8` 的实测结论完全吻合：CF20 的 GATT 早就连上
（`connected to gatt server`），但 `getValidIndices()` 依赖的设备列表为空。

## 2. 补丁（本仓库新增）

`force_device_list.py`：在 `ArvrRuntimeModuleManager.i()` 里新建 ArrayList
之后强制 `u[0]=u[1]=u[2]=true`，使 `getCurrentDevices()` 返回三个 state=1 的设备。

| 项 | 值 |
|---|---|
| 作用对象 | `com.huawei.hvrsdkserverapp.apk` 的 `classes.dex` |
| 注入点 | `ArvrRuntimeModuleManager.i()`，`iput-object ...->a:Ljava/util/List;` 之后 |
| 注入内容 | `iget-object u:[Z` + 3× `aput-boolean true` |
| 签名 | 统一调试签名 `signing/hvr-compat-debug.jks`（alias `hvrcompat`，口令 android），v2/v3 |
| 增量 | classes.dex +36 字节，其余条目逐字节不变 |

### 离线构建（已在沙箱验证通过）

```bash
python3.11 fix/patches/vrdesktop/force_device_list.py \
    原包/com.huawei.hvrsdkserverapp.apk \
    build/tmp/handle-fix/com.huawei.hvrsdkserverapp.devlist.apk
```

产物与 `SHA256` 同目录。验证：baksmali 复解 `i()` 确认三处 `aput-boolean`
存在、`getCurrentDevices()` 仍返回字段 a、dexdump 结构（608 class / 5951 method）
与原包一致、apksigner v2/v3 验签通过。

## 3. 完整链路：还需要 vrframework 侧两个补丁

服务端列表注入只是**数据源**。要让数据真正从 AIDL 流到 Unity，历史上还定位了
两个前置门槛（脚本已存在，见 11-26 文档）：

| 脚本 | 作用 | 输入依赖 |
|---|---|---|
| `fix_bind_runtime_service.py` | `VrFramework.init()` 里调 `VrParamsRequester.bindRuntimeService()`，否则 `mRuntimeInterface` 恒 null | **真机 pull 的** `hvrframework.dex`（需含 ctrlinit 等前置补丁，md5 `91d493ed` 系列） |
| `fix_device_list_gate.py` | 强制 `getCurrentDeviceList()` 的 `mStatus=3`、`hw6DofHeaderAvailable=true` 门槛 | 同上（含 bindrt 补丁的 dex） |

⚠️ **重要**：这两个脚本的 smali 锚点依赖"真机上已逐层打过补丁"的 dex
（ctrlinit → bindrt → gate 顺序）。原包 `assets/hvrframework.dex`（md5 `9fc23387`）
是未打补丁基线，**锚点不匹配，不能直接喂给这两个脚本**。真机部署时须按
11-26 文档的既有基线继续；本补丁不改动它们的输入约定。

## 4. 真机部署与验收（沙箱无法执行）

1. 备份设备现有 `com.huawei.hvrsdkserverapp`（同证书可直接覆盖）：
   ```
   adb pull /data/app/.../com.huawei.hvrsdkserverapp.apk <backup>
   adb install -r build/tmp/handle-fix/com.huawei.hvrsdkserverapp.devlist.apk
   ```
2. 确认 vrframework 侧三个补丁（ctrlinit / bindrt / gate）按 11-26 文档已部署在
   `/data/local/tmp/orig/hvrframework.dex` 与 `app_SdkLibs/hvrframework.dex`。
3. 重启 VR 桌面，抓取 logcat 过滤：
   ```
   adb logcat | grep -iE "getCurrentDevices|DEVGATE|Right controller|mUsingCtrl|getValidIndices"
   ```
4. 验收判据：
   - `getCurrentDevices()` 返回的列表 size=3，三个设备 state=1；
   - `Right controller is not available` 从 ~570/12s 降到 0；
   - 手柄按键/主页键能进 Unity 桌面（这是最终目标）。

## 5. 如实边界

- **本补丁解决的是"设备列表为空"这一环**，不解决手柄姿态数据来源：CF20 的
  实时旋转/按键走 BLE GATT（vrhandle 的 `AutoScanCompat` 已打通），但 Unity 侧
  的 pose 更新链是否消费这些事件，本补丁无法验证——可能仍停在 3DoF 或需要
  `fix_vrhandle_pose.py`/AIDL 桥进一步对接。
- 桌面渲染卡是另一条线（native `libvrsdk.so` 的 `swapBuffer 5~13ms`，SDK 固有
  每眼 30fps），本补丁**不涉及**渲染。CV10 的三板斧仅在投屏上屏链（shared dex）
  落地，真机未验，见 `docs/VR桌面-保帧落地-Monado三板斧.md`。
- 沙箱无一加 7T + CV10 设备，**所有真机判据均未执行**。
