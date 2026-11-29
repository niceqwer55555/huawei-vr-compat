package com.hvr.shell.pose;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.hardware.usb.UsbConstants;
import android.hardware.usb.UsbDevice;
import android.hardware.usb.UsbDeviceConnection;
import android.hardware.usb.UsbEndpoint;
import android.hardware.usb.UsbInterface;
import android.hardware.usb.UsbManager;
import android.os.Build;
import android.app.PendingIntent;
import android.util.Log;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;

/**
 * 6DoF Gaming Kit（12D1:3A09）的 HID 姿态源。
 *
 * <p>这是把项目里 {@code KitProbe} 的「只探测」升级为「可绑定姿态源」的实现，
 * 协议来自 RayforLoy/Monado_CV10 的 {@code Cv10KitReport.Head} / {@code Cv10KitHid}：</p>
 *
 * <ul>
 *   <li>设备 VID=0x12D1 / PID=0x3A09；HID 在 interface 2；</li>
 *   <li>中断 IN 端点，报告 128 字节，内部小端；</li>
 *   <li>头部 IMU：deviceNs @12（u64），
 *       ax/ay/az @23/21/25（i16 × 0.000244 × 9.8），
 *       gx/gy/gz @30/28/32（i16 × 0.07 × π/180）；</li>
 *   <li>该报告同时是「Kit 是否真正在线」的硬证据：能稳定读到 128 字节
 *       且 deviceNs 递增，才判定 6DoF Kit 在位。</li>
 * </ul>
 *
 * <p><b>只提供 3DoF 旋转</b>（isPositionTracked=false）。真正的 6DoF 平移需要
 * 把配套外置 Y8 相机（见 {@code KitCameraProbe}）的左右帧喂进 VIO/SLAM；
 * 本源先把 IMU + 在线识别这条链打通，避免上层继续误判「没有 6DoF 设备」。</p>
 */
public final class Kit6DofSource implements PoseSource, SixDofProvider {

    private static final String TAG = "Kit6DofSource";
    public static final int VENDOR_ID = 0x12D1;
    public static final int PRODUCT_ID = 0x3A09;
    private static final int HID_INTERFACE = 2;
    private static final int REPORT_SIZE = 128;
    private static final int USB_TIMEOUT_MS = 300;
    public static final String ACTION_USB_PERMISSION = "com.hvr.shell.KIT_USB_PERMISSION";

    private final Context context;
    private final HeadPoseFusion fusion = new HeadPoseFusion();

    private volatile boolean running;
    private Thread thread;
    private UsbDeviceConnection connection;
    private UsbEndpoint input;
    /** 最近一次成功解析到的单调设备时钟，用于判断 Kit 是否真的在吐数据。 */
    private volatile long lastDeviceNs;
    private volatile int goodReports;

    public Kit6DofSource(Context context) {
        this.context = context.getApplicationContext();
    }

    /** 找到 3A09 模组（不依赖权限，仅看 VID/PID）。 */
    public static UsbDevice find(Context context) {
        UsbManager usb = (UsbManager) context.getSystemService(Context.USB_SERVICE);
        if (usb == null) return null;
        for (UsbDevice device : usb.getDeviceList().values()) {
            if (device.getVendorId() == VENDOR_ID && device.getProductId() == PRODUCT_ID) {
                return device;
            }
        }
        return null;
    }

    /** 模组是否在位（粗判：只看 USB 枚举，不看权限/数据）。 */
    public static boolean present(Context context) {
        return find(context) != null;
    }

    /** 是否已授权（可打开 HID 读数据）。 */
    public static boolean hasPermission(Context context) {
        UsbDevice device = find(context);
        if (device == null) return false;
        UsbManager usb = (UsbManager) context.getSystemService(Context.USB_SERVICE);
        return usb != null && usb.hasPermission(device);
    }

    /** 请求 USB 权限；回执由 {@link #permissionReceiver()} 捕获。 */
    public void requestPermission() {
        UsbManager usb = (UsbManager) context.getSystemService(Context.USB_SERVICE);
        UsbDevice device = find(context);
        if (usb == null || device == null || usb.hasPermission(device)) return;
        // API 30 的 android.jar 没有 FLAG_MUTABLE 常量，用其数值 0x02000000。
        int flags = Build.VERSION.SDK_INT >= 31 ? 0x02000000 : 0;
        PendingIntent pi = PendingIntent.getBroadcast(context, 0,
                new Intent(ACTION_USB_PERMISSION).setPackage(context.getPackageName()), flags);
        usb.requestPermission(device, pi);
    }

    public static BroadcastReceiver permissionReceiver() {
        return new BroadcastReceiver() {
            @Override
            public void onReceive(Context context, Intent intent) {
                boolean granted = intent.getBooleanExtra(UsbManager.EXTRA_PERMISSION_GRANTED, false);
                Log.i(TAG, "6DoF Kit USB 权限回执: granted=" + granted);
            }
        };
    }

