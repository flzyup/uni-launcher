package xyz.i4o.uni.launcher.overlay;

import android.content.Context;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import xyz.i4o.uni.launcher.log.LogTags;
import xyz.i4o.uni.launcher.log.UniLog;

/**
 * 原车最近任务压制器：避免双击 Home 时同时弹出 UNI 最近任务与原车 {@code com.ecarx.recents}。
 *
 * <p>仅在「双击 Home 打开最近任务」开启且开启压制选项时禁用 {@code com.ecarx.recents}；
 * 状态持久化在 prefs 中，进程重启或关闭开关时自动恢复，目标包未安装时静默跳过。
 */
public final class OemRecentsSuppressor {
    public static final String TARGET_PACKAGE = "com.ecarx.recents";
    public static final String KEY_APPLIED = "oemRecentsSuppressed";

    private static volatile String statusText = "未处理";

    private OemRecentsSuppressor() {}

    public static String statusText() {
        return statusText;
    }

    public static void sync(Context context, SharedPreferences prefs, boolean wantSuppress) {
        if (context == null || prefs == null) return;
        if (wantSuppress) {
            suppress(context, prefs);
        } else {
            release(context, prefs);
        }
    }

    public static void restoreIfNeeded(Context context, SharedPreferences prefs) {
        if (context == null || prefs == null) return;
        if (prefs.getBoolean(KEY_APPLIED, false)) {
            UniLog.i(LogTags.APP, "上次退出时处于原车最近任务压制状态，先恢复", "pkg", TARGET_PACKAGE);
            release(context, prefs);
        }
    }

    private static void suppress(Context context, SharedPreferences prefs) {
        PackageManager pm = context.getPackageManager();
        if (!installed(pm)) {
            statusText = "原车最近任务未安装（无需压制）";
            prefs.edit().putBoolean(KEY_APPLIED, false).apply();
            return;
        }
        boolean ok = false;
        try {
            pm.setApplicationEnabledSetting(
                    TARGET_PACKAGE,
                    PackageManager.COMPONENT_ENABLED_STATE_DISABLED_USER,
                    PackageManager.DONT_KILL_APP);
            ok = pm.getApplicationEnabledSetting(TARGET_PACKAGE)
                    == PackageManager.COMPONENT_ENABLED_STATE_DISABLED_USER;
        } catch (Throwable e) {
            UniLog.w(LogTags.APP, "压制原车最近任务失败", e, "pkg", TARGET_PACKAGE);
        }
        prefs.edit().putBoolean(KEY_APPLIED, ok).apply();
        statusText = ok ? "已压制（" + TARGET_PACKAGE + "）" : "压制失败（缺少系统权限）";
    }

    private static void release(Context context, SharedPreferences prefs) {
        PackageManager pm = context.getPackageManager();
        if (!prefs.getBoolean(KEY_APPLIED, false) && !installed(pm)) {
            statusText = "未压制";
            return;
        }
        try {
            if (installed(pm)) {
                pm.setApplicationEnabledSetting(
                        TARGET_PACKAGE,
                        PackageManager.COMPONENT_ENABLED_STATE_DEFAULT,
                        PackageManager.DONT_KILL_APP);
            }
        } catch (Throwable e) {
            UniLog.w(LogTags.APP, "恢复原车最近任务失败", e, "pkg", TARGET_PACKAGE);
        }
        prefs.edit().putBoolean(KEY_APPLIED, false).apply();
        statusText = "未压制";
    }

    private static boolean installed(PackageManager pm) {
        try {
            pm.getPackageInfo(TARGET_PACKAGE, 0);
            return true;
        } catch (Throwable ignored) {
            return false;
        }
    }
}
