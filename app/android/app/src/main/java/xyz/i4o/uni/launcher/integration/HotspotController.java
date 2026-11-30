package xyz.i4o.uni.launcher.integration;

import android.content.Context;
import android.content.SharedPreferences;
import android.net.ConnectivityManager;
import android.net.wifi.WifiConfiguration;
import android.net.wifi.WifiManager;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import java.lang.reflect.Method;
import java.util.ArrayList;
import java.util.List;
import org.json.JSONObject;
import xyz.i4o.uni.launcher.log.LogTags;
import xyz.i4o.uni.launcher.log.UniLog;

/**
 * 车机 Wi-Fi 热点控制器（自动热点 + 手动一键开关 + 自动任务执行端）。
 *
 * <p>三层通道顺序（对齐领克 820A 原厂 {@code APSupport}）：
 * <ol>
 *   <li>Android 8+ 优先 {@code WifiManager.startSoftAp(null)} / {@code stopSoftAp()}；</li>
 *   <li>兜底 {@code ConnectivityManager.startTethering(0, false, null, null)} / {@code stopTethering(0)}；</li>
 *   <li>旧版兜底 {@code WifiManager.setWifiApEnabled(null, enable)}。</li>
 * </ol>
 */
public final class HotspotController {
    public static final int STATE_DISABLING = 10;
    public static final int STATE_DISABLED = 11;
    public static final int STATE_ENABLING = 12;
    public static final int STATE_ENABLED = 13;
    public static final int STATE_FAILED = 14;
    public static final int STATE_UNKNOWN = -1;

    private static final int TETHERING_WIFI = 0;
    public static final long AUTO_COOLDOWN_MS = 10 * 60 * 1000L;

    private static final String KEY_AUTO_ENABLED = "hotspotAutoEnabled";
    private static final String KEY_AUTO_LAST_AT = "hotspotAutoLastAt";
    private static final String KEY_AUTO_LAST_RESULT = "hotspotAutoLastResult";

    private final Context context;
    private final SharedPreferences prefs;
    private final Runnable onChanged;
    private final Handler main = new Handler(Looper.getMainLooper());
    private volatile String lastMessage = "";

    public static final class Result {
        public final boolean ok;
        public final String method;
        public final String message;

        public Result(boolean ok, String method, String message) {
            this.ok = ok;
            this.method = method;
            this.message = message;
        }
    }

    public HotspotController(Context context, SharedPreferences prefs, Runnable onChanged) {
        this.context = context.getApplicationContext();
        this.prefs = prefs;
        this.onChanged = onChanged;
        this.lastMessage = prefs.getString(KEY_AUTO_LAST_RESULT, "");
    }

    // ---------------------------------------------------------------- 纯逻辑（可 JVM 单测）

    public static boolean isActiveState(int state) {
        return state == STATE_ENABLED || state == STATE_ENABLING;
    }

    public static String stateLabel(int state) {
        switch (state) {
            case STATE_ENABLED: return "已开启";
            case STATE_ENABLING: return "开启中";
            case STATE_DISABLED: return "已关闭";
            case STATE_DISABLING: return "关闭中";
            case STATE_FAILED: return "异常";
            default: return "未知";
        }
    }

    public static boolean cooldownElapsed(long lastAtMs, long nowMs) {
        return lastAtMs <= 0L || (nowMs - lastAtMs) >= AUTO_COOLDOWN_MS;
    }

    public static boolean shouldAutoStart(boolean enabled, boolean alreadyOn, long lastAtMs, long nowMs) {
        return enabled && !alreadyOn && cooldownElapsed(lastAtMs, nowMs);
    }

    // ---------------------------------------------------------------- 状态读取

    public boolean isAutoEnabled() {
        return prefs.getBoolean(KEY_AUTO_ENABLED, false);
    }

    public void setAutoEnabled(boolean enabled) {
        prefs.edit().putBoolean(KEY_AUTO_ENABLED, enabled).apply();
        notifyChanged();
    }

