package xyz.i4o.uni.launcher;

import android.app.ActivityManager;
import android.content.ComponentName;
import android.content.ContentResolver;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.os.Handler;
import android.os.Looper;
import android.os.StatFs;
import android.provider.Settings;
import android.text.TextUtils;
import android.util.Log;

import java.io.BufferedReader;
import java.io.File;
import java.io.InputStreamReader;
import java.lang.reflect.Method;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;

/**
 * 领克 820A（IP752 / 753）系统优化与后台精简模块（UNI 桌面内置）。
 *
 * 安全原则：
 * - 硬编码红线白名单保护所有车控、仪表、空调、倒车影像、蓝牙电话、SystemUI、桌面与行车记录仪核心包。
 * - 所有开关均直接读取系统实时状态，支持单项独立开关与一键全部还原。
 */
public final class SystemOptimizer {

    private static final String TAG = "UniSysOpt";

    public static final class OpResult {
        public final boolean ok;
        public final String message;

        public OpResult(boolean ok, String message) {
            this.ok = ok;
            this.message = message;
        }
    }

    public interface AotCallback {
        void onFinished(int okCount, int failCount, int total, String message);
    }

    // 绝对禁碰红线清单（硬编码保护）
    private static final Set<String> REDLINE_PACKAGES = Collections.unmodifiableSet(new HashSet<>(Arrays.asList(
            "com.lge.car",
            "com.android.car",
            "se.cevt.adaptapiservice",
            "se.cevt.dimsupportservice",
            "se.cevt.pacsupportservice",
            "se.cevt.temsupportservice",
            "se.cevt.dcy11.input",
            "com.dcy11.audiofocus",
            "com.android.systemui",
            "com.ecarx.systemui.plugin",
            "ecarx.launcher3",
            "xyz.i4o.uni.launcher",
            "com.ecarx.fallbackhome",
            "com.ecarx.settings",
            "com.ecarx.hvac",
            "com.ecarx.parking",
            "com.ecarx.btphone",
            "com.ecarx.ecarxinteractiveservice",
            "com.ecarx.sdk.openapi",
            "ecarx.xsf.gkuiservice",
            "com.ecarx.statemanager.service",
            "com.ecarx.theme.service",
            "com.hikvision.dashcamserver",
            "ecarx.camera.dvr"
    )));

    private static final String[][] LGE_LOG_PROPS = new String[][]{
            {"persist.vendor.lge.service.main.enable", "5"},
            {"persist.vendor.lge.service.system.enable", "5"},
            {"persist.vendor.lge.service.kernel.enable", "3"},
            {"persist.vendor.lge.service.events.enable", "3"},
            {"persist.vendor.lge.service.power.enable", "3"},
            {"persist.vendor.lge.service.memory.enable", "3"},
            {"persist.vendor.lge.service.radio.enable", "3"},
    };
    private static final String PROP_LGE_REMOVE_LOG = "persist.vendor.lge.service.removelog";

    private static final String PKG_AMAP = "com.autonavi.amapauto";
    private static final String CLS_AMAP_AUTOSTART = "com.autonavi.amapauto.controller.AutoStartupReceiver";

    private static final String[] PKGS_360 = new String[]{"com.qihoo360.vehiclesafe"};
    private static final String[] PKGS_HICAR = new String[]{
            "com.ecarx.hmi",
            "com.huawei.nearby",
            "com.huawei.hiviewlite",
            "com.huawei.hisight",
            "com.huawei.dmsdpdevice"
    };
    private static final String[] PKGS_ENG_TEST = new String[]{
            "com.lge.gnssapitest",
            "com.lge.pacwamdvrtest",
            "com.lge.parkassisttest",
            "com.ecarx.debugtools",
            "com.ecarx.diagnostic"
    };
    private static final String[] PKGS_BAIDU = new String[]{
            "com.baidu.iov.dueros.activate",
            "com.baidu.iov.faceos"
    };
    private static final String[] PKGS_ADS = new String[]{"ecarx.ads"};
    private static final String[] PKGS_KARAOKE = new String[]{"com.bajintech.karaok"};
    private static final String[] PKGS_AUTOSECURE = new String[]{"ecarx.autosecure"};
    private static final String[] PKGS_VIOLATION = new String[]{"ecarx.violationinquiry"};
    private static final String[] PKGS_GALLERY = new String[]{"ecarx.gallery"};
    private static final String[] PKGS_VOICE = new String[]{
            "com.ecarx.xiaoka",
            "com.ecarx.xcttsservice"
    };

