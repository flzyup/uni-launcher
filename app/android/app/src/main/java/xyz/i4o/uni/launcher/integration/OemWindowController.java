package xyz.i4o.uni.launcher.integration;

import android.content.Context;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import java.lang.reflect.Method;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import org.json.JSONObject;
import xyz.i4o.uni.launcher.log.LogTags;
import xyz.i4o.uni.launcher.log.UniLog;

/**
 * 原车车窗读取与一键控制（对齐领克 820A AdaptAPI 与 E03 VfmiscManager 兜底）。
 *
 * <ul>
 *   <li>读取：{@code ICarFunction.getCustomizeFunctionValue(BCM_FUNC_WINDOW_POS, zone)}，
 *       四扇区域位 FL=16 / FR=32 / RL=256 / RR=512，读不到时保留 null（不误判为关闭）；</li>
 *   <li>写入：优先 {@code setCustomizeFunctionValue(BCM_FUNC_WINDOW_POS, ZONE_ALL_WINDOWS=816, percent)}，
 *       失败回退逐扇写入与 {@code VfmiscManager}；全部写操作均在后台线程执行，不阻塞主线程。</li>
 * </ul>
 */
public final class OemWindowController {
    public static final int BCM_FUNC_WINDOW_POS = 553845504;
    public static final int ZONE_FL = 16;
    public static final int ZONE_FR = 32;
    public static final int ZONE_RL = 256;
    public static final int ZONE_RR = 512;
    public static final int ZONE_ALL_WINDOWS = ZONE_FL | ZONE_FR | ZONE_RL | ZONE_RR; // 816
    public static final int[] WINDOW_ZONES = { ZONE_FL, ZONE_FR, ZONE_RL, ZONE_RR };
    public static final String[] WINDOW_KEYS = { "fl", "fr", "rl", "rr" };

    public static final int CLOSE_PERCENT = 0;
    public static final int VENT_PERCENT = 20;
    public static final int OPEN_PERCENT = 50;

    private static final String[] VFMISC_APIS = {
        "CB_Speech_TargetWinCtrlFrntLe",
        "CB_Speech_TargetWinCtrlFrntRi",
        "CB_Speech_TargetWinCtrlReLe",
        "CB_Speech_TargetWinCtrlReRi"
    };

    private static final long UNSUPPORTED_BACKOFF_MS = 30_000L;

    private final Context context;
    private final Runnable onChanged;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService worker = Executors.newSingleThreadExecutor(r -> {
        Thread t = new Thread(r, "uni-windows");
        t.setDaemon(true);
        return t;
    });

    private volatile Object carFunction;
    private volatile Object vfmisc;
    private volatile long lastProbeFailAt;
    private volatile Integer fl, fr, rl, rr;
    private volatile int demoFl = 0, demoFr = 0, demoRl = 0, demoRr = 0;
    private volatile String lastAction = "";
    private volatile String lastResult = "";
    private volatile boolean available;

    public OemWindowController(Context context, Runnable onChanged) {
        this.context = context.getApplicationContext();
        this.onChanged = onChanged;
    }

    /** 后台刷新四扇车窗开度（不支持时 30s 退避，避免刷屏）。 */
    public void refreshAsync() {
        long now = SystemClock.elapsedRealtime();
        if (!available && lastProbeFailAt > 0 && now - lastProbeFailAt < UNSUPPORTED_BACKOFF_MS) {
            return;
        }
        worker.execute(this::refreshOnWorker);
    }

    public void setAllWindows(int percent, boolean demo, String trigger) {
        final int clamped = Math.max(0, Math.min(100, percent));
        if (demo) {
            demoFl = clamped;
            demoFr = clamped;
            demoRl = clamped;
            demoRr = clamped;
            lastAction = clamped == 0 ? "一键关窗（演示）" : "车窗开度 " + clamped + "%（演示）";
            lastResult = "演示模式已更新";
            notifyChanged();
            return;
        }
        worker.execute(() -> {
            boolean ok = writeAllOnWorker(clamped);
            if (!ok) {
                try { Thread.sleep(800); } catch (InterruptedException ignored) {}
                ok = writeAllOnWorker(clamped);
            }
            lastAction = clamped == 0 ? "一键关窗" : "车窗开度 " + clamped + "%";
            lastResult = ok ? "已下发" : "车窗通道不可用";
            UniLog.event(LogTags.VEHICLE, "车窗一键控制",
                    "percent", clamped, "trigger", trigger, "ok", ok);
            if (ok) refreshOnWorker();
            notifyChanged();
        });
    }

    public void setWindow(String which, int percent, boolean demo) {
        final int clamped = Math.max(0, Math.min(100, percent));
        int idx = indexOf(which);
        if (idx < 0) return;
        if (demo) {
            if (idx == 0) demoFl = clamped;
            else if (idx == 1) demoFr = clamped;
            else if (idx == 2) demoRl = clamped;
            else demoRr = clamped;
            lastAction = which + " → " + clamped + "%（演示）";
            lastResult = "演示模式已更新";
            notifyChanged();
            return;
        }
        final int zone = WINDOW_ZONES[idx];
        worker.execute(() -> {
            boolean ok = writeZoneOnWorker(zone, clamped);
            lastAction = which + " → " + clamped + "%";
            lastResult = ok ? "已下发" : "车窗通道不可用";
            if (ok) refreshOnWorker();
            notifyChanged();
        });
    }

