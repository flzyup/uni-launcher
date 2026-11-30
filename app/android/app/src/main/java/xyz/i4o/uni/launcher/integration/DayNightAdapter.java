package xyz.i4o.uni.launcher.integration;

import android.content.BroadcastReceiver;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.SharedPreferences;
import android.content.res.Configuration;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import java.lang.reflect.InvocationHandler;
import java.lang.reflect.Method;
import java.lang.reflect.Proxy;
import java.util.Calendar;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.ScheduledFuture;
import java.util.concurrent.TimeUnit;
import org.json.JSONObject;
import xyz.i4o.uni.launcher.core.DayNightPolicy;
import xyz.i4o.uni.launcher.log.LogTags;
import xyz.i4o.uni.launcher.log.UniLog;

/**
 * 真实日夜模式联动适配器：AdaptAPI 车机大灯/光感 + 高德日夜广播 + 本地定时。
 *
 * <p>性能与退避设计（对齐 CarDesk 2.0.0 验证方案）：
 * <ul>
 *   <li>全部 AdaptAPI 反射调用都在独立单线程后台执行，主线程 {@link #isNight()} 只读 volatile 缓存；</li>
 *   <li>挂载失败指数退避（5→10→20→30s），{@code getDayNight()} 返回不支持值（如 0）退避 30s，不刷屏；</li>
 *   <li>桌面切后台（{@link #setForeground(boolean)}）自动暂停周期轮询，仅保留被动广播/回调监听，回到前台立即补采一帧。</li>
 * </ul>
 */
public final class DayNightAdapter {
    private static final String CLS_DEVICE = "com.ecarx.xui.adaptapi.device.Device";
    private static final String CLS_CALLBACK =
            "com.ecarx.xui.adaptapi.device.daynigntmode.IDayNightMode$IDayNightChangeCallBack";

    private static final String KEY_STRATEGY = "dayNightStrategy";
    private static final String KEY_DAY_START = "dayNightDayStartMin";
    private static final String KEY_NIGHT_START = "dayNightNightStartMin";
    private static final String KEY_SYNC_AMAP = "dayNightSyncAmap";

    private static final long INITIAL_RETRY_MS = 5_000L;
    private static final long MAX_RETRY_MS = 30_000L;
    private static final long UNSUPPORTED_BACKOFF_MS = 30_000L;
    private static final long DEBOUNCE_MS = 400L;
    private static final long POLL_INTERVAL_SEC = 15L;

    private final Context context;
    private final SharedPreferences prefs;
    private final Runnable onChanged;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ScheduledExecutorService worker = Executors.newSingleThreadScheduledExecutor(r -> {
        Thread t = new Thread(r, "uni-daynight");
        t.setDaemon(true);
        return t;
    });

    private volatile boolean started;
    private volatile boolean foreground = true;
    private volatile Boolean sensorNight;
    private volatile Boolean amapNight;
    private volatile boolean lastResolvedNight;
    private volatile String lastActiveSource = DayNightPolicy.STRATEGY_SYSTEM;

    // 仅在 worker 线程访问的 AdaptAPI 句柄与退避状态
    private Object device;
    private Object dayNightMode;
    private Method getDayNightMethod;
    private boolean callbackRegistered;
    private long lastAttemptAt;
    private long retryIntervalMs = INITIAL_RETRY_MS;
    private int attachFailCount;
    private long lastUnsupportedAt;
    private ScheduledFuture<?> pollFuture;

    private Boolean pendingSensorNight;
    private final Runnable applySensorDebounce = () -> {
        Boolean next = pendingSensorNight;
        pendingSensorNight = null;
        if (next != null) {
            sensorNight = next;
            evaluateAndNotify("sensor-callback");
        }
    };