    private static final String XIAOKA_ACCESSIBILITY = "com.ecarx.xiaoka/.service.XKAppWatcherService";
    private static final String XIAOKA_ACCESSIBILITY_FULL = "com.ecarx.xiaoka/com.ecarx.xiaoka.service.XKAppWatcherService";

    private static final String[] AOT_SPEED_PKGS = new String[]{
            "xyz.i4o.uni.launcher",
            "com.ecarx.hvac",
            "ecarx.naviservice",
            "com.autonavi.amapauto"
    };
    private static final String[] AOT_PROFILE_PKGS = new String[]{
            "com.sohu.inputmethod.sogou.oem",
            "com.ecarx.thememanager",
            "com.tencent.wecarflow",
            "com.lge.car",
            "com.android.car",
            "com.ecarx.sdk.openapi",
            "ecarx.xsf.gestureservice",
            "com.ecarx.statemanager.service",
            "com.hikvision.dashcamserver"
    };

    private static volatile boolean sAotRunning = false;

    private SystemOptimizer() {}

    public static Map<String, Object> readStatus(Context ctx) {
        Map<String, Object> out = new HashMap<>();
        out.put("memorySummary", getMemorySummary(ctx));
        out.put("loggerDiskSummary", getLoggerDiskSummary());
        out.put("lgeStateText", getLgeLoggerStateText());
        out.put("lgeDisabled", isLgeLoggerDisabled());
        out.put("windowAnimFast", isWindowAnimFast(ctx));
        out.put("animatorScaleFast", isAnimatorScaleFast(ctx));
        out.put("amapAvailable", isAmapAutostartAvailable(ctx));
        out.put("amapDisabled", isAmapAutostartDisabled(ctx));
        out.put("aotRunning", sAotRunning);

        Map<String, Object> groups = new HashMap<>();
        groups.put("pkg_360", groupMap(ctx, PKGS_360));
        groups.put("pkg_hicar", groupMap(ctx, PKGS_HICAR));
        groups.put("pkg_eng", groupMap(ctx, PKGS_ENG_TEST));
        groups.put("pkg_baidu", groupMap(ctx, PKGS_BAIDU));
        groups.put("pkg_ads", groupMap(ctx, PKGS_ADS));
        groups.put("pkg_karaoke", groupMap(ctx, PKGS_KARAOKE));
        groups.put("pkg_autosecure", groupMap(ctx, PKGS_AUTOSECURE));
        groups.put("pkg_violation", groupMap(ctx, PKGS_VIOLATION));
        groups.put("pkg_gallery", groupMap(ctx, PKGS_GALLERY));
        groups.put("pkg_voice", groupMap(ctx, PKGS_VOICE));
        out.put("groups", groups);
        return out;
    }

