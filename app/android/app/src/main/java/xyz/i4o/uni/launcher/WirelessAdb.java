package xyz.i4o.uni.launcher;

import android.content.ClipData;
import android.content.ComponentName;
import android.content.ContentResolver;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.net.Uri;
import android.net.wifi.WifiManager;
import android.os.Build;
import android.os.Handler;
import android.os.SystemClock;
import android.provider.Settings;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.NetworkInterface;
import java.net.Socket;
import java.util.Collections;
import java.util.Enumeration;

import xyz.i4o.uni.launcher.integration.TransferFileProvider;

/**
 * 开机自动启动无线 adb。
 *
 * 真正改端口的事不在这个进程里做——那需要 system 域（写 {@code service.adb.tcp.port}
 * 和 {@code ctl.restart}）。这里只负责：验收同签名插件
 * {@code xyz.i4o.uni.adbbridge}（sharedUserId=android.uid.system，uid 1000），
 * 用 Service / 跳板 Activity 把插件进程拉起来，再探测 127.0.0.1:5555，
 * 并以插件回写的 {@code uni_adb_at} 心跳确认它真的跑过。
 *
 * 只在开关打开时动手；探测不到监听就继续重试。模拟器 qemu adbd 不会在
 * 5555 上监听，确认后停止重试，避免反复重启 adbd。
 */
public final class WirelessAdb {
    public static final int PORT = 5555;
    public static final String BRIDGE_PACKAGE = "xyz.i4o.uni.adbbridge";
    public static final String BRIDGE_RECEIVER = BRIDGE_PACKAGE + ".SetReceiver";
    public static final String BRIDGE_SERVICE = BRIDGE_PACKAGE + ".AdbBridgeService";
    public static final String BRIDGE_ACTIVITY = BRIDGE_PACKAGE + ".EnableActivity";
    public static final String BRIDGE_PERMISSION = "xyz.i4o.uni.adb.BRIDGE";
    public static final int BRIDGE_MIN_VERSION = 3;
    private static final String KEY_ENABLED = "bootWirelessAdb";
    private static final int FAST_ATTEMPTS = 6;
    private static final long RETRY_MS = 20000L;
    private static final long SLOW_RETRY_MS = 60000L;
    private static final long HEARTBEAT_WAIT_MS = 2000L;
    private static final long PORT_WAIT_MS = 20000L;

    private final Context context;
    private final SharedPreferences prefs;
    private final Handler main;
    private final Runnable publish;
    private final JSONObject state = new JSONObject();
    private boolean scheduled;
    private boolean running;

    public WirelessAdb(Context context, SharedPreferences prefs, Handler main, Runnable publish) {
        this.context = context.getApplicationContext();
        this.prefs = prefs;
        this.main = main;
        this.publish = publish;
    }

    public boolean enabled() { return prefs.getBoolean(KEY_ENABLED, false); }

    public void setEnabled(boolean value) {
        prefs.edit().putBoolean(KEY_ENABLED, value).apply();
        put("enabled", value);
        if (value) {
            if (!bridgeInstalled()) {
                put("bridge", false);
                put("state", "missing");
                put("reason", "未安装无线 ADB 插件，请到桌面插件中安装");
                put("listening", false);
                emit();
                return;
            }
            // 开关打开后立刻让插件按 unified-adb 路径开启无线 ADB，不再空等车机端口。
            ensureNow();
        } else {
            request(false);
            put("state", "off");
            put("reason", "");
            put("listening", false);
            put("attempt", 0);
        }
        emit();
    }

    /** 桥装没装（同签名的小 APK，uid 1000）。 */
    public boolean bridgeInstalled() {
        return isBridgeInstalled(context);
    }

    public static boolean isBridgeInstalled(Context context) {
        try {
            context.getPackageManager().getPackageInfo(BRIDGE_PACKAGE, 0);
            return true;
        } catch (Exception | LinkageError e) {
            return false;
        }
    }

    /** 插件已装、版本够新，并且真正跑在 system uid 1000。 */
    public static boolean isBridgeCurrent(Context context) {
        try {
            PackageInfo info = context.getPackageManager().getPackageInfo(BRIDGE_PACKAGE, 0);
            if (info.versionCode < BRIDGE_MIN_VERSION) return false;
            return bridgeUid(context) == android.os.Process.SYSTEM_UID;
        } catch (Exception | LinkageError e) {
            return false;
        }
    }