    private final BroadcastReceiver amapReceiver = new BroadcastReceiver() {
        @Override
        public void onReceive(Context c, Intent intent) {
            if (intent == null || !DayNightPolicy.AMAP_ACTION_SEND.equals(intent.getAction())) return;
            int keyType = intent.getIntExtra(DayNightPolicy.AMAP_KEY_TYPE, -1);
            if (keyType != DayNightPolicy.AMAP_KEY_AUTO_STATUS) return;
            int extraState = intent.getIntExtra(DayNightPolicy.AMAP_EXTRA_STATE, -1);
            Boolean night = DayNightPolicy.nightFromAmapState(extraState);
            if (night == null) return;
            if (!night.equals(amapNight)) {
                amapNight = night;
                UniLog.i(LogTags.APP, "收到高德日夜信号", "night", night, "state", extraState);
                evaluateAndNotify("amap-broadcast");
            }
        }
    };

    private boolean receiverRegistered;

    public DayNightAdapter(Context context, SharedPreferences prefs, Runnable onChanged) {
        this.context = context.getApplicationContext();
        this.prefs = prefs;
        this.onChanged = onChanged;
        this.lastResolvedNight = systemNight();
    }

    public String strategy() {
        return DayNightPolicy.normalizeStrategy(prefs.getString(KEY_STRATEGY, DayNightPolicy.STRATEGY_SYSTEM));
    }

    public int dayStartMin() {
        return DayNightPolicy.clampMinute(
                prefs.getInt(KEY_DAY_START, DayNightPolicy.DEFAULT_DAY_START_MIN),
                DayNightPolicy.DEFAULT_DAY_START_MIN);
    }

    public int nightStartMin() {
        return DayNightPolicy.clampMinute(
                prefs.getInt(KEY_NIGHT_START, DayNightPolicy.DEFAULT_NIGHT_START_MIN),
                DayNightPolicy.DEFAULT_NIGHT_START_MIN);
    }

    public boolean syncAmap() {
        return prefs.getBoolean(KEY_SYNC_AMAP, false);
    }

    public void setStrategy(String raw) {
        String normalized = DayNightPolicy.normalizeStrategy(raw);
        prefs.edit().putString(KEY_STRATEGY, normalized).apply();
        UniLog.i(LogTags.APP, "切换日夜联动策略", "strategy", normalized);
        if (DayNightPolicy.STRATEGY_AMAP.equals(normalized)) {
            queryAmapDayNight();
        } else if (DayNightPolicy.STRATEGY_SENSOR.equals(normalized)) {
            scheduleImmediateSample();
        }
        evaluateAndNotify("strategy-change");
    }

    public void setSchedule(int dayStartMin, int nightStartMin) {
        int d = DayNightPolicy.clampMinute(dayStartMin, DayNightPolicy.DEFAULT_DAY_START_MIN);
        int n = DayNightPolicy.clampMinute(nightStartMin, DayNightPolicy.DEFAULT_NIGHT_START_MIN);
        prefs.edit().putInt(KEY_DAY_START, d).putInt(KEY_NIGHT_START, n).apply();
        evaluateAndNotify("schedule-change");
    }

    public void setSyncAmap(boolean enabled) {
        prefs.edit().putBoolean(KEY_SYNC_AMAP, enabled).apply();
        if (enabled) {
            pushNightToAmap(isNight());
        }
        if (onChanged != null) main.post(onChanged);
    }

    public synchronized void start() {
        if (started) return;
        started = true;
        if (!receiverRegistered) {
            try {
                context.registerReceiver(amapReceiver, new IntentFilter(DayNightPolicy.AMAP_ACTION_SEND));
                receiverRegistered = true;
            } catch (Throwable e) {
                UniLog.w(LogTags.APP, "注册高德日夜广播失败", e);
            }
        }
        if (DayNightPolicy.STRATEGY_AMAP.equals(strategy())) {
            queryAmapDayNight();
        }
        reschedulePolling();
    }

    public synchronized void stop() {
        if (!started) return;
        started = false;
        cancelPolling();
        main.removeCallbacks(applySensorDebounce);
        if (receiverRegistered) {
            try { context.unregisterReceiver(amapReceiver); } catch (Throwable ignored) {}
            receiverRegistered = false;
        }
    }

    /** 桌面切前后台时联动休眠：后台暂停定时轮询，回前台立即补采一帧。 */
    public synchronized void setForeground(boolean visible) {
        if (this.foreground == visible) return;
        this.foreground = visible;
        if (!started) return;
        if (visible) {
            reschedulePolling();
        } else {
            cancelPolling();
        }
    }

