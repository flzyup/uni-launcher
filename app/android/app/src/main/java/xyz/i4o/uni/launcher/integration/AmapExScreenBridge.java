package xyz.i4o.uni.launcher.integration;

import android.content.Context;
import android.content.Intent;

/**
 * Control helper for AMap Auto's native DCY11 external-screen projection
 * discovered in {@code AmapAuto.apk -> assets/res/HmiRes/MultipleScreen.json}.
 *
 * <p>Bytecode-verified surfaces built into IP753 AMap Auto:
 * <ul>
 *   <li>{@code LargeScreenSurfaceDCY11} ({@link #WINDOW_LARGE_DCY11} = 1001):
 *       native 1920x720 pure map ({@code IsUiVisiable=0}, {@code IsSeparateRender=1},
 *       {@code SurfaceRenderType=1}, {@code Fps=6}, {@code Dpi=133}).</li>
 *   <li>{@code WidgetSurfaceDCY11} ({@link #WINDOW_WIDGET_DCY11} = 1002):
 *       native 610x830 pure map ({@code IsUiVisiable=0}, {@code Fps=6}, {@code Dpi=133}).</li>
 * </ul>
 * Controlled via {@code AUTONAVI_STANDARD_BROADCAST_RECV} with {@code KEY_TYPE=30800}
 * ({@code ExScreenOperaModel}) and {@code KEY_TYPE=30801} ({@code ExScreenRenderModel}).
 *
 * <p>Note: AMap renders {@code LargeScreenSurfaceDCY11} as a system {@code Presentation}
 * on displays carrying {@code DISPLAY_CATEGORY_PRESENTATION} (e.g. HDMI display 1).
 * Exact {@code operateType} polarity and Z-order layering under {@code FeatureScreenPresentation}
 * must be confirmed on a live car before enabling automatically by default.
 */
public final class AmapExScreenBridge {
    public static final String ACTION_RECV = "AUTONAVI_STANDARD_BROADCAST_RECV";
    public static final String KEY_TYPE = "KEY_TYPE";
    public static final String KEY_WINDOW = "EXTSCREEN_WINDOW_INFO";
    public static final String KEY_MODE = "EXTSCREEN_MODE_INFO";
    public static final String KEY_OPERATE = "EXTSCREEN_OPERATE_TYPE";
    public static final String KEY_STATUS = "EXTSCREEN_STATUS_INFO";

    public static final int PROTOCOL_EX_SCREEN_OPERA = 30800;
    public static final int PROTOCOL_EX_SCREEN_RENDER = 30801;

    public static final int WINDOW_LARGE_DCY11 = 1001;  // 1920x720, IsUiVisiable=0
    public static final int WINDOW_WIDGET_DCY11 = 1002; // 610x830,  IsUiVisiable=0

    public static final int MODE_CRUISE = 0;
    public static final int MODE_GUIDE = 1;

    public static final int OPERATE_OPEN = 0;
    public static final int OPERATE_CLOSE = 1;

    private AmapExScreenBridge() {}

    /** Builds a bytecode-verified {@code KEY_TYPE=30800} intent without sending it. */
    public static Intent buildOperateIntent(int windowId, int screenMode, int operateType) {
        Intent intent = new Intent(ACTION_RECV);
        intent.putExtra(KEY_TYPE, PROTOCOL_EX_SCREEN_OPERA);
        intent.putExtra(KEY_WINDOW, windowId);
        intent.putExtra(KEY_MODE, screenMode);
        intent.putExtra(KEY_OPERATE, operateType);
        return intent;
    }

    /** Builds a bytecode-verified {@code KEY_TYPE=30801} render-status intent without sending it. */
    public static Intent buildRenderIntent(int windowId, int screenMode, int status) {
        Intent intent = new Intent(ACTION_RECV);
        intent.putExtra(KEY_TYPE, PROTOCOL_EX_SCREEN_RENDER);
        intent.putExtra(KEY_WINDOW, windowId);
        intent.putExtra(KEY_MODE, screenMode);
        intent.putExtra(KEY_STATUS, status);
        return intent;
    }

    public static void requestLargeMap(Context context, boolean guideMode) {
        if (context == null) return;
        context.sendBroadcast(buildOperateIntent(
                WINDOW_LARGE_DCY11, guideMode ? MODE_GUIDE : MODE_CRUISE, OPERATE_OPEN));
    }

    public static void closeLargeMap(Context context) {
        if (context == null) return;
        context.sendBroadcast(buildOperateIntent(WINDOW_LARGE_DCY11, MODE_CRUISE, OPERATE_CLOSE));
    }
}