    public static int bridgeUid(Context context) {
        try {
            return context.getPackageManager().getApplicationInfo(BRIDGE_PACKAGE, 0).uid;
        } catch (Exception | LinkageError e) {
            return -1;
        }
    }

    private static final Object BRIDGE_INSTALL_LOCK = new Object();

    /**
     * 若车机尚未安装无线 ADB 桥，从内置 assets/uni-adb-bridge.apk 静默安装（需平台签名 INSTALL_PACKAGES）。
     * 必须在后台线程调用；返回最终是否已安装成功。
     */
    public static boolean ensureBridgeInstalled(Context context) {
        if (isBridgeCurrent(context)) return true;
        synchronized (BRIDGE_INSTALL_LOCK) {
            if (isBridgeCurrent(context)) return true;
            if (context.checkSelfPermission("android.permission.INSTALL_PACKAGES")
                    != PackageManager.PERMISSION_GRANTED) {
                return false;
            }
            java.io.InputStream asset;
            try {
                asset = context.getAssets().open("uni-adb-bridge.apk");
            } catch (Exception e) {
                return false;
            }
            final java.util.concurrent.CountDownLatch latch = new java.util.concurrent.CountDownLatch(1);
            String action = context.getPackageName() + ".ADB_BRIDGE_INSTALLED";
            android.content.BroadcastReceiver receiver = new android.content.BroadcastReceiver() {
                @Override public void onReceive(Context c, Intent i) {
                    try { c.unregisterReceiver(this); } catch (RuntimeException ignored) {}
                    latch.countDown();
                }
            };
            context.registerReceiver(receiver, new android.content.IntentFilter(action));
            int sessionId = -1;
            android.content.pm.PackageInstaller installer = context.getPackageManager().getPackageInstaller();
            try (java.io.InputStream in = asset) {
                android.content.pm.PackageInstaller.SessionParams params =
                        new android.content.pm.PackageInstaller.SessionParams(
                                android.content.pm.PackageInstaller.SessionParams.MODE_FULL_INSTALL);
                params.setAppPackageName(BRIDGE_PACKAGE);
                sessionId = installer.createSession(params);
                try (android.content.pm.PackageInstaller.Session session = installer.openSession(sessionId)) {
                    try (java.io.OutputStream out = session.openWrite("base.apk", 0, -1)) {
                        byte[] buf = new byte[16384];
                        int n;
                        while ((n = in.read(buf)) >= 0) out.write(buf, 0, n);
                        session.fsync(out);
                    }
                    int piFlags = android.app.PendingIntent.FLAG_UPDATE_CURRENT;
                    if (android.os.Build.VERSION.SDK_INT >= 31) {
                        piFlags |= android.app.PendingIntent.FLAG_MUTABLE;
                    }
                    android.app.PendingIntent result = android.app.PendingIntent.getBroadcast(
                            context, 754,
                            new Intent(action).setPackage(context.getPackageName()),
                            piFlags);
                    session.commit(result.getIntentSender());
                }
                latch.await(15, java.util.concurrent.TimeUnit.SECONDS);
            } catch (Exception e) {
                if (sessionId >= 0) {
                    try { installer.abandonSession(sessionId); } catch (RuntimeException ignored) {}
                }
            } finally {
                try { context.unregisterReceiver(receiver); } catch (RuntimeException ignored) {}
            }
            return isBridgeCurrent(context);
        }
    }

    /** 开机只排一次；开关打开、改完设置也会走这里。 */
    public void schedule() {
        if (!bridgeInstalled()) {
            put("bridge", false);
            put("state", enabled() ? "missing" : "off");
            put("reason", enabled() ? "未安装无线 ADB 插件，请到桌面插件中安装" : "");
            emit();
            return;
        }
        if (scheduled) { ensureOnce(false); return; }
        scheduled = true;
        main.postDelayed(new Runnable() { public void run() { ensureOnce(false); } }, 3000);
    }

    /** 开关打开后立刻让插件开启无线 ADB。 */
    public void ensureNow() {
        if (!bridgeInstalled()) {
            put("bridge", false);
            put("state", "missing");
            put("reason", "未安装无线 ADB 插件，请到桌面插件中安装");
            emit();
            return;
        }
        running = false;
        main.post(new Runnable() { public void run() { ensureOnce(true); } });
    }

