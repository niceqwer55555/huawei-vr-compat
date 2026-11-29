# 华为 VR 手柄识别修复 APK（换芯框架线 · 自动 BLE 扫描版）

> 针对你真机跑的**华为换芯框架路线**，`com.huawei.vrhandle` 的补丁版。
> 解决"手柄识别不到 / 连不上 / 一直提示开启蓝牙"的根因。

## 这个 APK 修了什么

仓库 `fix/patches/vrdesktop/apply_vrhandle_allfix.sh` 已经写好了完整修复，但只能在 Windows + 真机 adb 下跑。本次把它在 Linux 沙箱**离线重建**（直接从仓库原包打补丁），修复内容：

| 修复 | 根因 | 补丁手段 |
|---|---|---|
| **开机自动 BLE 扫描** | `VRHandleService` 只有"重连已入库设备"路径，`mDeviceInfoList=0` 时直接跳过；**没有任何扫描入口**，扫描逻辑全在配对页 UI 里 | 注入 `AutoScanCompat`，由 Service 的 `onCreate`/`onStartCommand` 两处 kick 触发 BLE 扫描；扫到设备走原有 `onDeviceFound` 入库+连接 |
| **后台定位权限** | vrhandle `targetSdk=31` 跑 Android 11，"仅在使用时允许"的定位拦掉后台 Service 的扫描结果（`Permission denial: Need ACCESS_FINE_LOCATION`） | Manifest 补声明 `ACCESS_BACKGROUND_LOCATION`，安装后 `pm grant` 授"始终允许" |
| **扫描时机** | 直接在 `onCreate` 扫会被蓝牙栈判成后台 | `Handler.postDelayed(3s)` 等 `startForeground` 之后；60s 节流 + try/catch |
| **私有类崩溃** | 打开手柄 OTA 页调 `ActionBarEx`（AOSP 无此类）；GATT 回调里 `ReporterFactory` 读 `BuildEx.VERSION` | 注入 `ActionBarEx` / `BuildEx` / `BuildEx$VERSION` 零依赖桩类 |

借鉴点：Monado CV10 的 `Cv10ControllerActivity` 用标准 BLE（`BluetoothLeScanner`/`BluetoothGatt`）+ 按 SDK 分层申请权限，绕开华为私有 nearbysdk——本补丁走的正是同一思路（用 vrhandle 自带 BLE 栈 + 标准定位权限，不依赖华为 Nearby）。

## 产物

- `com.huawei.vrhandle-autoscan.apk`（8.8 MB）
- 签名：**统一调试签名** `hvr-compat-debug.jks`（换芯框架七包同签名，与框架其他包一致）
- targetSdk 31 / minSdk 26 → v2 签名足够（Android 8+ 全支持）
- SHA-256：`0e056b7125e727660c5949fa43498f639b1c1118439fd78a3d65cfc78875c879`

## 验证（已做）

- apksigner v2 验签通过、zipalign 页对齐通过
- dex 含 `AutoScanCompat`（3 处标记）+ `auto BLE scan` 日志串
- dex 用 baksmali-fat 复解成功（5393 smali，`AutoScanCompat.smali` 就位）→ ART 可正常识别
- Manifest 二进制含 `ACCESS_BACKGROUND_LOCATION`（UTF-16LE）
- dex/Manifest 替换时"其余 859/859 条目逐字节一致"

## 安装（真机上执行）

```bash
# 1. 替换原包（签名不同需先卸载，或用 -r 覆盖；注意备份）
adb install -r com.huawei.vrhandle-autoscan.apk

# 2. 授后台定位（纯后台扫描的关键，"始终允许"）
adb shell pm grant com.huawei.vrhandle android.permission.ACCESS_FINE_LOCATION
adb shell pm grant com.huawei.vrhandle android.permission.ACCESS_COARSE_LOCATION
adb shell pm grant com.huawei.vrhandle android.permission.ACCESS_BACKGROUND_LOCATION
adb shell appops set com.huawei.vrhandle android:fine_location allow
adb shell appops set com.huawei.vrhandle android:coarse_location allow
adb shell appops set com.huawei.vrhandle android:bluetooth_scan allow
adb shell cmd deviceidle whitelist +com.huawei.vrhandle

# 3. 触发扫描并验收
adb shell logcat -c
adb shell am force-stop com.huawei.vrhandle
adb shell am start-foreground-service -n com.huawei.vrhandle/.service.VRHandleService -a com.huawei.vrservice.ACTION_RECONNECT_MSG
sleep 22
adb shell logcat -d | grep -E 'AutoScanCompat|mDeviceInfoList size|CF20'
```

**通过标准**：出现 `kick: schedule BLE scan` + `run: auto BLE scan` + `startScan`，且**没有** `ACCESS_FINE_LOCATION` 权限拒绝；`mDeviceInfoList size` 从 0 → 1、出现 `CF20`/`connectGatt` = 手柄已入库并连接。

若一直 `size=0` 且无权限拒绝日志：手柄当前没在 BLE 广播，按一下手柄电源键唤醒、别让它连着别的设备，下一轮 60s 内自动扫到。

## 边界

- 沙箱无真机，以上是**代码/编译层修复 + 离线重建验证**，BLE 实际扫到 CF20、Unity 拿到控制器数据仍需你在真机按上面步骤验收。
- 这是手柄识别链的第 1-3 环（扫描/权限/连接）。若真机出现 `Unity_HVRController: Right controller is not available`，那是第 4 环（`VrInteractiveDeviceManager` 设备列表门槛），仓库另有 `fix_device_list_gate.py` 验证性补丁，需真机确认 AIDL 返回设备 state 后再决定是否启用。
- 回退：卸载本包，重装原厂 `原包/com.huawei.vrhandle.apk`。
