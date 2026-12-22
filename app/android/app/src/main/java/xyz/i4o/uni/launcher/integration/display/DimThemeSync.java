package xyz.i4o.uni.launcher.integration.display;

import android.content.Context;

import java.lang.reflect.Method;

/**
 * Reflection helper that syncs the QNX instrument cluster native theme color
 * ({@code IDriveMode.DM_FUNC_DIM_THEME_SET}) with UNI特色屏's selected dial theme.
 *
 * <p>Constants verified against IP753 {@code ecarx.adapterapi.jar}:
 * <ul>
 *   <li>{@code DM_FUNC_DIM_THEME_SYNC_DRIVEMODE = 0x22040100}</li>
 *   <li>{@code DM_FUNC_DIM_THEME_SET = 0x22040200}</li>
 *   <li>{@code DIM_THEME_SET_OFF  = 0x00000000}</li>
 *   <li>{@code DIM_THEME_SET_RED  = 0x22040201}</li>
 *   <li>{@code DIM_THEME_SET_GOLD = 0x22040202}</li>
 *   <li>{@code DIM_THEME_SET_BLUE = 0x22040203}</li>
 * </ul>
 * Fails softly on devices/emulators without ECARX AdaptAPI.
 */
public final class DimThemeSync {
    public static final int DM_FUNC_DIM_THEME_SYNC_DRIVEMODE = 0x22040100;
    public static final int DM_FUNC_DIM_THEME_SET = 0x22040200;
    public static final int DIM_THEME_SET_OFF = 0x00000000;
    public static final int DIM_THEME_SET_RED = 0x22040201;
    public static final int DIM_THEME_SET_GOLD = 0x22040202;
    public static final int DIM_THEME_SET_BLUE = 0x22040203;

    public static final String MODE_TWIN_DIAL = "twinDial";
    public static final String MODE_MEGA_DIAL = "megaDial";
    public static final String MODE_MINIMAL_GT = "minimalGt";
    public static final String MODE_SCREENSAVER = "screensaver";

    public static final String THEME_GOLD = "gold";
    public static final String THEME_BLUE = "blue";
    public static final String THEME_RED = "red";
    public static final String THEME_GREEN = "green";
    public static final String THEME_DRIVE_MODE = "driveMode";

    public static final String WP_CARBON = "carbon";
    public static final String WP_DESKTOP = "desktop";
    public static final String WP_GRID = "grid";
    public static final String WP_AURORA = "aurora";
    public static final String WP_BLACK = "black";
    public static final String WP_METAL = "metal";

    public static final String SPEC_RADIAL = "radial";
    public static final String SPEC_HORIZON = "horizon";
    public static final String SPEC_OFF = "off";

    public static final String NAV_HUD = "hud";
    public static final String NAV_INSET = "inset";
    public static final String NAV_BACKDROP = "backdrop";
    public static final String NAV_OFF = "off";

    public static final String CAR_MODEL_AUTO = "auto";
    public static final String CAR_MODEL_05P = "05+";
    public static final String CAR_MODEL_05 = "05";
    public static final String CAR_MODEL_01 = "01";

    public static final String CAR_STYLE_PHOTO = "photo";
    public static final String CAR_STYLE_XRAY = "xray";

    private static volatile String lastReport = "未同步";
    private static volatile String lastAppliedKey = "";

    private DimThemeSync() {}

    public static String normalizeMode(Object raw) {
        String s = raw == null ? "" : String.valueOf(raw);
        if (MODE_MEGA_DIAL.equals(s) || MODE_MINIMAL_GT.equals(s) || MODE_SCREENSAVER.equals(s)) return s;
        return MODE_TWIN_DIAL;
    }

    public static String modeLabel(String mode) {
        String m = normalizeMode(mode);
        if (MODE_MEGA_DIAL.equals(m)) return "大炮筒";
        if (MODE_MINIMAL_GT.equals(m)) return "极简超跑";
        if (MODE_SCREENSAVER.equals(m)) return "屏保";
        return "双炮筒";
    }

    public static String normalizeTheme(Object raw) {
        String s = raw == null ? "" : String.valueOf(raw);
        if (THEME_BLUE.equals(s) || THEME_RED.equals(s) || THEME_GREEN.equals(s) || THEME_DRIVE_MODE.equals(s)) return s;
        return THEME_GOLD;
    }

    public static String themeLabel(String theme) {
        String t = normalizeTheme(theme);
        if (THEME_BLUE.equals(t)) return "赛博蓝";
        if (THEME_RED.equals(t)) return "赛道红";
        if (THEME_GREEN.equals(t)) return "05+ 性能绿";
        if (THEME_DRIVE_MODE.equals(t)) return "随驾驶模式";
        return "香槟金";
    }

    public static String normalizeWallpaper(Object raw) {
        String s = raw == null ? "" : String.valueOf(raw);
        if (WP_DESKTOP.equals(s) || WP_GRID.equals(s) || WP_AURORA.equals(s)
                || WP_BLACK.equals(s) || WP_METAL.equals(s)) return s;
        return WP_CARBON;
    }

    public static String normalizeSpectrumStyle(Object raw) {
        String s = raw == null ? "" : String.valueOf(raw);
        if (SPEC_HORIZON.equals(s) || SPEC_OFF.equals(s)) return s;
        return SPEC_RADIAL;
    }