    /** 仅在主线程/任意线程无锁计算当前是否为夜间。 */
    public boolean isNight() {
        DayNightPolicy.Decision decision = resolveCurrent();
        lastResolvedNight = decision.night;
        lastActiveSource = decision.activeSource;
        return decision.night;
    }

    public JSONObject snapshot() {
        DayNightPolicy.Decision decision = resolveCurrent();
        lastResolvedNight = decision.night;
        lastActiveSource = decision.activeSource;
        JSONObject out = new JSONObject();
        try {
            out.put("night", decision.night)
                .put("strategy", strategy())
                .put("activeSource", decision.activeSource)
                .put("dayStartMin", dayStartMin())
                .put("nightStartMin", nightStartMin())
                .put("syncAmap", syncAmap())
                .put("systemNight", systemNight())
                .put("sensorSupported", callbackRegistered || sensorNight != null)
                .put("foreground", foreground);
            if (sensorNight != null) out.put("sensorNight", sensorNight.booleanValue());
            if (amapNight != null) out.put("amapNight", amapNight.booleanValue());
        } catch (Exception ignored) {}
        return out;
    }

    private DayNightPolicy.Decision resolveCurrent() {
        Calendar cal = Calendar.getInstance();
        int minute = DayNightPolicy.minuteOfDay(cal.get(Calendar.HOUR_OF_DAY), cal.get(Calendar.MINUTE));
        return DayNightPolicy.resolve(
                strategy(),
                minute,
                dayStartMin(),
                nightStartMin(),
                amapNight,
                sensorNight,
                systemNight());
    }