    @Override
    public boolean isAvailable() {
        return hasPermission(context);
    }

    /** 供诊断 UI 显示 Kit 是否真的在吐 IMU（而不只是枚举出来）。 */
    public boolean isStreaming() {
        return goodReports > 8 && lastDeviceNs != 0L;
    }

    public int goodReportCount() {
        return goodReports;
    }

    @Override
    public void start() {
        if (running) return;
        UsbDevice device = find(context);
        if (device == null || !isAvailable()) return;
        UsbEndpoint ep = openHid(device);
        if (ep == null) return;
        input = ep;
        fusion.reset();
        running = true;
        thread = new Thread(this::readLoop, "kit6dof-hid");
        thread.setDaemon(true);
        thread.start();
    }

    /** 打开 interface 2 的 HID 中断 IN 端点，失败返回 null。 */
    private UsbEndpoint openHid(UsbDevice device) {
        UsbManager usb = (UsbManager) context.getSystemService(Context.USB_SERVICE);
        if (usb == null) return null;
        UsbDeviceConnection port = usb.openDevice(device);
        if (port == null) return null;
        for (int i = 0; i < device.getInterfaceCount(); i++) {
            UsbInterface iface = device.getInterface(i);
            if (iface.getInterfaceClass() != UsbConstants.USB_CLASS_HID) continue;
            // Monado 固定 interface 2；其次退化为「任一 HID 且有 INT IN」。
            if (i != HID_INTERFACE && device.getInterfaceCount() > HID_INTERFACE) continue;
            UsbEndpoint in = null;
            for (int j = 0; j < iface.getEndpointCount(); j++) {
                UsbEndpoint ep = iface.getEndpoint(j);
                if (ep.getType() != UsbConstants.USB_ENDPOINT_XFER_INT) continue;
                if (ep.getDirection() == UsbConstants.USB_DIR_IN) in = ep;
            }
            if (in == null) continue;
            if (!port.claimInterface(iface, true) && !port.claimInterface(iface, false)) continue;
            connection = port;
            return in;
        }
        port.close();
        return null;
    }

    private void readLoop() {
        byte[] report = new byte[REPORT_SIZE];
        while (running) {
            int n = connection.bulkTransfer(input, report, report.length, USB_TIMEOUT_MS);
            if (n == REPORT_SIZE) {
                if (parse(report)) {
                    goodReports++;
                    if (goodReports == 1) Log.i(TAG, "6DoF Kit 已确认在线：读到首帧 IMU");
                }
            }
            if (Thread.currentThread().isInterrupted()) break;
        }
    }

    /**
     * 解析 128 字节 HID 报告中的头部 IMU，喂给融合器。
     * 抽成静态方法便于无设备时用日志回放做单元测试。
     *
     * @return 是否为一条有效的、时钟递增的 Kit 报告。
     */
    boolean parse(byte[] report) {
        if (report == null || report.length < REPORT_SIZE) return false;
        ByteBuffer b = ByteBuffer.wrap(report).order(ByteOrder.LITTLE_ENDIAN);
        long deviceNs = b.getLong(12);
        if (deviceNs == 0L || deviceNs <= lastDeviceNs) return false;
        float ax = b.getShort(23) * 0.000244f * -9.8f;
        float ay = b.getShort(21) * 0.000244f * 9.8f;
        float az = b.getShort(25) * 0.000244f * 9.8f;
        float gx = b.getShort(30) * 0.07f * (float) -Math.PI / 180f;
        float gy = b.getShort(28) * 0.07f * (float) Math.PI / 180f;
        float gz = b.getShort(32) * 0.07f * (float) Math.PI / 180f;
        lastDeviceNs = deviceNs;
        // Kit 的 IMU 没有磁力计输出，mag 传 0，融合器会跳过 yaw 磁校正。
        fusion.onImu(ax, ay, az, gx, gy, gz, 0f, 0f, 0f,
                deviceNs / 1_000_000_000.0);
        return true;
    }

    @Override
    public void stop() {
        running = false;
        Thread worker = thread;
        if (worker != null) {
            try {
                worker.join(400L);
            } catch (InterruptedException ignored) {
                Thread.currentThread().interrupt();
            }
        }
        thread = null;
        if (connection != null) {
            try {
                connection.close();
            } catch (Throwable ignored) {
            }
        }
        connection = null;
        input = null;
    }

    @Override
    public void recenter() {
        fusion.recenter();
    }

    @Override
    public boolean isPositionTracked() {
        return false; // 平移需要 Y8 双目 + VIO，当前源只做旋转
    }

    @Override
    public void getPose(Pose out) {
        fusion.getPose(out);
    }

    @Override
    public void predict(Pose out, float deltaSeconds) {
        fusion.predict(out, deltaSeconds);
    }

    @Override
    public String name() {
        return isStreaming() ? "6DoF Kit HID（在线，3DoF）" : "6DoF Kit HID（待授权/无数据）";
    }
}