    public static Map<String, Object> toggle(Context ctx, String key, boolean enable) {
        OpResult res;
        switch (key) {
            case "lge_logger":
                res = setLgeLoggerDisabled(ctx, enable);
                break;
            case "window_anim":
                res = setWindowAnimFast(ctx, enable);
                break;
            case "animator_scale":
                res = setAnimatorScaleFast(ctx, enable);
                break;
            case "amap_autostart":
                res = setAmapAutostartDisabled(ctx, enable);
                break;
            case "pkg_360":
                res = setGroupDisabled(ctx, "360 车机安全引擎", PKGS_360, enable);
                break;
            case "pkg_hicar":
                res = setGroupDisabled(ctx, "华为 HiCar 全家桶", PKGS_HICAR, enable);
                break;
            case "pkg_eng":
                res = setGroupDisabled(ctx, "工程测试与诊断包", PKGS_ENG_TEST, enable);
                break;
            case "pkg_baidu":
                res = setGroupDisabled(ctx, "百度生态残留", PKGS_BAIDU, enable);
                break;
            case "pkg_ads":
                res = setGroupDisabled(ctx, "开机广告", PKGS_ADS, enable);
                break;
            case "pkg_karaoke":
                res = setGroupDisabled(ctx, "全民 K 歌助手", PKGS_KARAOKE, enable);
                break;
            case "pkg_autosecure":
                res = setGroupDisabled(ctx, "原厂车机管家", PKGS_AUTOSECURE, enable);
                break;
            case "pkg_violation":
                res = setGroupDisabled(ctx, "违章查询", PKGS_VIOLATION, enable);
                break;
            case "pkg_gallery":
                res = setGroupDisabled(ctx, "原车图库", PKGS_GALLERY, enable);
                break;
            case "pkg_voice":
                res = setStockVoiceDisabled(ctx, enable);
                break;
            default:
                res = new OpResult(false, "未知优化项：" + key);
                break;
        }
        Map<String, Object> map = new HashMap<>();
        map.put("ok", res.ok);
        map.put("message", res.message);
        map.put("status", readStatus(ctx));
        return map;
    }

    public static Map<String, Object> restoreAll(Context ctx) {
        int restored = 0;
        if (isLgeLoggerDisabled()) {
            if (setLgeLoggerDisabled(ctx, false).ok) restored++;
        }
        if (isWindowAnimFast(ctx)) {
            if (setWindowAnimFast(ctx, false).ok) restored++;
        }
        if (isAnimatorScaleFast(ctx)) {
            if (setAnimatorScaleFast(ctx, false).ok) restored++;
        }
        if (isAmapAutostartAvailable(ctx) && isAmapAutostartDisabled(ctx)) {
            if (setAmapAutostartDisabled(ctx, false).ok) restored++;
        }
        String[][] allGroups = new String[][]{
                PKGS_360, PKGS_HICAR, PKGS_ENG_TEST, PKGS_BAIDU,
                PKGS_ADS, PKGS_KARAOKE, PKGS_AUTOSECURE, PKGS_VIOLATION, PKGS_GALLERY
        };
        for (String[] grp : allGroups) {
            if (countDisabled(ctx, grp) > 0) {
                if (setGroupDisabled(ctx, "恢复默认", grp, false).ok) restored++;
            }
        }
        if (countDisabled(ctx, PKGS_VOICE) > 0) {
            if (setStockVoiceDisabled(ctx, false).ok) restored++;
        }
        String msg = restored > 0
                ? "已恢复 " + restored + " 项优化至原厂默认（部分系统项重启后完全生效）"
                : "当前所有选项均已是原厂默认状态";
        Map<String, Object> map = new HashMap<>();
        map.put("ok", true);
        map.put("message", msg);
        map.put("status", readStatus(ctx));
        return map;
    }

    private static int getBridgeVersion(Context ctx) {
        try {
            PackageInfo pi = ctx.getPackageManager().getPackageInfo(WirelessAdb.BRIDGE_PACKAGE, 0);
            return pi.versionCode;
        } catch (Throwable t) {
            return 0;
        }
    }

