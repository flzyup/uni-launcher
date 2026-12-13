package xyz.i4o.uni.adbbridge;

import android.content.ComponentName;
import android.content.ContentResolver;
import android.content.Context;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.os.Process;
import android.provider.Settings;

/**
 * Coordinates unified-adb's DebugSettings + PortSwitch and writes status back to Settings.Global.
 */
public final class BridgeController {
    private static final String PREFS = "uni_adb_bridge";
    private static final String KEY_ENABLED = "enabled";
    private static final ComponentName DEV_COMPONENT = new ComponentName(
            "com.android.settings",
            "com.android.settings.Settings$DevelopmentSettingsDashboardActivity");

    private BridgeController() {}

    public static void setSavedEnabled(Context context, boolean enabled) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .edit()
                .putBoolean(KEY_ENABLED, enabled)
                .apply();
    }

    public static boolean isSavedEnabled(Context context) {
        return context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .getBoolean(KEY_ENABLED, false);
    }

    public static synchronized void apply(Context rawContext, boolean enabled) {
        Context context = rawContext.getApplicationContext();
        ContentResolver resolver = context.getContentResolver();
        if (!enabled) {
            try {
                portSwitch(context).restore();
            } catch (Exception ignored) {
                try {
                    AndroidAccess.setProperty(PortSwitch.SERVICE, "-1");
                    AndroidAccess.restartAdbd(context);
                } catch (Exception ignoredToo) {
                }
            }
            writeStatus(resolver, "off", "");
            return;
        }

        if (Process.myUid() != Process.SYSTEM_UID) {
            writeStatus(resolver, "blocked",
                    "桥组件未运行在系统 UID 1000（uid=" + Process.myUid() + "），需平台证书签名");
            return;
        }

        try {
            debugSettings(context).enable();
            portSwitch(context).enable();
            boolean listening = AndroidAccess.waitForPort(true);
            if (listening) {
                writeStatus(resolver, "ready", "");
            } else {
                writeStatus(resolver, "pending", "已写入 5555 端口并重启 adbd，等待 5555 监听就绪");
            }
        } catch (Throwable error) {
            String msg = AndroidAccess.describe(error);
            String lower = msg.toLowerCase();
            String state = (error instanceof SecurityException || lower.contains("denied") || lower.contains("permission"))
                    ? "blocked" : "failed";
            writeStatus(resolver, state, msg);
        }
    }

    private static DebugSettings debugSettings(final Context context) {
        final ContentResolver resolver = context.getContentResolver();
        final SharedPreferences prefs = context.getSharedPreferences("original_settings", Context.MODE_PRIVATE);
        DebugSettings.Backend backend = new DebugSettings.Backend() {
            @Override public String get(String key) {
                String value = Settings.Global.getString(resolver, key);
                return value == null ? "0" : value;
            }
            @Override public boolean put(String key, String value) {
                return Settings.Global.putString(resolver, key, value);
            }
            @Override public int componentState() {
                if (context.checkSelfPermission("android.permission.CHANGE_COMPONENT_ENABLED_STATE")
                        != PackageManager.PERMISSION_GRANTED) {
                    return DebugSettings.NO_COMPONENT;
                }
                try {
                    PackageManager pm = context.getPackageManager();
                    pm.getActivityInfo(DEV_COMPONENT, 0);
                    return pm.getComponentEnabledSetting(DEV_COMPONENT);
                } catch (Exception e) {
                    return DebugSettings.NO_COMPONENT;
                }
            }
            @Override public void componentState(int state) {
                if (state == DebugSettings.NO_COMPONENT) return;
                try {
                    context.getPackageManager().setComponentEnabledSetting(
                            DEV_COMPONENT, state, PackageManager.DONT_KILL_APP);
                } catch (Exception ignored) {
                }
            }
        };
        DebugSettings.Store store = new DebugSettings.Store() {
            @Override public DebugSettings.Snapshot load() {
                if (!prefs.contains("saved")) return null;
                return new DebugSettings.Snapshot(
                        prefs.getString("dev", "0"),
                        prefs.getString("adb", "0"),
                        prefs.getInt("component", DebugSettings.NO_COMPONENT));
            }
            @Override public void save(DebugSettings.Snapshot s) {
                prefs.edit().putBoolean("saved", true)
                        .putString("dev", s.dev)
                        .putString("adb", s.adb)
                        .putInt("component", s.component)
                        .apply();
            }
            @Override public void clear() { prefs.edit().clear().apply(); }
        };
        return new DebugSettings(backend, store);
    }

    private static PortSwitch portSwitch(final Context context) {
        final SharedPreferences prefs = context.getSharedPreferences("original_port", Context.MODE_PRIVATE);
        PortSwitch.Backend backend = new PortSwitch.Backend() {
            @Override public String get(String key) throws Exception { return AndroidAccess.property(key); }
            @Override public void set(String key, String value) throws Exception { AndroidAccess.setProperty(key, value); }
            @Override public void restart() throws Exception { AndroidAccess.restartAdbd(context); }
        };
        PortSwitch.Store store = new PortSwitch.Store() {
            @Override public PortSwitch.Snapshot load() {
                if (!prefs.contains("saved")) return null;
                return new PortSwitch.Snapshot(
                        prefs.getString("service", ""),
                        prefs.getString("persist", ""));
            }
            @Override public void save(PortSwitch.Snapshot v) {
                prefs.edit().putBoolean("saved", true)
                        .putString("service", v.service)
                        .putString("persist", v.persist)
                        .apply();
            }
            @Override public void clear() { prefs.edit().clear().apply(); }
        };
        return new PortSwitch(backend, store);
    }

    private static void writeStatus(ContentResolver resolver, String state, String detail) {
        try {
            Settings.Global.putString(resolver, "uni_adb_state", state);
            Settings.Global.putString(resolver, "uni_adb_detail", detail == null ? "" : detail);
            Settings.Global.putString(resolver, "uni_adb_at", String.valueOf(System.currentTimeMillis()));
        } catch (Exception ignored) {
        }
    }
}