    private boolean systemNight() {
        try {
            return (context.getResources().getConfiguration().uiMode
                    & Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES;
        } catch (Throwable ignored) {
            return false;
        }
    }

    private synchronized void reschedulePolling() {
        cancelPolling();
        if (!started || !foreground) return;
        try {
            pollFuture = worker.scheduleWithFixedDelay(
                    this::pollOnWorker, 0, POLL_INTERVAL_SEC, TimeUnit.SECONDS);
        } catch (Throwable ignored) {}
    }

    private synchronized void cancelPolling() {
        if (pollFuture != null) {
            pollFuture.cancel(false);
            pollFuture = null;
        }
    }

    private void scheduleImmediateSample() {
        if (!started) return;
        try {
            worker.execute(this::pollOnWorker);
        } catch (Throwable ignored) {}
    }

    private void pollOnWorker() {
        if (!started) return;
        String current = strategy();
        if (DayNightPolicy.STRATEGY_SENSOR.equals(current) || DayNightPolicy.STRATEGY_AMAP.equals(current)) {
            pollAdaptapiSensor();
        }
        evaluateAndNotify("poll");
    }

    private void pollAdaptapiSensor() {
        if (!callbackRegistered) {
            attachAdaptapi();
        }
        if (dayNightMode == null || getDayNightMethod == null) return;
        long now = SystemClock.elapsedRealtime();
        if (lastUnsupportedAt > 0 && now - lastUnsupportedAt < UNSUPPORTED_BACKOFF_MS) {
            return;
        }
        try {
            Object raw = getDayNightMethod.invoke(dayNightMode);
            Boolean parsed = raw instanceof Number
                    ? DayNightPolicy.nightFromDisplay(((Number) raw).intValue())
                    : null;
            if (parsed != null) {
                sensorNight = parsed;
                lastUnsupportedAt = 0;
            } else {
                sensorNight = null;
                lastUnsupportedAt = now;
            }
        } catch (Throwable ignored) {
            lastUnsupportedAt = now;
        }
    }

    private void attachAdaptapi() {
        long now = SystemClock.elapsedRealtime();
        if (lastAttemptAt > 0 && now - lastAttemptAt < retryIntervalMs) return;
        lastAttemptAt = now;
        try {
            if (device == null) {
                Class<?> deviceCls = Class.forName(CLS_DEVICE);
                device = deviceCls.getMethod("create", Context.class).invoke(null, context);
                if (device == null) {
                    onAttachFailure("Device.create returned null");
                    return;
                }
            }
            if (dayNightMode == null) {
                Object dn = device.getClass().getMethod("getDayNightMode").invoke(device);
                if (dn == null) {
                    onAttachFailure("getDayNightMode returned null");
                    return;
                }
                dayNightMode = dn;
                try {
                    getDayNightMethod = dn.getClass().getMethod("getDayNight");
                } catch (Throwable ignored) {
                    getDayNightMethod = null;
                }
            }
            Class<?> cbCls = Class.forName(CLS_CALLBACK);
            Object proxy = Proxy.newProxyInstance(
                    cbCls.getClassLoader(),
                    new Class<?>[] { cbCls },
                    new InvocationHandler() {
                        @Override
                        public Object invoke(Object p, Method method, Object[] args) {
                            String name = method.getName();
                            if (("onDayNightChanged".equals(name) || "onDayNightModeChange".equals(name))
                                    && args != null && args.length > 0 && args[0] instanceof Number) {
                                Boolean parsed = DayNightPolicy.nightFromDisplay(((Number) args[0]).intValue());
                                if (parsed != null) {
                                    main.post(() -> {
                                        pendingSensorNight = parsed;
                                        main.removeCallbacks(applySensorDebounce);
                                        main.postDelayed(applySensorDebounce, DEBOUNCE_MS);
                                    });
                                }
                            }
                            Class<?> ret = method.getReturnType();
                            if (ret == boolean.class) return Boolean.FALSE;
                            if (ret == int.class) return 0;
                            if (ret == long.class) return 0L;
                            return null;
                        }
                    });
            dayNightMode.getClass().getMethod("registerDayNightModeCallBack", cbCls).invoke(dayNightMode, proxy);
            callbackRegistered = true;
            attachFailCount = 0;
            retryIntervalMs = INITIAL_RETRY_MS;
            UniLog.i(LogTags.APP, "已接上车机 AdaptAPI 昼夜通道");
        } catch (Throwable e) {
            onAttachFailure(e.getClass().getSimpleName());
        }
    }

    private void onAttachFailure(String reason) {
        attachFailCount++;
        retryIntervalMs = Math.min(MAX_RETRY_MS, retryIntervalMs * 2);
        if (attachFailCount % 10 == 1) {
            UniLog.d(LogTags.APP, "车机昼夜通道暂不可用（退避重试）",
                    "reason", reason, "fails", attachFailCount, "nextMs", retryIntervalMs);
        }
    }

    private void evaluateAndNotify(String trigger) {
        DayNightPolicy.Decision decision = resolveCurrent();
        boolean changed = (decision.night != lastResolvedNight)
                || !decision.activeSource.equals(lastActiveSource)
                || "strategy-change".equals(trigger)
                || "schedule-change".equals(trigger);
        lastResolvedNight = decision.night;
        lastActiveSource = decision.activeSource;
        if (changed) {
            if (syncAmap() && !"amap-broadcast".equals(trigger)) {
                pushNightToAmap(decision.night);
            }
            if (onChanged != null) main.post(onChanged);
        }
    }

    private void queryAmapDayNight() {
        try {
            Intent query = new Intent(DayNightPolicy.AMAP_ACTION_RECV)
                    .putExtra(DayNightPolicy.AMAP_KEY_TYPE, DayNightPolicy.AMAP_KEY_QUERY_DAY_NIGHT);
            context.sendBroadcast(query);
        } catch (Throwable ignored) {}
    }

    private void pushNightToAmap(boolean night) {
        try {
            Intent intent = new Intent(DayNightPolicy.AMAP_ACTION_RECV)
                    .setComponent(new ComponentName("com.autonavi.amapauto", DayNightPolicy.AMAP_RECEIVER))
                    .putExtra(DayNightPolicy.AMAP_KEY_TYPE, DayNightPolicy.AMAP_KEY_SET_DAY_NIGHT)
                    .putExtra(DayNightPolicy.AMAP_EXTRA_DAY_NIGHT_MODE, DayNightPolicy.amapModeForNight(night));
            context.sendBroadcast(intent);
        } catch (Throwable ignored) {}
    }
}