    public static void runAotCompileAsync(final Context ctx, final AotCallback cb) {
        if (sAotRunning) {
            if (cb != null) cb.onFinished(0, 0, 0, "预编译正在进行中，请稍候");
            return;
        }
        if (getBridgeVersion(ctx) < 3) {
            if (cb != null) {
                cb.onFinished(0, 0, 0,
                        "需先在「系统调试 → 无线 ADB」安装/更新内置桥组件 UNI-AdbBridge (v2.1+)，才能在系统域执行真 AOT 预编译");
            }
            return;
        }
        sAotRunning = true;
        final Handler main = new Handler(Looper.getMainLooper());
        new Thread(() -> {
            List<String> pkgs = new ArrayList<>();
            List<String> modes = new ArrayList<>();
            PackageManager pm = ctx.getPackageManager();
            for (String pkg : AOT_SPEED_PKGS) {
                if (isInstalled(pm, pkg)) { pkgs.add(pkg); modes.add("speed"); }
            }
            for (String pkg : AOT_PROFILE_PKGS) {
                if (isInstalled(pm, pkg)) { pkgs.add(pkg); modes.add("speed-profile"); }
            }
            final int total = pkgs.size();
            final String token = String.valueOf(System.currentTimeMillis());
            int ok = 0;
            int fail = total;
            String msg = "";
            try {
                Intent i = new Intent("xyz.i4o.uni.adb.SYSOPT");
                i.setComponent(new ComponentName(WirelessAdb.BRIDGE_PACKAGE, WirelessAdb.BRIDGE_RECEIVER));
                i.addFlags(Intent.FLAG_INCLUDE_STOPPED_PACKAGES);
                i.putExtra("op", "aot_compile");
                i.putExtra("token", token);
                i.putExtra("pkgs", pkgs.toArray(new String[0]));
                i.putExtra("modes", modes.toArray(new String[0]));
                ctx.sendBroadcast(i);

                String prefix = token + "|";
                long deadline = System.currentTimeMillis() + 180000L;
                String raw = null;
                while (System.currentTimeMillis() < deadline) {
                    Thread.sleep(600L);
                    String cur = Settings.Global.getString(ctx.getContentResolver(), "uni_sysopt_aot_res");
                    if (cur != null && cur.startsWith(prefix)) {
                        raw = cur;
                        break;
                    }
                }
                if (raw != null) {
                    String[] parts = raw.split("\\|", 5);
                    if (parts.length >= 4) {
                        ok = Integer.parseInt(parts[1]);
                        fail = Integer.parseInt(parts[2]);
                        String err = parts.length >= 5 ? parts[4] : "";
                        msg = "ART AOT 预编译完成：成功 " + ok + " / 共 " + total + " 个包"
                                + (fail > 0 ? "（失败 " + fail + (err.isEmpty() ? "" : "：" + err) + "）" : "");
                    }
                } else {
                    msg = "等待 UNI-AdbBridge 预编译超时，请确认桥组件已安装并正常运行";
                }
            } catch (Throwable t) {
                msg = "调用 UNI-AdbBridge 预编译失败：" + t.getMessage();
            }
            sAotRunning = false;
            final int fOk = ok;
            final int fFail = fail;
            final String fMsg = msg;
            main.post(() -> {
                if (cb != null) cb.onFinished(fOk, fFail, total, fMsg);
            });
        }, "uni-sysopt-aot").start();
    }

    // ==================== 内部实现 ====================

    private static String getMemorySummary(Context ctx) {
        try {
            ActivityManager am = (ActivityManager) ctx.getSystemService(Context.ACTIVITY_SERVICE);
            if (am == null) return "读取失败";
            ActivityManager.MemoryInfo mi = new ActivityManager.MemoryInfo();
            am.getMemoryInfo(mi);
            long availMb = mi.availMem / (1024L * 1024L);
            long totalMb = mi.totalMem / (1024L * 1024L);
            int pct = totalMb > 0 ? (int) Math.round(availMb * 100.0 / totalMb) : 0;
            return String.format(Locale.US, "可用 %d MB / 共 %d MB（%d%% 空闲）", availMb, totalMb, pct);
        } catch (Throwable t) {
            return "读取失败";
        }
    }

    private static String getLoggerDiskSummary() {
        try {
            File dir = new File("/data/logger");
            if (!dir.exists()) return "未检测到 /data/logger 分区";
            StatFs sf = new StatFs(dir.getAbsolutePath());
            long total = sf.getTotalBytes();
            long avail = sf.getAvailableBytes();
            long used = Math.max(0L, total - avail);
            int pct = total > 0 ? (int) Math.round(used * 100.0 / total) : 0;
            return String.format(Locale.US, "已用 %s / 共 %s（%d%%）",
                    formatSize(used), formatSize(total), pct);
        } catch (Throwable t) {
            return "无权限读取 /data/logger";
        }
    }