    /** 系统包列表变化时刷新桥安装状态，刚装好桥组件后立即解除 missing。 */
    public void onPackagesChanged() {
        boolean installed = bridgeInstalled();
        String curState = state.optString("state", "");
        if (installed && ("missing".equals(curState) || !state.optBoolean("bridge", true))) {
            put("bridge", true);
            put("state", enabled() ? "idle" : "off");
            put("reason", "");
            emit();
            if (enabled()) ensureNow();
        } else if (!installed && !"missing".equals(curState)) {
            put("bridge", false);
            put("state", "missing");
            emit();
        }
    }

    /** 安装内置 assets/uni-adb-bridge.apk（有 INSTALL_PACKAGES 则静默安装，否则拉起系统安装器）。 */
    public void installBridge() {
        new Thread(new Runnable() {
            @Override public void run() {
                if (isBridgeCurrent(context)) {
                    main.post(new Runnable() {
                        @Override public void run() {
                            onPackagesChanged();
                            emit();
                        }
                    });
                    return;
                }
                if (context.checkSelfPermission("android.permission.INSTALL_PACKAGES")
                        == PackageManager.PERMISSION_GRANTED && ensureBridgeInstalled(context)) {
                    main.post(new Runnable() {
                        @Override public void run() {
                            onPackagesChanged();
                            emit();
                        }
                    });
                    return;
                }
                if (!xyz.i4o.uni.launcher.integration.PackageInstallHelper.canInstallPackages(context)) {
                    main.post(new Runnable() {
                        @Override public void run() {
                            try {
                                context.startActivity(
                                        xyz.i4o.uni.launcher.integration.PackageInstallHelper
                                                .buildUnknownSourcesIntent(context));
                                put("bridge", false);
                                put("state", "missing");
                                put("reason", "请先允许「安装未知来源应用」，授权后再点安装桥组件");
                            } catch (Exception e) {
                                put("bridge", false);
                                put("state", "missing");
                                put("reason", "无法打开未知来源安装权限设置：" + e.getClass().getSimpleName());
                            }
                            emit();
                        }
                    });
                    return;
                }
                File dir = new File(context.getFilesDir(), "transfers");
                if (!dir.exists() && !dir.mkdirs()) {
                    main.post(new Runnable() {
                        @Override public void run() {
                            put("state", "missing");
                            put("reason", "无法创建临时安装目录");
                            emit();
                        }
                    });
                    return;
                }
                File outFile = new File(dir, "uni-adb-bridge.apk");
                File tmpFile = new File(dir, "uni-adb-bridge.apk.tmp");
                try (InputStream in = context.getAssets().open("uni-adb-bridge.apk");
                     FileOutputStream out = new FileOutputStream(tmpFile)) {
                    byte[] buf = new byte[16384];
                    int n;
                    while ((n = in.read(buf)) >= 0) out.write(buf, 0, n);
                    out.getFD().sync();
                } catch (final Exception e) {
                    main.post(new Runnable() {
                        @Override public void run() {
                            put("state", "missing");
                            put("reason", "读取内置桥组件失败：" + e.getClass().getSimpleName());
                            emit();
                        }
                    });
                    return;
                }
                if (outFile.exists()) outFile.delete();
                if (!tmpFile.renameTo(outFile)) {
                    main.post(new Runnable() {
                        @Override public void run() {
                            put("state", "missing");
                            put("reason", "准备桥组件安装包失败");
                            emit();
                        }
                    });
                    return;
                }
                main.post(new Runnable() {
                    @Override public void run() {
                        try {
                            Uri uri = Uri.parse("content://" + TransferFileProvider.AUTHORITY + "/uni-adb-bridge.apk");
                            context.startActivity(xyz.i4o.uni.launcher.integration.PackageInstallHelper.buildInstallIntent(context, uri));
                            put("bridge", false);
                            put("state", "missing");
                            put("reason", "已拉起系统安装器，请确认安装 UNI-AdbBridge 组件");
                        } catch (Exception e) {
                            put("bridge", false);
                            put("state", "missing");
                            put("reason", "无法拉起系统安装器：" + e.getClass().getSimpleName());
                        }
                        emit();
                    }
                });
            }
        }, "wireless-adb-install").start();
    }

