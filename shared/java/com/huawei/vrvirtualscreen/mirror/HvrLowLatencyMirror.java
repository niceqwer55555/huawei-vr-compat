package com.huawei.vrvirtualscreen.mirror;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.PixelFormat;
import android.os.Build;
import android.util.Log;
import android.view.Display;
import android.view.Surface;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowManager;

import android.opengl.EGL14;
import android.opengl.EGLDisplay;
import android.opengl.EGLSurface;

/**
 * 投屏上屏链的「不降帧低延迟」三板斧，AOSP 标准 API 实现。
 *
 * <p>来自 Monado_CV10 在华为 VR Glass 上的实测：外屏 MAILBOX 呈现 +
 * 外屏锁 90Hz + 主屏 1px pulse 保持高刷，把「就绪→呈现」中位数从
 * 27.5ms 降到 10.3ms，<b>帧数不变</b>。GLSurfaceView 没有 Vulkan 的
 * MAILBOX present mode，用等价的三件事替代：</p>
 * <ol>
 *   <li>{@link #tuneSurface(Surface, Display)}：外屏 Surface 锁 90Hz
 *       （{@code setFrameRate(FIXED_SOURCE)}），并关掉 EGL swap 的 vsync 等待、
 *       打开前缓冲自动刷新，减少每帧合成/拷贝开销；</li>
 *   <li>{@link #bestModeId(Display)}：给外屏窗口选最高刷的 Display.Mode；</li>
 *   <li>{@link PrimaryPulse}：主屏放一个 1px 持续 invalidate 的 view，
 *       防止系统把主屏降到 60Hz——MediaProjection 的源帧率低了，
 *       端到端延迟照样高。</li>
 * </ol>
 *
 * <p>全部有 API 级别守卫和 try/catch：不支持的设备上自动降级为原行为，
 * 不会导致投屏失败。本类不依赖任何华为私有接口，也不需要 root。</p>
 */
public final class HvrLowLatencyMirror {

    private static final String TAG = "HvrLowLatencyMirror";

    /** 目标外屏刷新率。VR Glass CV10 面板 90Hz。 */
    public static final float TARGET_HZ = 90f;

    /** EGL_ANDROID_front_buffer_auto_refresh 扩展枚举值。 */
    private static final int EGL_FRONT_BUFFER_AUTO_REFRESH_ANDROID = 0x3140;

    private HvrLowLatencyMirror() {
    }

    /**
     * 在 GL 线程的 {@code onSurfaceCreated} 里调用。
     *
     * @param surface 承载外屏画面的 Surface（GLSurfaceView 的 holder surface）
     * @param display 外屏；为 null 时只做 EGL 低延迟，不锁帧率
     */
    public static void tuneSurface(Surface surface, Display display) {
        requestExternalRate(surface, display);
        tuneEgl();
    }

    /** 只请求外屏固定 90Hz；API 30+ 才有 setFrameRate。 */
    private static void requestExternalRate(Surface surface, Display display) {
        if (surface == null || display == null || !surface.isValid()) {
            return;
        }
        if (display.getDisplayId() == Display.DEFAULT_DISPLAY) {
            return;
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            return;
        }
        try {
            // 两参数重载在 API 30 就存在；CHANGE_FRAME_RATE_ALWAYS 是 API 31，
            // 这里不传，避免用 platform-30 编译时找不到方法。
            surface.setFrameRate(TARGET_HZ, Surface.FRAME_RATE_COMPATIBILITY_FIXED_SOURCE);
            Log.i(TAG, "外屏 #" + display.getDisplayId() + " 请求固定 " + TARGET_HZ + "Hz");
        } catch (Throwable error) {
            Log.w(TAG, "setFrameRate 不可用（自动降级）: " + error);
        }
    }

    /** 关 EGL swap 的 vsync 等待 + 打开前缓冲自动刷新。失败静默降级。 */
    private static void tuneEgl() {
        try {
            // GLSurfaceView 用的是底层同一个 EGL display/context，EGL14 可互操作。
            EGLDisplay dpy = EGL14.eglGetCurrentDisplay();
            EGLSurface win = EGL14.eglGetCurrentSurface(EGL14.EGL_DRAW);
            if (dpy == null || win == EGL14.EGL_NO_SURFACE) {
                return;
            }
            // eglSwapInterval(0)：swap 不等 vsync，降低呈现延迟。
            EGL14.eglSwapInterval(dpy, 0);
            // 前缓冲自动刷新：合成器在 buffer 更新时直接刷新，少一次拷贝。
            EGL14.eglSurfaceAttrib(dpy, win, EGL_FRONT_BUFFER_AUTO_REFRESH_ANDROID, 1);
            while (EGL14.eglGetError() != EGL14.EGL_SUCCESS) {
                // 清掉不支持的扩展留下的错误位，避免影响后续 GL 调用。
            }
            Log.i(TAG, "EGL 低延迟已配置（swapInterval=0, front-buffer-auto-refresh）");
        } catch (Throwable error) {
            Log.w(TAG, "EGL 低延迟配置失败（自动降级）: " + error);
        }
    }