    public int getApState() {
        WifiManager wm = wifiManager();
        if (wm == null) return STATE_UNKNOWN;
        try {
            Object raw = wm.getClass().getMethod("getWifiApState").invoke(wm);
            if (raw instanceof Integer) return (Integer) raw;
        } catch (Throwable ignored) {}
        try {
            Object raw = wm.getClass().getMethod("isWifiApEnabled").invoke(wm);
            if (raw instanceof Boolean) return ((Boolean) raw) ? STATE_ENABLED : STATE_DISABLED;
        } catch (Throwable ignored) {}
        return STATE_UNKNOWN;
    }

    public boolean isEnabled() {
        return isActiveState(getApState());
    }

    @SuppressWarnings("deprecation")
    public String readSsid() {
        WifiManager wm = wifiManager();
        if (wm == null) return "";
        try {
            Object cfg = wm.getClass().getMethod("getWifiApConfiguration").invoke(wm);
            if (cfg instanceof WifiConfiguration) {
                String ssid = ((WifiConfiguration) cfg).SSID;
                if (ssid != null) {
                    ssid = ssid.trim();
                    if (ssid.startsWith("\"") && ssid.endsWith("\"") && ssid.length() >= 2) {
                        ssid = ssid.substring(1, ssid.length() - 1);
                    }
                    return ssid;
                }
            }
        } catch (Throwable ignored) {}
        return "";
    }

    // ---------------------------------------------------------------- 执行

    public void toggleAsync(String trigger) {
        setEnabledAsync(!isEnabled(), trigger);
    }

    public void setEnabledAsync(boolean enable, String trigger) {
        Thread t = new Thread(() -> {
            Result res = setEnabledSync(enable, trigger);
            lastMessage = res.message;
            prefs.edit().putString(KEY_AUTO_LAST_RESULT, res.message).apply();
            notifyChanged();
        }, "uni-hotspot");
        t.setDaemon(true);
        t.start();
    }

    public void applyAutoStart(String trigger) {
        boolean enabled = isAutoEnabled();
        boolean alreadyOn = isEnabled();
        long now = System.currentTimeMillis();
        long lastAt = prefs.getLong(KEY_AUTO_LAST_AT, 0L);
        if (!shouldAutoStart(enabled, alreadyOn, lastAt, now)) return;
        prefs.edit().putLong(KEY_AUTO_LAST_AT, now).apply();
        setEnabledAsync(true, "auto:" + trigger);
    }

    public Result setEnabledSync(boolean enable, String trigger) {
        WifiManager wm = wifiManager();
        if (wm == null) return new Result(false, "none", "无法获取 WifiManager");

        int cur = getApState();
        if (enable && isActiveState(cur)) return new Result(true, "noop", "热点已开启");
        if (!enable && cur == STATE_DISABLED) return new Result(true, "noop", "热点已关闭");

        List<String> errors = new ArrayList<>();

        if (Build.VERSION.SDK_INT >= 26) {
            String err = trySoftAp(wm, enable);
            if (err == null) {
                if (verifyState(enable)) {
                    UniLog.i(LogTags.APP, enable ? "热点已开启(startSoftAp)" : "热点已关闭(stopSoftAp)", "trigger", trigger);
                    return new Result(true, "startSoftAp", enable ? "热点已开启" : "热点已关闭");
                }
                errors.add("startSoftAp未生效(" + stateLabel(getApState()) + ")");
            } else {
                errors.add("startSoftAp:" + err);
            }
        }

        String tetherErr = tryTethering(enable);
        if (tetherErr == null) {
            boolean ok = verifyState(enable);
            UniLog.i(LogTags.APP, enable ? "热点已下发(tethering)" : "热点关闭已下发(tethering)",
                    "trigger", trigger, "ok", ok);
            return new Result(ok, "tethering",
                    ok ? (enable ? "热点已开启" : "热点已关闭")
                       : "指令已下发但状态未变化（" + stateLabel(getApState()) + "）");
        }
        errors.add("tethering:" + tetherErr);

        String legacyErr = tryLegacy(wm, enable);
        if (legacyErr == null) {
            boolean ok = verifyState(enable);
            return new Result(ok, "legacy", ok ? (enable ? "热点已开启" : "热点已关闭") : "状态未变化");
        }
        errors.add("legacy:" + legacyErr);

        String joined = String.join("; ", errors);
        UniLog.w(LogTags.APP, "热点切换失败", "enable", enable, "trigger", trigger, "errors", joined);
        return new Result(false, "failed", (enable ? "开启" : "关闭") + "热点失败：" + joined);
    }

