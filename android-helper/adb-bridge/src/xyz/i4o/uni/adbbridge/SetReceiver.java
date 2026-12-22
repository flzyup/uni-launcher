package xyz.i4o.uni.adbbridge;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.os.IBinder;
import android.provider.Settings;

import java.lang.reflect.Method;

/** Compatibility entry: wake the service instead of doing the long work here. */
public final class SetReceiver extends BroadcastReceiver {
    private static final String ACTION_SYSOPT = "xyz.i4o.uni.adb.SYSOPT";

    private static final String[][] LGE_LOG_PROPS = new String[][]{
            {"persist.vendor.lge.service.main.enable", "5"},
            {"persist.vendor.lge.service.system.enable", "5"},
            {"persist.vendor.lge.service.kernel.enable", "3"},
            {"persist.vendor.lge.service.events.enable", "3"},
            {"persist.vendor.lge.service.power.enable", "3"},
            {"persist.vendor.lge.service.memory.enable", "3"},
            {"persist.vendor.lge.service.radio.enable", "3"},
    };

    @Override
    public void onReceive(final Context context, final Intent intent) {
        final String action = intent != null ? intent.getAction() : null;
        if (ACTION_SYSOPT.equals(action)) {
            final String op = intent.getStringExtra("op");
            final String token = intent.getStringExtra("token");
            final boolean disable = intent.getBooleanExtra("disable", true);
            final String[] pkgs = intent.getStringArrayExtra("pkgs");
            final String[] modes = intent.getStringArrayExtra("modes");
            final PendingResult result = goAsync();
            new Thread(new Runnable() {
                @Override public void run() {
                    try {
                        if ("lge_logger".equals(op)) {
                            handleLgeLogger(context, disable, token);
                        } else if ("aot_compile".equals(op)) {
                            handleAotCompile(context, pkgs, modes, token);
                        }
                    } finally {
                        result.finish();
                    }
                }
            }, "uni-sysopt-bridge").start();
            return;
        }

        final boolean enabled = intent != null && intent.getBooleanExtra("enabled", true);
        BridgeController.heartbeat(context, enabled ? "插件已启动" : "插件正在关闭无线 ADB");
        try {
            Intent service = new Intent(context, AdbBridgeService.class);
            service.putExtra(AdbBridgeService.EXTRA_ENABLED, enabled);
            context.startService(service);
            return;
        } catch (RuntimeException ignored) {
        }
        final PendingResult result = goAsync();
        new Thread(new Runnable() {
            @Override public void run() {
                try {
                    BridgeController.setSavedEnabled(context, enabled);
                    BridgeController.apply(context, enabled);
                } finally {
                    result.finish();
                }
            }
        }, "uni-adb-set").start();
    }

    private static void handleLgeLogger(Context ctx, boolean disable, String token) {
        String status;
        try {
            for (String[] pair : LGE_LOG_PROPS) {
                AndroidAccess.setProperty(pair[0], disable ? "0" : pair[1]);
            }
            if (disable) {
                AndroidAccess.setProperty("persist.vendor.lge.service.removelog", "1");
            }
            String v = AndroidAccess.property(LGE_LOG_PROPS[0][0]);
            boolean ok = disable ? "0".equals(v) : LGE_LOG_PROPS[0][1].equals(v);
            status = (token != null ? token : "") + "|" + (ok ? "ok" : "fail") + "|" + v;
        } catch (Throwable t) {
            status = (token != null ? token : "") + "|err|" + AndroidAccess.describe(t);
        }
        try {
            Settings.Global.putString(ctx.getContentResolver(), "uni_sysopt_lge_res", status);
        } catch (Throwable ignored) {}
    }

    private static void handleAotCompile(Context ctx, String[] pkgs, String[] modes, String token) {
        int ok = 0;
        int fail = 0;
        int total = (pkgs != null && modes != null) ? Math.min(pkgs.length, modes.length) : 0;
        String errMsg = "";
        try {
            Class<?> smCls = Class.forName("android.os.ServiceManager");
            Object binder = smCls.getMethod("getService", String.class).invoke(null, "package");
            Class<?> stubCls = Class.forName("android.content.pm.IPackageManager$Stub");
            Object ipm = stubCls.getMethod("asInterface", IBinder.class).invoke(null, binder);
            Method performDexOptMode = ipm.getClass().getMethod(
                    "performDexOptMode",
                    String.class, boolean.class, String.class,
                    boolean.class, boolean.class, String.class
            );
            for (int i = 0; i < total; i++) {
                String pkg = pkgs[i];
                String mode = modes[i];
                boolean checkProfiles = "speed-profile".equals(mode);
                try {
                    Object res = performDexOptMode.invoke(ipm, pkg, checkProfiles, mode, true, true, null);
                    if (Boolean.TRUE.equals(res)) ok++;
                    else fail++;
                } catch (Throwable t) {
                    fail++;
                    errMsg = AndroidAccess.describe(t);
                }
            }
        } catch (Throwable t) {
            fail = total;
            errMsg = AndroidAccess.describe(t);
        }
        String val = (token != null ? token : "") + "|" + ok + "|" + fail + "|" + total + "|" + errMsg;
        try {
            Settings.Global.putString(ctx.getContentResolver(), "uni_sysopt_aot_res", val);
        } catch (Throwable ignored) {}
    }
}
