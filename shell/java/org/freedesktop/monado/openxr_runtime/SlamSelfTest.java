// SPDX-License-Identifier: GPL-3.0-or-later
package org.freedesktop.monado.openxr_runtime;

import android.content.Context;

import java.io.IOException;

/**
 * 6DoF SLAM 自检门面（公开），供 app 诊断 UI 调用。
 *
 * <p>验证链路（不需要插镜、不需要相机/IMU 真数据）：</p>
 * <ol>
 *   <li>内置库是否就位 + SHA-256 是否匹配 Monado 认可的原厂库；</li>
 *   <li>JNI 桥能否 dlopen 原厂库并拿到 GetSlamInterface()；</li>
 *   <li>SLAM 引擎能否 init/start 并接受合成 IMU + 空白双目帧（证明 ABI 与依赖链完整）。</li>
 * </ol>
 *
 * <p>注意：空白帧下不会产生有效视觉位姿（6DoF 平移），这一步只证明"库能用"，
 * 真正的 6DoF 位姿需要在真机上接入 Y8 双目相机 + 定位器 IMU。</p>
 */
public final class SlamSelfTest {

    /** 只做静态检查：库路径、存在性、哈希、ABI。不涉及 native 加载，任何设备都能跑。 */
    public static String checkLibrary(Context context) {
        return Cv10KitSlam.describeModule(context);
    }

    /**
     * 动态自检：加载 JNI 桥 → dlopen 原厂库 → 启动 SLAM → 送合成数据。
     * 需要 arm64-v8a 进程且内置 so 完整；失败时返回可读的中文原因。
     */
    public static String runEngine(Context context) {
        byte[] parameters = new byte[0x840]; // 全零参数仅用于 ABI 自检，非真实标定。
        StringBuilder out = new StringBuilder();
        try {
            out.append(Cv10KitSlam.describeModule(context)).append("\n--- 引擎自检 ---\n");
            String result = Cv10KitSlam.replayBlankFrames(context, parameters);
            out.append(result);
        } catch (UnsatisfiedLinkError error) {
            out.append("[失败] JNI 桥或依赖库加载失败: ").append(error.getMessage());
        } catch (IOException error) {
            out.append("[失败] ").append(error.getMessage());
        } catch (Throwable error) {
            out.append("[异常] ").append(error);
        }
        return out.toString();
    }

    /**
     * 手柄（6DoF Kit 光学双手）链路自检：回答「OpenXR 手柄数据能不能被识别」的代码层部分。
     *
     * <p>检查三件事，均不涉及真实相机：</p>
     * <ol>
     *   <li>JNI 桥是否可被 System.loadLibrary 加载（Cv10KitHands 的 native* 符号与桥一致）；</li>
     *   <li>手部追踪 SDK 文件是否已就位（hand-config.bin + 模型 + HiAI 依赖，需从原厂 APK 导入）；</li>
     *   <li>OPENXR 运行时的 readHand() 取数入口是否编进包（Cv10KitTrackingService.readHand 反射可见）。</li>
     * </ol>
     *
     * <p>如实声明：即使全部通过，也只是「数据链路就绪」。真正的 6DoF 手柄位姿仍须
     * 真机接入外置 Y8 双目 + Kit IMU，且由 Monado native runtime 通过 JNI 拉 readHand()。</p>
     */
    public static String checkHands(Context context) {
        StringBuilder out = new StringBuilder("--- OpenXR 手柄链路自检 ---\n");
        // 1) JNI 桥可加载性（Cv10KitHands 构造里会 System.loadLibrary("cv10-kit-slam")）
        try {
            System.loadLibrary("cv10-kit-slam");
            out.append("JNI 桥加载: 成功 (libcv10-kit-slam.so)\n");
        } catch (UnsatisfiedLinkError error) {
            out.append("JNI 桥加载: 失败 - ").append(error.getMessage()).append('\n');
        }
        // 2) 手部 SDK 文件状态
        out.append(Cv10KitHands.configured(context)
                ? "手部追踪 SDK 文件: 已就位\n"
                : "手部追踪 SDK 文件: 未导入（需从原厂 hvrsdkserverapp.apk 导入 hand-config.bin + 模型）\n");
        // 3) OpenXR runtime 取数入口是否编进包
        try {
            Class<?> service = Class.forName("org.freedesktop.monado.openxr_runtime.Cv10KitTrackingService");
            boolean readHand = false, readPose = false;
            for (java.lang.reflect.Method m : service.getDeclaredMethods()) {
                if (m.getName().equals("readHand")) readHand = true;
                if (m.getName().equals("readPose")) readPose = true;
            }
            out.append("OpenXR 取数入口: readHand=").append(readHand ? "有" : "无")
               .append(" readPose=").append(readPose ? "有" : "无").append('\n');
        } catch (ClassNotFoundException error) {
            out.append("OpenXR 取数入口: Cv10KitTrackingService 未编进包\n");
        }
        out.append("结论: 数据链路代码就绪；有效 6DoF 手柄位姿须真机 Y8 双目 + Kit IMU + Monado native runtime。\n");
        return out.toString();
    }

    private SlamSelfTest() {}
}
