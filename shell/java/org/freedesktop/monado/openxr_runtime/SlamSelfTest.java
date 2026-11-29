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

    private SlamSelfTest() {}
}