    private static String formatSize(long bytes) {
        if (bytes >= 1024L * 1024L * 1024L) {
            return String.format(Locale.US, "%.2f GB", bytes / (1024.0 * 1024.0 * 1024.0));
        }
        return String.format(Locale.US, "%.1f MB", bytes / (1024.0 * 1024.0));
    }

    private static boolean isLgeLoggerDisabled() {
        return "0".equals(getSysProp(LGE_LOG_PROPS[0][0], ""));
    }

    private static String getLgeLoggerStateText() {
        String mainVal = getSysProp(LGE_LOG_PROPS[0][0], "");
        if ("0".equals(mainVal)) return "已关闭（重启后彻底停写）";
        if (TextUtils.isEmpty(mainVal)) return "默认状态（未设置属性）";
        return "原厂开启（级别=" + mainVal + "）";
    }

    private static OpResult setLgeLoggerDisabled(Context ctx, boolean disable) {
        try {
            for (String[] pair : LGE_LOG_PROPS) {
                setSysProp(pair[0], disable ? "0" : pair[1]);
            }
            if (disable) {
                setSysProp(PROP_LGE_REMOVE_LOG, "1");
            }
            String verify = getSysProp(LGE_LOG_PROPS[0][0], "");
            boolean matched = disable ? "0".equals(verify) : LGE_LOG_PROPS[0][1].equals(verify);
            if (matched) {
                return new OpResult(true, disable
                        ? "已关闭 7 路工程日志并标记清空 /data/logger，重启车机后生效"
                        : "已恢复 7 路工程日志原厂默认级别，重启车机后生效");
            }
        } catch (Throwable t) {
            Log.w(TAG, "direct setLgeLoggerDisabled failed, trying bridge", t);
        }

        // 回退到 uid=1000 桥组件 UNI-AdbBridge (v2.1+)
        if (getBridgeVersion(ctx) < 3) {
            return new OpResult(false, "写入被 SELinux 拦截：请先在「系统调试 → 无线 ADB」安装/更新内置桥组件 UNI-AdbBridge (v2.1+)");
        }
        try {
            String token = String.valueOf(System.currentTimeMillis());
            Intent i = new Intent("xyz.i4o.uni.adb.SYSOPT");
            i.setComponent(new ComponentName(WirelessAdb.BRIDGE_PACKAGE, WirelessAdb.BRIDGE_RECEIVER));
            i.addFlags(Intent.FLAG_INCLUDE_STOPPED_PACKAGES);
            i.putExtra("op", "lge_logger");
            i.putExtra("disable", disable);
            i.putExtra("token", token);
            ctx.sendBroadcast(i);

            String prefix = token + "|";
            for (int k = 0; k < 20; k++) {
                Thread.sleep(150L);
                String cur = Settings.Global.getString(ctx.getContentResolver(), "uni_sysopt_lge_res");
                if (cur != null && cur.startsWith(prefix)) {
                    String[] parts = cur.split("\\|", 3);
                    boolean ok = parts.length >= 2 && "ok".equals(parts[1]);
                    if (ok) {
                        return new OpResult(true, disable
                                ? "已通过 UNI-AdbBridge 关闭 7 路工程日志并标记清空 /data/logger，重启车机后生效"
                                : "已通过 UNI-AdbBridge 恢复 7 路工程日志原厂默认级别，重启车机后生效");
                    }
                    return new OpResult(false, "桥组件写入失败：" + (parts.length >= 3 ? parts[2] : cur));
                }
            }
            return new OpResult(false, "等待 UNI-AdbBridge 响应超时");
        } catch (Throwable t) {
            return new OpResult(false, "调用 UNI-AdbBridge 失败：" + t.getMessage());
        }
    }

    private static boolean isWindowAnimFast(Context ctx) {
        try {
            ContentResolver cr = ctx.getContentResolver();
            float w = Settings.Global.getFloat(cr, Settings.Global.WINDOW_ANIMATION_SCALE, 1.0f);
            float t = Settings.Global.getFloat(cr, Settings.Global.TRANSITION_ANIMATION_SCALE, 1.0f);
            return w <= 0.6f && t <= 0.6f;
        } catch (Throwable e) {
            return false;
        }
    }