    private void ensureOnce(final boolean oneShot) {
        if (running) return;
        if (!oneShot && !enabled()) {
            put("enabled", false); put("state", "off"); put("reason", "");
            emit();
            return;
        }
        running = true;
        new Thread(new Runnable() {
            public void run() {
                JSONObject result;
                try {
                    result = attempt();
                } catch (Throwable error) {
                    result = new JSONObject();
                    try {
                        result.put("state", "failed")
                                .put("reason", "执行异常：" + error.getClass().getSimpleName());
                    } catch (Exception ignored) {}
                }
                final JSONObject done = result;
                main.post(new Runnable() {
                    public void run() {
                        merge(done);
                        running = false;
                        emit();
                        int attempt = state.optInt("attempt", 0);
                        String cur = state.optString("state");
                        boolean settled = "ready".equals(cur)
                                || "off".equals(cur)
                                || "missing".equals(cur)
                                || ("failed".equals(cur) && emulatorQemu());
                        if (!settled && enabled()) {
                            long delay = attempt < FAST_ATTEMPTS ? RETRY_MS : SLOW_RETRY_MS;
                            main.postDelayed(new Runnable() { public void run() { ensureOnce(false); } }, delay);
                        }
                    }
                });
            }
        }, "wireless-adb").start();
    }

    /**
     * 先尝试直接走 unified-adb 同款进程内开启路径（SystemProperties + ctl.restart / UsbManager）；
     * 若因非 uid 1000 被 SELinux 拒绝，则回落到内置同签名桥组件（xyz.i4o.uni.adbbridge）。
     */
    private boolean tryDirectEnable() {
        try {
            ContentResolver resolver = context.getContentResolver();
            try {
                Settings.Global.putString(resolver, "development_settings_enabled", "1");
                Settings.Global.putString(resolver, "adb_enabled", "1");
            } catch (Exception | LinkageError ignored) {}

            String serviceOrig = reflectGet("service.adb.tcp.port");
            try {
                reflectSet("service.adb.tcp.port", String.valueOf(PORT));
            } catch (Exception denied) {
                if (serviceOrig != null && !serviceOrig.isEmpty()) return false;
                reflectSet("persist.adb.tcp.port", String.valueOf(PORT));
            }
            String effective = reflectGet("service.adb.tcp.port");
            if (effective == null || effective.isEmpty()) {
                effective = reflectGet("persist.adb.tcp.port");
            }
            if (!String.valueOf(PORT).equals(effective)) return false;

            try {
                reflectSet("ctl.restart", "adbd");
            } catch (Exception controlDenied) {
                if (context.checkSelfPermission("android.permission.MANAGE_USB")
                        != PackageManager.PERMISSION_GRANTED) {
                    return false;
                }
                Object manager = context.getSystemService(Context.USB_SERVICE);
                if (manager == null) return false;
                long orig = ((Long) manager.getClass().getMethod("getCurrentFunctions").invoke(manager)).longValue();
                java.lang.reflect.Method setFn = manager.getClass().getMethod("setCurrentFunctions", long.class);
                try {
                    setFn.invoke(manager, orig == 4L ? 0L : 4L);
                    Thread.sleep(1500);
                } finally {
                    setFn.invoke(manager, orig);
                }
            }
            return waitForPort(6000);
        } catch (Exception | LinkageError ignored) {
            return false;
        }
    }

    private static String reflectGet(String key) throws Exception {
        Object val = Class.forName("android.os.SystemProperties")
                .getMethod("get", String.class)
                .invoke(null, key);
        return val == null ? "" : val.toString();
    }

    private static void reflectSet(String key, String value) throws Exception {
        Class.forName("android.os.SystemProperties")
                .getMethod("set", String.class, String.class)
                .invoke(null, key, value);
    }