    /**
     * 选外屏刷新率最高的 Display.Mode 的 id，用于窗口
     * {@code preferredDisplayModeId}。没有可选 mode 时返回 0（不改）。
     */
    public static int bestModeId(Display display) {
        if (display == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
            return 0;
        }
        try {
            Display.Mode[] modes = display.getSupportedModes();
            Display.Mode best = null;
            float bestHz = 0f;
            if (modes != null) {
                for (Display.Mode mode : modes) {
                    float hz = mode.getRefreshRate();
                    if (hz > bestHz) {
                        bestHz = hz;
                        best = mode;
                    }
                }
            }
            if (best != null) {
                Log.i(TAG, "外屏最高刷 mode=" + best.getModeId()
                        + " hz=" + bestHz + " " + best.getPhysicalWidth()
                        + "x" + best.getPhysicalHeight());
                return best.getModeId();
            }
        } catch (Throwable error) {
            Log.w(TAG, "读取 Display.Mode 失败: " + error);
        }
        return 0;
    }

    /**
     * 主屏 1px pulse：持续重绘一个极小 view，让系统不要把主屏降到 60Hz。
     * MediaProjection 从主屏抓源，源帧率低会直接抬高端到端延迟。
     */
    public static final class PrimaryPulse extends View {
        private boolean live = true;
        private boolean alternate;

        public PrimaryPulse(Context context) {
            super(context);
            setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
            setFocusable(false);
            setClickable(false);
        }

        private boolean canDraw() {
            return live && isAttachedToWindow() && isShown()
                    && getWindowVisibility() == VISIBLE;
        }

        @Override
        public void onVisibilityAggregated(boolean visible) {
            super.onVisibilityAggregated(visible);
            if (visible && canDraw()) {
                postInvalidateOnAnimation();
            }
        }

        @Override
        protected void onDraw(Canvas canvas) {
            if (!canDraw()) {
                return;
            }
            canvas.drawColor(alternate ? 0xff181818 : 0xff101010);
            alternate = !alternate;
            postInvalidateOnAnimation();
        }

        public void stop(WindowManager manager) {
            live = false;
            if (manager != null) {
                try {
                    manager.removeView(this);
                } catch (Throwable ignored) {
                    // 视图可能已经不在窗口里。
                }
            }
        }
    }

    /**
     * 在主屏（默认 display）加一个 1px pulse。用 APPLICATION_OVERLAY，
     * 与投屏本身同权限；失败时返回 null 并静默降级。
     */
    public static View startPrimaryPulse(Context context) {
        try {
            WindowManager manager =
                    (WindowManager) context.getSystemService(Context.WINDOW_SERVICE);
            if (manager == null) {
                return null;
            }
            PrimaryPulse pulse = new PrimaryPulse(context);
            int type = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
                    ? WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
                    : WindowManager.LayoutParams.TYPE_PHONE;
            WindowManager.LayoutParams lp = new WindowManager.LayoutParams(1, 1, type,
                    WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
                            | WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE
                            | WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
                    PixelFormat.TRANSLUCENT);
            lp.gravity = 0;
            manager.addView(pulse, lp);
            pulse.postInvalidateOnAnimation();
            Log.i(TAG, "主屏 1px pulse 已启动");
            return pulse;
        } catch (Throwable error) {
            Log.w(TAG, "主屏 pulse 启动失败（自动降级）: " + error);
            return null;
        }
    }

    /** 移除主屏 pulse。 */
    public static void stopPrimaryPulse(Context context, View pulse) {
        if (pulse == null) {
            return;
        }
        try {
            WindowManager manager =
                    (WindowManager) context.getSystemService(Context.WINDOW_SERVICE);
            if (pulse instanceof PrimaryPulse) {
                ((PrimaryPulse) pulse).stop(manager);
            } else if (manager != null) {
                manager.removeView(pulse);
            }
            Log.i(TAG, "主屏 1px pulse 已移除");
        } catch (Throwable error) {
            Log.w(TAG, "移除主屏 pulse 失败: " + error);
        }
    }
}