    private static OpResult setWindowAnimFast(Context ctx, boolean fast) {
        try {
            float v = fast ? 0.5f : 1.0f;
            ContentResolver cr = ctx.getContentResolver();
            Settings.Global.putFloat(cr, Settings.Global.WINDOW_ANIMATION_SCALE, v);
            Settings.Global.putFloat(cr, Settings.Global.TRANSITION_ANIMATION_SCALE, v);
            return new OpResult(true, fast ? "窗口与转场动画已加速至 0.5x" : "窗口与转场动画已恢复 1.0x");
        } catch (Throwable t) {
            return new OpResult(false, "写入失败：" + t.getMessage());
        }
    }

    private static boolean isAnimatorScaleFast(Context ctx) {
        try {
            float a = Settings.Global.getFloat(
                    ctx.getContentResolver(), Settings.Global.ANIMATOR_DURATION_SCALE, 1.0f);
            return a <= 0.6f;
        } catch (Throwable e) {
            return false;
        }
    }

    private static OpResult setAnimatorScaleFast(Context ctx, boolean fast) {
        try {
            float v = fast ? 0.5f : 1.0f;
            Settings.Global.putFloat(ctx.getContentResolver(), Settings.Global.ANIMATOR_DURATION_SCALE, v);
            return new OpResult(true, fast ? "属性动画已加速至 0.5x" : "属性动画已恢复 1.0x");
        } catch (Throwable t) {
            return new OpResult(false, "写入失败：" + t.getMessage());
        }
    }

    private static boolean isAmapAutostartAvailable(Context ctx) {
        try {
            ComponentName cn = new ComponentName(PKG_AMAP, CLS_AMAP_AUTOSTART);
            ctx.getPackageManager().getReceiverInfo(cn, PackageManager.MATCH_DISABLED_COMPONENTS);
            return true;
        } catch (Throwable t) {
            return false;
        }
    }

    private static boolean isAmapAutostartDisabled(Context ctx) {
        try {
            ComponentName cn = new ComponentName(PKG_AMAP, CLS_AMAP_AUTOSTART);
            return ctx.getPackageManager().getComponentEnabledSetting(cn)
                    == PackageManager.COMPONENT_ENABLED_STATE_DISABLED;
        } catch (Throwable t) {
            return false;
        }
    }

    private static OpResult setAmapAutostartDisabled(Context ctx, boolean disable) {
        try {
            ComponentName cn = new ComponentName(PKG_AMAP, CLS_AMAP_AUTOSTART);
            ctx.getPackageManager().setComponentEnabledSetting(
                    cn,
                    disable ? PackageManager.COMPONENT_ENABLED_STATE_DISABLED
                            : PackageManager.COMPONENT_ENABLED_STATE_DEFAULT,
                    PackageManager.DONT_KILL_APP
            );
            return new OpResult(true, disable
                    ? "已禁止高德开机自启（保留导航服务，重启后生效）"
                    : "已恢复高德开机自启");
        } catch (Throwable t) {
            return new OpResult(false, "操作失败：" + t.getMessage());
        }
    }

    private static Map<String, Object> groupMap(Context ctx, String[] packages) {
        PackageManager pm = ctx.getPackageManager();
        int installed = 0;
        int disabled = 0;
        for (String pkg : packages) {
            try {
                ApplicationInfo ai = pm.getApplicationInfo(pkg, 0);
                installed++;
                int st = pm.getApplicationEnabledSetting(pkg);
                boolean isDis = !ai.enabled
                        || st == PackageManager.COMPONENT_ENABLED_STATE_DISABLED
                        || st == PackageManager.COMPONENT_ENABLED_STATE_DISABLED_USER;
                if (isDis) disabled++;
            } catch (PackageManager.NameNotFoundException ignored) {
            } catch (Throwable ignored) {
            }
        }
        Map<String, Object> m = new HashMap<>();
        m.put("installed", installed);
        m.put("disabled", disabled);
        m.put("available", installed > 0);
        m.put("allDisabled", installed > 0 && disabled == installed);
        return m;
    }