    /** 一轮：验收插件 → 拉起进程 → 等心跳 → 探测端口。工作线程。 */
    private JSONObject attempt() {
        JSONObject out = new JSONObject();
        int attempt = state.optInt("attempt", 0) + 1;

        if (!isBridgeInstalled(context)) {
            return fill(out, "missing",
                    "未安装无线 ADB 插件，请到桌面插件中安装",
                    attempt, false, false);
        }
        if (!isBridgeCurrent(context)) {
            if (context.checkSelfPermission("android.permission.INSTALL_PACKAGES")
                    == PackageManager.PERMISSION_GRANTED) {
                ensureBridgeInstalled(context);
            }
            if (!isBridgeCurrent(context)) {
                int uid = bridgeUid(context);
                String reason = uid > 0 && uid != android.os.Process.SYSTEM_UID
                        ? "插件未运行在系统 UID 1000"
                        : "请更新无线 ADB 插件";
                return fill(out, "failed", reason, attempt, true, false);
            }
        }
        if (context.checkSelfPermission(BRIDGE_PERMISSION)
                != PackageManager.PERMISSION_GRANTED) {
            return fill(out, "failed",
                    "桌面尚未获得无线 ADB 插件调用权限，请重启桌面后重试",
                    attempt, true, false);
        }

        long before = bridgeAt();
        boolean started = invokeBridge(context, true, before);
        boolean listening = waitForPort(PORT_WAIT_MS);
        String bridgeState = globalString("uni_adb_state");
        String bridgeDetail = globalString("uni_adb_detail");
        boolean beat = bridgeAt() > before;

        String stateValue;
        String reason;
        if (listening && beat) {
            stateValue = "ready";
            reason = "";
        } else if (listening) {
            // Port is already open from a previous session; still require a fresh heartbeat
            // so a stale 5555 listener is not mistaken for this request succeeding.
            stateValue = "pending";
            reason = "5555 已监听，但插件没有回报本次开启结果";
        } else if ("blocked".equals(bridgeState) || "failed".equals(bridgeState)) {
            stateValue = bridgeState;
            reason = bridgeDetail;
        } else if (!started || !beat) {
            stateValue = "failed";
            reason = "插件进程没有起来";
        } else if (emulatorQemu()) {
            stateValue = "failed";
            reason = "插件已写入 5555 并重启 adbd，但这台模拟器的 adbd 走 qemu 通道，不会在 5555 端口监听";
        } else if (bridgeDetail != null && !bridgeDetail.isEmpty()) {
            stateValue = "pending";
            reason = bridgeDetail;
        } else {
            stateValue = "pending";
            reason = "已写入 5555 端口并重启 adbd，但 5555 尚未监听";
        }
        return fill(out, stateValue, reason, attempt, true, listening && beat);
    }

    private JSONObject fill(JSONObject out, String stateValue, String reason,
                            int attempt, boolean bridge, boolean listening) {
        try {
            out.put("enabled", enabled())
                    .put("attempt", attempt)
                    .put("port", PORT)
                    .put("portProperty", globalString("uni_adb_state") == null ? "" : property())
                    .put("bridge", bridge)
                    .put("listening", listening)
                    .put("address", address())
                    .put("state", stateValue)
                    .put("reason", reason == null ? "" : reason)
                    .put("updatedAtMs", System.currentTimeMillis());
        } catch (Exception ignored) {}
        return out;
    }

    /** 拉起插件进程：先 Service，失败再走跳板 Activity。不等待，避免卡住主线程。 */
    private boolean request(boolean on) {
        boolean started = startBridgeService(context, on);
        if (!started) started = startBridgeActivity(context, on);
        return started;
    }

    /**
     * 供桌面与 DebugBridge 共用。{@code beforeAt} 是调用前的 {@code uni_adb_at}；
     * 传入 {@code Long.MIN_VALUE} 时只负责拉起，不等心跳。
     */
    public static boolean invokeBridge(Context context, boolean enabled, long beforeAt) {
        Context app = context.getApplicationContext();
        boolean started = startBridgeService(app, enabled);
        if (beforeAt == Long.MIN_VALUE) return started || startBridgeActivity(app, enabled);
        if (waitHeartbeat(app, beforeAt, HEARTBEAT_WAIT_MS)) return true;
        started = startBridgeActivity(app, enabled) || started;
        return waitHeartbeat(app, beforeAt, HEARTBEAT_WAIT_MS) || started;
    }

    public static boolean invokeBridge(Context context, boolean enabled) {
        return invokeBridge(context, enabled, bridgeAt(context));
    }

    private static boolean startBridgeService(Context context, boolean enabled) {
        try {
            Intent intent = new Intent();
            intent.setComponent(new ComponentName(BRIDGE_PACKAGE, BRIDGE_SERVICE));
            intent.putExtra("enabled", enabled);
            intent.addFlags(Intent.FLAG_INCLUDE_STOPPED_PACKAGES);
            return context.startService(intent) != null;
        } catch (Exception | LinkageError e) {
            return false;
        }
    }