    public static String normalizeNavFusionMode(Object raw) {
        String s = raw == null ? "" : String.valueOf(raw);
        if (NAV_INSET.equals(s) || NAV_BACKDROP.equals(s) || NAV_OFF.equals(s)) return s;
        return NAV_HUD;
    }

    public static String normalizeCarModel(Object raw) {
        String s = raw == null ? "" : String.valueOf(raw);
        if (CAR_MODEL_05P.equals(s) || CAR_MODEL_05.equals(s) || CAR_MODEL_01.equals(s)) return s;
        return CAR_MODEL_AUTO;
    }

    public static String normalizeCarStyle(Object raw) {
        return CAR_STYLE_XRAY.equals(raw == null ? "" : String.valueOf(raw))
                ? CAR_STYLE_XRAY : CAR_STYLE_PHOTO;
    }

    public static String normalizeOuterMode(Object raw) {
        return "range".equals(raw == null ? "" : String.valueOf(raw)) ? "range" : "speed";
    }

    public static String normalizeCenterSlot(Object raw) {
        String s = raw == null ? "" : String.valueOf(raw);
        if ("lyrics".equals(s) || "nav".equals(s)) return s;
        return "car";
    }

    public static String normalizeRightSlot(Object raw, String mode) {
        String s = raw == null ? "" : String.valueOf(raw);
        if (MODE_MEGA_DIAL.equals(mode)) {
            if ("tpms".equals(s) || "nav".equals(s) || "lyrics".equals(s) || "gmeter".equals(s)) return s;
            return "telemetry";
        }
        if ("music".equals(s) || "tpms".equals(s)) return s;
        return "trip";
    }

    public static float clampOffset(float v) {
        if (Float.isNaN(v) || Float.isInfinite(v)) return 0f;
        return Math.max(-0.12f, Math.min(0.12f, v));
    }

    public static float clampScale(float v) {
        if (Float.isNaN(v) || Float.isInfinite(v)) return 1f;
        return Math.max(0.80f, Math.min(1.15f, v));
    }

    /** Maps a feature-screen theme name to the IP753 AdaptAPI DIM theme value. */
    public static int dimThemeValue(String theme) {
        String t = normalizeTheme(theme);
        if (THEME_BLUE.equals(t)) return DIM_THEME_SET_BLUE;
        if (THEME_RED.equals(t)) return DIM_THEME_SET_RED;
        if (THEME_GOLD.equals(t)) return DIM_THEME_SET_GOLD;
        return DIM_THEME_SET_OFF;
    }

    public static String report() {
        return lastReport;
    }

    /** Requests a QNX DIM color theme sync if enabled and changed. */
    public static void sync(Context context, boolean enabled, String theme) {
        if (!enabled) {
            lastAppliedKey = "";
            lastReport = "未开启 QNX 联动";
            return;
        }
        String norm = normalizeTheme(theme);
        if (THEME_GREEN.equals(norm)) {
            // IP753 QNX has no green DIM theme enum (only RED/GOLD/BLUE); never send unverified values.
            lastAppliedKey = norm + ":1";
            lastReport = "05+ 性能绿仅作用于特色屏（原厂无绿色枚举）";
            return;
        }
        String key = norm + ":1";
        if (key.equals(lastAppliedKey)) return;
        lastAppliedKey = key;
        if (context == null) {
            lastReport = "无上下文";
            return;
        }
        try {
            Class<?> carClass = Class.forName("com.ecarx.xui.adaptapi.car.Car");
            Method create = carClass.getMethod("create", Context.class);
            Object car = create.invoke(null, context.getApplicationContext());
            if (car == null) {
                lastReport = "当前车机无 AdaptAPI Car";
                return;
            }
            Object fn = car.getClass().getMethod("getICarFunction").invoke(car);
            if (fn == null) {
                lastReport = "车机缺少 ICarFunction";
                return;
            }
            Method setFn = fn.getClass().getMethod("setFunctionValue", int.class, int.class);
            if (THEME_DRIVE_MODE.equals(norm)) {
                Object ok = setFn.invoke(fn, DM_FUNC_DIM_THEME_SYNC_DRIVEMODE, 1);
                lastReport = Boolean.TRUE.equals(ok)
                        ? "已联动 QNX：跟随驾驶模式"
                        : "QNX 拒绝联动（跟随驾驶模式）";
            } else {
                setFn.invoke(fn, DM_FUNC_DIM_THEME_SYNC_DRIVEMODE, 0);
                int value = dimThemeValue(norm);
                Object ok = setFn.invoke(fn, DM_FUNC_DIM_THEME_SET, value);
                lastReport = Boolean.TRUE.equals(ok)
                        ? "已联动 QNX：" + themeLabel(norm)
                        : "QNX 拒绝切换：" + themeLabel(norm);
            }
        } catch (ClassNotFoundException missing) {
            lastReport = "当前设备无原厂 QNX 联动接口";
        } catch (Throwable failed) {
            Throwable cause = failed.getCause() != null ? failed.getCause() : failed;
            lastReport = "QNX 联动失败：" + cause.getClass().getSimpleName();
        }
    }
}