    private static int countDisabled(Context ctx, String[] packages) {
        Object d = groupMap(ctx, packages).get("disabled");
        return d instanceof Number ? ((Number) d).intValue() : 0;
    }

    private static OpResult setGroupDisabled(Context ctx, String label, String[] packages, boolean disable) {
        PackageManager pm = ctx.getPackageManager();
        int ok = 0;
        int fail = 0;
        String lastErr = "";
        for (String pkg : packages) {
            if (REDLINE_PACKAGES.contains(pkg)) continue;
            try {
                pm.getApplicationInfo(pkg, 0);
            } catch (PackageManager.NameNotFoundException e) {
                continue;
            }
            try {
                pm.setApplicationEnabledSetting(
                        pkg,
                        disable ? PackageManager.COMPONENT_ENABLED_STATE_DISABLED_USER
                                : PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
                        0
                );
                ok++;
            } catch (Throwable t) {
                fail++;
                lastErr = t.getMessage();
            }
        }
        if (ok == 0 && fail == 0) return new OpResult(false, "本机未安装相关组件");
        if (fail > 0) return new OpResult(false, label + " 部分失败（成功 " + ok + "，失败 " + fail + "）：" + lastErr);
        return new OpResult(true, (disable ? "已禁用 " : "已恢复 ") + label + "（共 " + ok + " 项）");
    }

    private static OpResult setStockVoiceDisabled(Context ctx, boolean disable) {
        updateXiaokaAccessibility(ctx, !disable);
        OpResult res = setGroupDisabled(ctx, "原厂语音（小咖 + TTS）", PKGS_VOICE, disable);
        if (res.ok) {
            return new OpResult(true, disable
                    ? "已停用小咖与语音合成并移除无障碍项，重启车机后彻底生效"
                    : "已恢复小咖与语音合成及无障碍服务，重启车机后生效");
        }
        return res;
    }

    private static void updateXiaokaAccessibility(Context ctx, boolean enable) {
        try {
            ContentResolver cr = ctx.getContentResolver();
            String raw = Settings.Secure.getString(cr, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES);
            List<String> items = new ArrayList<>();
            if (!TextUtils.isEmpty(raw)) {
                for (String p : raw.split(":")) {
                    if (TextUtils.isEmpty(p)) continue;
                    if (XIAOKA_ACCESSIBILITY.equals(p) || XIAOKA_ACCESSIBILITY_FULL.equals(p)) continue;
                    items.add(p);
                }
            }
            if (enable && isInstalled(ctx.getPackageManager(), "com.ecarx.xiaoka")) {
                items.add(XIAOKA_ACCESSIBILITY);
            }
            Settings.Secure.putString(cr, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES, TextUtils.join(":", items));
        } catch (Throwable ignored) {}
    }

    private static boolean isInstalled(PackageManager pm, String pkg) {
        try {
            pm.getApplicationInfo(pkg, 0);
            return true;
        } catch (Throwable t) {
            return false;
        }
    }

    private static boolean execCompile(String mode, String pkg) {
        Process p = null;
        try {
            p = Runtime.getRuntime().exec(new String[]{"cmd", "package", "compile", "-m", mode, "-f", pkg});
            BufferedReader br = new BufferedReader(new InputStreamReader(p.getInputStream()));
            while (br.readLine() != null) { /* drain */ }
            return p.waitFor() == 0;
        } catch (Throwable t) {
            return false;
        } finally {
            if (p != null) {
                try { p.destroy(); } catch (Throwable ignored) {}
            }
        }
    }

    private static String getSysProp(String key, String def) {
        try {
            Class<?> cls = Class.forName("android.os.SystemProperties");
            Method m = cls.getMethod("get", String.class, String.class);
            Object v = m.invoke(null, key, def);
            return v != null ? v.toString() : def;
        } catch (Throwable t) {
            return def;
        }
    }

    private static void setSysProp(String key, String val) throws Exception {
        Class<?> cls = Class.forName("android.os.SystemProperties");
        Method m = cls.getMethod("set", String.class, String.class);
        m.invoke(null, key, val);
    }
}