    public JSONObject snapshot(boolean demo) {
        JSONObject out = new JSONObject();
        try {
            out.put("available", demo || available)
                .put("demo", demo)
                .put("lastAction", lastAction)
                .put("lastResult", lastResult);
            if (demo) {
                out.put("fl", demoFl).put("fr", demoFr).put("rl", demoRl).put("rr", demoRr);
            } else {
                if (fl != null) out.put("fl", fl.intValue());
                if (fr != null) out.put("fr", fr.intValue());
                if (rl != null) out.put("rl", rl.intValue());
                if (rr != null) out.put("rr", rr.intValue());
            }
        } catch (Exception ignored) {}
        return out;
    }

    private static int indexOf(String key) {
        if (key == null) return -1;
        for (int i = 0; i < WINDOW_KEYS.length; i++) {
            if (WINDOW_KEYS[i].equals(key)) return i;
        }
        return -1;
    }

    private void ensureChannels() {
        if (carFunction == null) {
            try {
                Class<?> carCls = Class.forName("com.ecarx.xui.adaptapi.car.Car");
                Object car = carCls.getMethod("create", Context.class).invoke(null, context);
                if (car != null) {
                    carFunction = car.getClass().getMethod("getICarFunction").invoke(car);
                }
            } catch (Throwable ignored) {}
        }
        if (vfmisc == null) {
            try {
                Class<?> vfCls = Class.forName("com.ecarx.xui.adaptapi.car.vehicle.VfmiscManager");
                vfmisc = vfCls.getMethod("create", Context.class).invoke(null, context);
            } catch (Throwable ignored) {}
        }
        available = carFunction != null || vfmisc != null;
        if (!available) {
            lastProbeFailAt = SystemClock.elapsedRealtime();
        }
    }

    private void refreshOnWorker() {
        ensureChannels();
        Object fn = carFunction;
        if (fn == null) return;
        try {
            Method getter = fn.getClass().getMethod("getCustomizeFunctionValue", int.class, int.class);
            Integer nFl = parseWindowPct(getter.invoke(fn, BCM_FUNC_WINDOW_POS, ZONE_FL));
            Integer nFr = parseWindowPct(getter.invoke(fn, BCM_FUNC_WINDOW_POS, ZONE_FR));
            Integer nRl = parseWindowPct(getter.invoke(fn, BCM_FUNC_WINDOW_POS, ZONE_RL));
            Integer nRr = parseWindowPct(getter.invoke(fn, BCM_FUNC_WINDOW_POS, ZONE_RR));
            boolean changed = !eq(fl, nFl) || !eq(fr, nFr) || !eq(rl, nRl) || !eq(rr, nRr);
            fl = nFl; fr = nFr; rl = nRl; rr = nRr;
            if (changed) notifyChanged();
        } catch (Throwable ignored) {
            lastProbeFailAt = SystemClock.elapsedRealtime();
        }
    }

    private boolean writeAllOnWorker(int percent) {
        ensureChannels();
        Object fn = carFunction;
        if (fn != null) {
            if (invokeSetCustomize(fn, ZONE_ALL_WINDOWS, percent)) return true;
            boolean any = false;
            for (int zone : WINDOW_ZONES) {
                if (invokeSetCustomize(fn, zone, percent)) any = true;
            }
            if (any) return true;
        }
        Object vf = vfmisc;
        if (vf != null) {
            boolean any = false;
            for (String api : VFMISC_APIS) {
                try {
                    vf.getClass().getMethod("set" + api, int.class).invoke(vf, percent);
                    any = true;
                } catch (Throwable ignored) {}
            }
            return any;
        }
        return false;
    }

    private boolean writeZoneOnWorker(int zone, int percent) {
        ensureChannels();
        Object fn = carFunction;
        return fn != null && invokeSetCustomize(fn, zone, percent);
    }

    private static boolean invokeSetCustomize(Object fn, int zone, int percent) {
        try {
            Method m = fn.getClass().getMethod("setCustomizeFunctionValue", int.class, int.class, float.class);
            Object res = m.invoke(fn, BCM_FUNC_WINDOW_POS, zone, (float) percent);
            return !(res instanceof Boolean) || (Boolean) res;
        } catch (Throwable ignored) {
            try {
                Method m = fn.getClass().getMethod("setCustomizeFunctionValue", int.class, int.class, int.class);
                Object res = m.invoke(fn, BCM_FUNC_WINDOW_POS, zone, percent);
                return !(res instanceof Boolean) || (Boolean) res;
            } catch (Throwable ignored2) {
                return false;
            }
        }
    }

    static Integer parseWindowPct(Object raw) {
        if (!(raw instanceof Number)) return null;
        float v = ((Number) raw).floatValue();
        if (Float.isNaN(v) || Float.isInfinite(v) || v < 0f || v > 100f) return null;
        return Math.round(v);
    }

    private static boolean eq(Integer a, Integer b) {
        return a == null ? b == null : a.equals(b);
    }

    private void notifyChanged() {
        if (onChanged != null) main.post(onChanged);
    }
}