    private static boolean startBridgeActivity(Context context, boolean enabled) {
        try {
            Intent intent = new Intent();
            intent.setComponent(new ComponentName(BRIDGE_PACKAGE, BRIDGE_ACTIVITY));
            intent.putExtra("enabled", enabled);
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK
                    | Intent.FLAG_ACTIVITY_NO_ANIMATION
                    | Intent.FLAG_ACTIVITY_EXCLUDE_FROM_RECENTS
                    | Intent.FLAG_INCLUDE_STOPPED_PACKAGES);
            context.startActivity(intent);
            return true;
        } catch (Exception | LinkageError e) {
            return false;
        }
    }

    private long bridgeAt() {
        return bridgeAt(context);
    }

    private static long bridgeAt(Context context) {
        try {
            String raw = Settings.Global.getString(context.getContentResolver(), "uni_adb_at");
            if (raw == null || raw.isEmpty()) return 0L;
            return Long.parseLong(raw);
        } catch (Exception | LinkageError e) {
            return 0L;
        }
    }

    private static boolean waitHeartbeat(Context context, long beforeAt, long timeoutMs) {
        long deadline = SystemClock.elapsedRealtime() + timeoutMs;
        while (SystemClock.elapsedRealtime() < deadline) {
            if (bridgeAt(context) > beforeAt) return true;
            try { Thread.sleep(100); } catch (InterruptedException ignored) {}
        }
        return bridgeAt(context) > beforeAt;
    }

    private boolean waitForPort(long timeoutMs) {
        long deadline = SystemClock.elapsedRealtime() + timeoutMs;
        while (SystemClock.elapsedRealtime() < deadline) {
            if (listening()) return true;
            try { Thread.sleep(300); } catch (InterruptedException ignored) {}
        }
        return listening();
    }

    private boolean emulatorQemu() {
        try {
            if ("1".equals(reflectGet("ro.kernel.qemu"))) return true;
            String hardware = reflectGet("ro.hardware");
            return "ranchu".equals(hardware) || "goldfish".equals(hardware);
        } catch (Exception | LinkageError ignored) {
            return false;
        }
    }

    private boolean listening() {
        Socket socket = new Socket();
        try {
            socket.connect(new InetSocketAddress("127.0.0.1", PORT), 400);
            return true;
        } catch (Exception | LinkageError e) {
            return false;
        } finally {
            try { socket.close(); } catch (Exception ignored) {}
        }
    }

    /** 端口属性只读（写要靠桥）；getprop 不受 hidden API 限制。 */
    private String property() {
        Process process = null;
        try {
            process = new ProcessBuilder("getprop", "service.adb.tcp.port")
                    .redirectErrorStream(true).start();
            java.io.BufferedReader reader = new java.io.BufferedReader(
                    new java.io.InputStreamReader(process.getInputStream()));
            String line = reader.readLine();
            process.waitFor();
            return line == null ? "" : line.trim();
        } catch (Exception | LinkageError e) {
            return "";
        } finally {
            if (process != null) process.destroy();
        }
    }

    private String globalString(String key) {
        try {
            ContentResolver resolver = context.getContentResolver();
            return Settings.Global.getString(resolver, key);
        } catch (Exception | LinkageError e) {
            return null;
        }
    }

    /** 本机 wlan0 的 IPv4，给设置页显示「adb connect IP:5555」。 */
    private String address() {
        String ip = null;
        try {
            WifiManager wifi = (WifiManager) context.getApplicationContext()
                    .getSystemService(Context.WIFI_SERVICE);
            if (wifi != null) {
                int raw = wifi.getConnectionInfo().getIpAddress();
                if (raw != 0) {
                    ip = (raw & 0xFF) + "." + ((raw >> 8) & 0xFF) + "."
                            + ((raw >> 16) & 0xFF) + "." + ((raw >> 24) & 0xFF);
                }
            }
        } catch (Exception | LinkageError ignored) {}
        if (ip == null || ip.isEmpty() || "0.0.0.0".equals(ip)) {
            try {
                Enumeration<NetworkInterface> all = NetworkInterface.getNetworkInterfaces();
                for (NetworkInterface n : all == null
                        ? Collections.<NetworkInterface>emptyList() : Collections.list(all)) {
                    if (!n.isUp() || n.isLoopback()) continue;
                    for (InetAddress address : Collections.list(n.getInetAddresses())) {
                        if (address instanceof Inet4Address && !address.isLoopbackAddress()) {
                            ip = address.getHostAddress();
                            break;
                        }
                    }
                    if (ip != null) break;
                }
            } catch (Exception | LinkageError ignored) {}
        }
        return (ip == null || ip.isEmpty() ? "" : ip) + ":" + PORT;
    }

    private void merge(JSONObject patch) {
        try {
            for (java.util.Iterator<String> keys = patch.keys(); keys.hasNext(); ) {
                String key = keys.next();
                state.put(key, patch.opt(key));
            }
        } catch (Exception ignored) {}
    }

    private void put(String key, Object value) {
        try { state.put(key, value); } catch (Exception ignored) {}
    }

    private void emit() {
        put("enabled", enabled());
        if (publish != null) publish.run();
    }

    /** 卸载无线 ADB 插件。先让插件关掉无线端口，再走系统卸载。 */
    public void uninstallBridge() {
        request(false);
        new Thread(new Runnable() {
            @Override public void run() {
                if (!isBridgeInstalled(context)) {
                    main.post(new Runnable() {
                        @Override public void run() { onPackagesChanged(); emit(); }
                    });
                    return;
                }
                boolean silent = context.checkSelfPermission("android.permission.DELETE_PACKAGES")
                        == PackageManager.PERMISSION_GRANTED
                        || context.checkSelfPermission("android.permission.INSTALL_PACKAGES")
                        == PackageManager.PERMISSION_GRANTED;
                if (silent) {
                    try {
                        android.content.pm.PackageInstaller installer =
                                context.getPackageManager().getPackageInstaller();
                        String action = context.getPackageName() + ".ADB_BRIDGE_UNINSTALLED";
                        int piFlags = android.app.PendingIntent.FLAG_UPDATE_CURRENT;
                        if (android.os.Build.VERSION.SDK_INT >= 31) {
                            piFlags |= android.app.PendingIntent.FLAG_MUTABLE;
                        }
                        android.app.PendingIntent result = android.app.PendingIntent.getBroadcast(
                                context, 755,
                                new Intent(action).setPackage(context.getPackageName()),
                                piFlags);
                        installer.uninstall(BRIDGE_PACKAGE, result.getIntentSender());
                    } catch (Exception ignored) {
                        silent = false;
                    }
                }
                if (!silent) {
                    main.post(new Runnable() {
                        @Override public void run() {
                            try {
                                context.startActivity(new Intent(Intent.ACTION_UNINSTALL_PACKAGE,
                                        Uri.parse("package:" + BRIDGE_PACKAGE))
                                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
                                put("reason", "已拉起系统卸载器，请确认卸载无线 ADB 插件");
                            } catch (Exception e) {
                                put("reason", "无法卸载无线 ADB 插件：" + e.getClass().getSimpleName());
                            }
                            emit();
                        }
                    });
                    return;
                }
                main.postDelayed(new Runnable() {
                    @Override public void run() { onPackagesChanged(); emit(); }
                }, 800);
            }
        }, "wireless-adb-uninstall").start();
    }

    public JSONArray plugins() {
        JSONArray out = new JSONArray();
        try {
            JSONObject plugin = new JSONObject();
            plugin.put("id", "wireless-adb")
                    .put("name", "无线 ADB")
                    .put("package", BRIDGE_PACKAGE)
                    .put("installed", bridgeInstalled())
                    .put("summary", "开启车机无线 ADB 调试端口，供电脑 adb connect 使用");
            out.put(plugin);
        } catch (Exception ignored) {}
        return out;
    }

    /** 给 Dart 的快照；字段固定，缺省也补齐。 */
    public JSONObject snapshot() {
        JSONObject out = new JSONObject();
        boolean bridge = bridgeInstalled();
        try {
            out.put("enabled", enabled())
                    .put("port", PORT)
                    .put("portProperty", state.optString("portProperty", ""))
                    .put("bridge", bridge)
                    .put("listening", state.optBoolean("listening", false))
                    .put("address", state.optString("address", ":" + PORT))
                    .put("state", state.optString("state",
                            bridge ? (enabled() ? "idle" : "off") : "missing"))
                    .put("reason", state.optString("reason", ""))
                    .put("attempt", state.optInt("attempt", 0))
                    .put("updatedAtMs", state.optLong("updatedAtMs", 0))
                    .put("plugins", plugins());
        } catch (Exception ignored) {}
        return out;
    }
}
