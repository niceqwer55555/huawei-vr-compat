package com.hvr.shell;

import android.content.Context;
import android.hardware.camera2.CameraAccessException;
import android.hardware.camera2.CameraCharacteristics;
import android.hardware.camera2.CameraManager;
import android.hardware.camera2.params.StreamConfigurationMap;
import android.util.Size;

import java.util.Arrays;

/**
 * 6DoF Gaming Kit（12D1:3A09，Omnivision OV580）的精确相机识别。
 *
 * <p>背景：本项目早期结论是「Camera2 里没有模组相机，6DoF 只能走华为私有 HAL」。
 * 该结论已被 RayforLoy/Monado_CV10 的真实实现推翻——它证明 Camera2 里确实有
 * 一路外置单色相机，只是格式/尺寸与我们之前找的不一样：</p>
 *
 * <ul>
 *   <li>{@code LENS_FACING_EXTERNAL}（外接摄像头）；</li>
 *   <li>格式 {@code ImageFormat.Y8}（0x20203859，单通道 8-bit 灰度）；</li>
 *   <li>尺寸 1280×481 —— 宽度 1280 = 左右两路 640 像素并排，高 480 图像 + 1 行元数据；</li>
 *   <li>唯一匹配：出现第二路同特征相机即判为歧义（返回 null）。</li>
 * </ul>
 *
 * <p>参考实现：Monado_CV10 {@code Cv10KitCamera.find()} / {@code Cv10KitReport}。</p>
 */
final class KitCameraProbe {

    /** 6DoF Kit 相机帧格式：ImageFormat.Y8。 */
    static final int FRAME_FORMAT = 0x20203859;
    /** 外屏/相机合成帧：左右各 640×480 + 1 行元数据。 */
    static final int FRAME_WIDTH = 1280;
    static final int FRAME_HEIGHT = 481;
    static final int EYE_WIDTH = FRAME_WIDTH / 2;   // 640
    static final int EYE_HEIGHT = FRAME_HEIGHT - 1; // 480

    private KitCameraProbe() {
    }

    /**
     * 找出唯一的 6DoF Kit 外置 Y8 相机 id。
     *
     * @return 相机 id；没有或出现多个歧义匹配时返回 {@code null}。
     */
    static String find(Context context) throws CameraAccessException {
        CameraManager manager = (CameraManager) context.getSystemService(Context.CAMERA_SERVICE);
        if (manager == null) return null;
        String found = null;
        for (String id : manager.getCameraIdList()) {
            CameraCharacteristics flags = manager.getCameraCharacteristics(id);
            Integer facing = flags.get(CameraCharacteristics.LENS_FACING);
            if (facing == null || facing != CameraCharacteristics.LENS_FACING_EXTERNAL) continue;
            StreamConfigurationMap streams =
                    flags.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP);
            Size[] sizes = streams == null ? null : streams.getOutputSizes(FRAME_FORMAT);
            if (sizes == null || !Arrays.asList(sizes).contains(new Size(FRAME_WIDTH, FRAME_HEIGHT))) {
                continue;
            }
            if (found != null) return null; // 歧义：不止一路匹配
            found = id;
        }
        return found;
    }

    /** 供诊断 UI 使用的逐相机描述，说明每一路为什么匹配/不匹配。 */
    static String describe(Context context) {
        StringBuilder out = new StringBuilder();
        CameraManager manager = (CameraManager) context.getSystemService(Context.CAMERA_SERVICE);
        if (manager == null) return "  无 CameraManager\n";
        try {
            int external = 0, y8 = 0;
            for (String id : manager.getCameraIdList()) {
                CameraCharacteristics flags = manager.getCameraCharacteristics(id);
                Integer facing = flags.get(CameraCharacteristics.LENS_FACING);
                boolean isExternal = facing != null
                        && facing == CameraCharacteristics.LENS_FACING_EXTERNAL;
                if (isExternal) external++;
                boolean hasY8 = false, hasSize = false;
                StreamConfigurationMap streams =
                        flags.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP);
                if (streams != null) {
                    Size[] sizes = streams.getOutputSizes(FRAME_FORMAT);
                    if (sizes != null) {
                        hasY8 = sizes.length > 0;
                        for (Size s : sizes) {
                            if (s.getWidth() == FRAME_WIDTH && s.getHeight() == FRAME_HEIGHT) {
                                hasSize = true;
                                break;
                            }
                        }
                    }
                }
                boolean match = isExternal && hasY8 && hasSize;
                if (match) y8++;
                out.append("  #").append(id)
                        .append(" facing=").append(isExternal ? "EXTERNAL" : String.valueOf(facing))
                        .append(" Y8=").append(hasY8)
                        .append(" 1280x481=").append(hasSize)
                        .append(match ? "  <== 6DoF Kit 相机 ✓" : "")
                        .append('\n');
            }
            String id;
            try {
                id = find(context);
            } catch (CameraAccessException e) {
                id = null;
            }
            out.append("  外接相机数=").append(external)
                    .append("，精确匹配 6DoF Kit 数=").append(y8)
                    .append("，判定=").append(id != null ? ("可用 id=" + id) : "不可用")
                    .append('\n');
        } catch (Throwable error) {
            out.append("  枚举失败：").append(error).append('\n');
        }
        return out.toString();
    }
}