    public JSONObject snapshot() {
        JSONObject out = new JSONObject();
        try {
            int state = getApState();
            out.put("enabled", isActiveState(state))
                .put("state", state)
                .put("stateLabel", stateLabel(state))
                .put("ssid", readSsid())
                .put("autoEnabled", isAutoEnabled())
                .put("lastResult", lastMessage);
        } catch (Exception ignored) {}
        return out;
    }

    private WifiManager wifiManager() {
        try {
            return (WifiManager) context.getSystemService(Context.WIFI_SERVICE);
        } catch (Throwable ignored) {
            return null;
        }
    }

    private String trySoftAp(WifiManager wm, boolean enable) {
        try {
            if (enable) {
                Method m = wm.getClass().getMethod("startSoftAp", WifiConfiguration.class);
                Object r = m.invoke(wm, new Object[] { null });
                return Boolean.TRUE.equals(r) ? null : "returned false";
            } else {
                Method m = wm.getClass().getMethod("stopSoftAp");
                Object r = m.invoke(wm);
                return Boolean.TRUE.equals(r) ? null : "returned false";
            }
        } catch (Throwable e) {
            return rootMessage(e);
        }
    }

    private String tryTethering(boolean enable) {
        try {
            ConnectivityManager cm = (ConnectivityManager) context.getSystemService(Context.CONNECTIVITY_SERVICE);
            if (cm == null) return "no ConnectivityManager";
            if (enable) {
                for (Method m : cm.getClass().getMethods()) {
                    if (!"startTethering".equals(m.getName())) continue;
                    Class<?>[] p = m.getParameterTypes();
                    if (p.length == 4) {
                        m.invoke(cm, TETHERING_WIFI, false, null, null);
                        return null;
                    } else if (p.length == 3) {
                        m.invoke(cm, TETHERING_WIFI, false, null);
                        return null;
                    }
                }
                return "no startTethering";
            } else {
                Method m = cm.getClass().getMethod("stopTethering", int.class);
                m.invoke(cm, TETHERING_WIFI);
                return null;
            }
        } catch (Throwable e) {
            return rootMessage(e);
        }
    }

    @SuppressWarnings("deprecation")
    private String tryLegacy(WifiManager wm, boolean enable) {
        try {
            Method m = wm.getClass().getMethod("setWifiApEnabled", WifiConfiguration.class, boolean.class);
            Object r = m.invoke(wm, null, enable);
            return Boolean.TRUE.equals(r) ? null : "returned false";
        } catch (Throwable e) {
            return rootMessage(e);
        }
    }

    private boolean verifyState(boolean wantOn) {
        for (int i = 0; i < 10; i++) {
            int st = getApState();
            if (wantOn && st == STATE_ENABLED) return true;
            if (!wantOn && st == STATE_DISABLED) return true;
            try { Thread.sleep(250); } catch (InterruptedException ignored) { break; }
        }
        return wantOn ? isActiveState(getApState()) : getApState() == STATE_DISABLED;
    }

    private static String rootMessage(Throwable e) {
        Throwable cur = e;
        while (cur.getCause() != null && cur.getCause() != cur) cur = cur.getCause();
        return cur.getClass().getSimpleName() + (cur.getMessage() == null ? "" : ":" + cur.getMessage());
    }

    private void notifyChanged() {
        if (onChanged != null) main.post(onChanged);
    }
}
