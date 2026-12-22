package xyz.i4o.uni.launcher.integration;

import android.content.ComponentName;
import android.content.Context;
import android.content.ServiceConnection;
import android.content.pm.PackageManager;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.SystemClock;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.InvocationHandler;
import java.lang.reflect.Method;
import java.lang.reflect.Proxy;
import java.lang.ref.WeakReference;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Deque;
import java.util.List;
import java.util.concurrent.Executors;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;
import org.json.JSONArray;
import org.json.JSONObject;
import xyz.i4o.uni.launcher.core.VehicleIdentity;
import xyz.i4o.uni.launcher.log.LogTags;
import xyz.i4o.uni.launcher.log.UniLog;

/**
 * DCY11 reader/controller with no OEM binary dependency. Only an explicit UI
 * command() call can enqueue a write. Polling, SDK callbacks and startup are read-only.
 * Usage: construct once, start(), snapshot()/read(), close(). read() starts lazily
 * and returns the latest cached snapshot, without blocking the caller on Binder.
 * An optional changed callback runs on MAIN. All getters and subscriptions run
 * on one worker. This helper does not modify or attach to VehicleTelemetry.
 *
 * Official Car.create/IConnectable controls SDK readiness, support and callbacks.
 * A second, standard android.car.Car property connection preserves the PA bytes,
 * HAL status and timestamp which the SDK getters discard. This is the identical
 * CarPropertyManager transport used by VehicleSignalManager, not the obsolete
 * ecarxcar_service. Unknown raw enums never become a synthetic OFF reading.
 *
 * Field valid means an active, typed, bounded reading. verified remains false
 * until compared with the car UI. Pressure values retain unit=raw: the available
 * unit setting proves a display preference, not the physical PA data unit.
 */
public final class OfficialCarReader implements VehicleAdapter {
    private static final Class<?>[] NONE = new Class<?>[0];
    // This SDK has no unregisterReadyChangedCallback. Register exactly one SDK
    // watcher per process; activity-scoped readers are held only weakly.
    private static volatile Object sharedSdkCar, sharedFunctions, sharedSignals, sharedWatcher, sharedTpms;
    private static volatile boolean sharedReady;
    private static final List<WeakReference<OfficialCarReader>> readers = new ArrayList<>();
    private final Context context;
    private final Runnable changed;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ScheduledExecutorService worker = Executors.newSingleThreadScheduledExecutor();
    private final AtomicBoolean queued = new AtomicBoolean();
    private final AtomicBoolean climateQueued = new AtomicBoolean();
    private final AtomicBoolean climateDirty = new AtomicBoolean();
    private final AtomicBoolean commandBusy = new AtomicBoolean();
    private final AtomicInteger connectionEpoch = new AtomicInteger();
    private JSONObject lastFullState; // worker only
    private double cachedTempMin = Double.NaN, cachedTempMax = Double.NaN, cachedTempStep = Double.NaN;
    private int cachedTempEpoch = -1;
    /**
     * 驱动模式支持表。厂商 SDK 的 getSupportedFunctionValue 每查一次都会往
     * System.err 打十几份空指针堆栈再返回 notavailable，而轮询一秒一轮，
     * 这张表在一次连接里又不会变。按连接代次缓存并隔一段时间重探。
     */
    private int cachedDriveModeEpoch = -1;
    private long cachedDriveModeAtMs;
    private JSONArray cachedDriveModes = new JSONArray();
    private static final long DRIVE_MODE_REFRESH_MS = 60000L;
    /** 传感器探测缓存：读不到的 SDK 能力、油箱和车型在一个连接内不重探。 */
    private OfficialVehicleSensors.Cache sensorCache;
    private int sensorCacheEpoch = -1;
    /** 摄像头能力与启停支持表同一套路：每秒重查只会刷屏。 */
    private int cachedSupportEpoch = -1;
    private long cachedSupportAtMs;
    private int cachedCameraCapability = -1;
    private boolean cachedStartStopTable;
    /** 车身门控 zone 支持表；600ms 的探针不必每次都问厂商。 */
    private int cachedBodyZoneEpoch = -1;
    private long cachedBodyZoneAtMs;
    private JSONObject cachedBodyZones = new JSONObject();
    private static final long SUPPORT_REFRESH_MS = 60000L;
    private final List<Registration> registrations = new ArrayList<>(); // worker only
    private volatile boolean started, closed, sdkReady;
    private volatile Object sdkCar, functions, signals, androidCar, propertyManager;
    /** ICar opened by {@link CarOSRouter} before this reader started. Not a second create. */
    private volatile Object adoptedSdkCar;
    private volatile String setupError = "";
    /** Class.forName missed VehicleSignalManager; do not probe it again. */
    private static volatile boolean signalsUnavailable;
    private static volatile boolean tpmsUnavailable;
    private AdaptApiTelemetry.SupportCache adaptCache;
    private int adaptCacheEpoch = -1;
    private boolean adaptSubscribed;
    private volatile String stateJson = "{}";
    private volatile String lastNotifiedSignature = "";
    private static final java.util.regex.Pattern TIMESTAMP_PATTERN =
            java.util.regex.Pattern.compile("\"([A-Za-z]*AtMs|[A-Za-z]*AtElapsedMs|sourceTimestampNanos)\":-?\\d+");
    private volatile long publishedAtElapsed;
    private boolean subscribed; // worker only
    private volatile boolean writeSignaturesAvailable;
    private volatile String lastCommandJson = "{}";
    private volatile int cameraCapability = -1;
    private volatile VehicleIdentity.Info cachedIdentity;
    /** 上一次落盘的「读不到」原因；用来避免每秒重复写同一句话。 */
    private volatile String lastUnavailableReason = "";
    private String lastInvalidDetail = "";
    // Diagnostic only: IP753 door zone/value semantics require an open/close
    // comparison before any readings may be published as vehicle state.
    private long bodyProbeAt;
    private String bodyProbeJson = "{}";
    /** 上一轮读数的摘要；只在摘要变化时落盘，其余心跳只进 Logcat。 */
    private String lastReadSummary = "";
    /** 上一轮车身探针的摘要；同上。 */
    private String lastBodyProbeSummary = "";
    private String lastGearDiagnostic = "";
    private volatile long lastCommandSettledAtElapsedMs;
    private long commandSequence;
    private PendingCommand pending; // worker only; never replayed/retried
    private final JSONObject retainedClimate=new JSONObject();
    private final Deque<RestoreStep> restoreQueue=new ArrayDeque<>();
    private JSONObject lastPowerField, nextRestoreProfile, restoreProfile;
    private boolean restoringClimate;
    // 记忆配置: drive mode and engine start-stop, retried with a cooldown until the
    // car answers. The queue is worker-only; the published object only carries outcomes.
    private final Deque<MemoryWrite> memoryQueue = new ArrayDeque<>();
    private final JSONObject memoryState = new JSONObject();
    /** 两次尝试之间的最小间隔；开机早期原车常还没上报 PA 值。 */
    private static final long MEMORY_RETRY_MS = 20000;
    /** 每项最多尝试次数，以及整段重试窗口。 */
    private static final int MEMORY_MAX_ATTEMPTS = 6;
    private static final long MEMORY_WINDOW_MS = 5 * 60 * 1000L;
    /** 两次读数之间「车机睡过多久」才算一次新的点火循环。 */
    private static final long MEMORY_SLEEP_GAP_MS = 5 * 60 * 1000L;
    /** 原车一项都读不到多久之后恢复，才算一次新的点火循环。 */
    private static final long MEMORY_SILENT_GAP_MS = 2 * 60 * 1000L;
    private long lastMemoryAtMs; // worker only
    /** 本轮记忆窗口的起点（每次新点火循环重算，不再是进程启动时刻）。 */
    private long memoryArmedAtMs; // worker only
    /** 上一轮所属的车辆连接代次；变了就说明原车服务断开重连过。 */
    private int memoryEpoch = -1; // worker only
    /** 原车从什么时候开始一项都读不到（0 表示正在正常读数）。 */
    private long memorySilentSinceMs; // worker only
    /** 上一次成功读数的时间戳，用「elapsed 与 uptime 的差值」判休眠。 */
    private long lastReadElapsedMs, lastReadUptimeMs; // worker only

    public OfficialCarReader(Context context) { this(context, null); }

    public OfficialCarReader(Context context, Runnable changed) {
        this.context = context.getApplicationContext();
        this.changed = changed;
        publishUnavailable("等待官方车辆读取器启动");
    }

    public synchronized void start() {
        if (started || closed) return;
        started = true;
        UniLog.i(LogTags.VEHICLE, "车辆读取器启动", "source", "official");
        main.post(new Runnable() { public void run() { initializeOnMain(); } });
        // A fixed 1s period walks the OEM bus even while another app is on screen.
        // Reschedule instead so the cadence can follow our visibility.
        worker.schedule(poll, 0, TimeUnit.MILLISECONDS);
    }

    private final Runnable poll = new Runnable() { public void run() {
        if (closed) return;
        // Sampled for the log line only; the schedule below keeps its own read.
        boolean visible = xyz.i4o.uni.launcher.LauncherVisibility.visible();
        // The poll runs every second. Its anchor is a heartbeat: Logcat and the
        // anchor ledger see every tick, the 4 MB rolling file does not — at one
        // line per second this alone would evict the real events within an hour.
        long began = SystemClock.elapsedRealtime();
        try { collectSafely(); } catch (RuntimeException e) { UniLog.w(LogTags.VEHICLE, "轮询异常", e); }
        UniLog.heartbeat(LogTags.VEHICLE, "vehicle/poll", "visible", visible,
                "durationMs", SystemClock.elapsedRealtime() - began);
        if (closed) return;
        try {
            // 没有车厂读取权限时（模拟器、非 IP753 车机）每秒走一次官方通道
            // 什么也读不到，只换来一次 binder 往返加四条 logcat：退到 15s，
            // 权限授予后最迟 15 秒自动回到 1s。
            boolean fast = permitted() || sdkCar != null;
            worker.schedule(this, pollSeconds(visible, fast), TimeUnit.SECONDS);
        } catch (java.util.concurrent.RejectedExecutionException ignored) {}
    }};

    public JSONObject read() { start(); return snapshot(); }

    @Override public JSONObject snapshot() {
        try {
            if (publishedAtElapsed > 0 && SystemClock.elapsedRealtime() - publishedAtElapsed > 5000)
                return unavailable("车辆读取已超时，等待服务恢复");
            return new JSONObject(stateJson).put("lastCommand", new JSONObject(lastCommandJson));
        } catch (Exception e) { return new JSONObject(); }
    }

    /** UI entry only. true means queued, not executed/confirmed. Observe lastCommand.
     * No intent/receiver/background task calls this method. One command at a time.
     */
    @Override public synchronized boolean command(final String action, final String zone, final String mode) {
        if (adaptApiEligible()) return commandAdapt(action, zone, mode);
        if (OfficialCarCommand.isSetting(action)) return settingCommand(action, mode);
        boolean acquired = false;
        final String key = OfficialCarCommand.key(action, zone, mode);
        if (key == null || closed || !started || !sdkReady || propertyManager == null || !permitted()) {
            UniLog.w(LogTags.VEHICLE, "命令被拒绝：车辆通道未就绪", "action", action, "zone", zone,
                    "mode", mode, "key", key, "sdkReady", sdkReady, "manager", propertyManager != null,
                    "permitted", permitted());
            return false;
        }
        try {
            JSONObject state = snapshot();
            JSONObject field = state.getJSONObject("fields").optJSONObject(key);
            if ("power".equals(key) && retainedClimate.optBoolean("power", true) == false)
                field = powerFallback(field);
            if (!writeSignaturesAvailable || !freshWritable(field)) {
                // A stale or unsupported field is the usual reason: keep the raw
                // reason so a diagnostic package can tell "no write contract"
                // from "read too old".
                UniLog.w(LogTags.VEHICLE, "命令被拒绝：目标字段不可写或读数已过期", "key", key, "action", action,
                        "writeSignatures", writeSignaturesAvailable,
                        "reason", field == null ? "FIELD_ABSENT" : field.optString("reason"),
                        "support", field == null ? null : field.optString("supportStatus"));
                return false;
            }
            if ("climate-power".equals(action) && Boolean.TRUE.equals(field.opt("value")))
                nextRestoreProfile = captureClimateProfile(state);
            if (OfficialCarCommand.plan(action, zone, mode, field.opt("value"), state.optInt("driverZone"), 16, 31, 0.5) == null) {
                UniLog.w(LogTags.VEHICLE, "命令被拒绝：参数超出允许范围", "key", key, "action", action,
                        "zone", zone, "mode", mode, "value", field.opt("value"));
                return false;
            }
            if (!commandBusy.compareAndSet(false, true)) {
                UniLog.w(LogTags.VEHICLE, "命令被拒绝：上一条命令仍在执行", "key", key, "action", action);
                return false;
            }
            acquired = true;
            final long id = ++commandSequence, requestedAt = SystemClock.elapsedRealtime();
            final int epoch = connectionEpoch.get();
            UniLog.enter(LogTags.VEHICLE, "vehicle/command", "id", id, "key", key, "action", action,
                    "zone", zone, "mode", mode);
            commandStatus(id, key, "queued", "等待发送");
            worker.execute(new Runnable() { public void run() { executeUiCommand(id, key, action, zone, mode, requestedAt, epoch); } });
            return true;
        } catch (Exception e) {
            if (acquired) commandBusy.set(false);
            UniLog.w(LogTags.VEHICLE, "命令入队失败", e, "key", key, "action", action);
            return false;
        }
    }

    /** AdaptAPI HVAC / drive-mode write used when the PA channel is absent. */
    private boolean commandAdapt(final String action, final String zone, final String mode) {
        if (closed || !started || !sdkReady) return false;
        if (functions == null && sdkCar != null) {
            try {
                Object resolved = call(sdkCar, "getICarFunction", NONE);
                if (resolved != null) functions = resolved;
            } catch (Exception | LinkageError ignored) {}
        }
        if (functions == null) return false;
        boolean known = OfficialCarCommand.isSetting(action) || "steering-heat".equals(action)
                || OfficialCarCommand.key(action, zone, mode) != null;
        if (!known) {
            UniLog.w(LogTags.VEHICLE, "AdaptAPI 命令被拒绝", "action", action, "zone", zone, "mode", mode);
            return false;
        }
        if (!commandBusy.compareAndSet(false, true)) return false;
        final long id = ++commandSequence;
        final String key = "drive-mode".equals(action) ? OfficialCarCommand.DRIVE_MODE
                : "start-stop".equals(action) ? OfficialCarCommand.START_STOP
                : "steering-heat".equals(action) ? "steeringWheelHeat"
                : OfficialCarCommand.key(action, zone, mode);
        commandStatus(id, key, "queued", "等待 AdaptAPI 发送");
        final Object target = functions;
        try {
            worker.execute(new Runnable() { public void run() {
                try {
                    AdaptApiTelemetry.SupportCache cache = adaptCache == null ? new AdaptApiTelemetry.SupportCache() : adaptCache;
                    AdaptApiTelemetry.WriteOutcome outcome = AdaptApiTelemetry.perform(target, action, zone, mode, cache);
                    commandStatus(id, outcome.key, outcome.accepted ? "sent" : "failed", outcome.reason);
                    UniLog.i(LogTags.VEHICLE, "AdaptAPI 写入结束", "key", outcome.key, "accepted", outcome.accepted,
                            "rolledBack", outcome.rolledBack, "reason", outcome.reason);
                } catch (Exception | LinkageError e) {
                    commandStatus(id, key, "failed", failure(e));
                } finally {
                    commandBusy.set(false);
                    refreshSoon();
                }
            } });
            return true;
        } catch (RejectedExecutionException e) {
            commandBusy.set(false);
            return false;
        }
    }

    /** User-initiated drive-mode / start-stop write. Same single-slot pipeline as
     * the climate commands: one write at a time, 5s readback, never replayed. */
    private synchronized boolean settingCommand(String action, String value) {
        if (closed || !started || !sdkReady || propertyManager == null || !permitted()
                || !writeSignaturesAvailable) return false;
        OfficialCarCommand plan = plan(action, value);
        if (plan == null || !settingSupported(plan)) {
            if (plan != null) {
                int[] values = supportedValues(plan);
                commandStatus(++commandSequence, plan.key, "rejected",
                        values == null || values.length == 0
                                ? "原车尚未报告支持列表，稍后再试" : "车辆不支持该设置值");
            }
            return false;
        }
        if (!commandBusy.compareAndSet(false, true)) return false;
        final long id = ++commandSequence, requestedAt = SystemClock.elapsedRealtime();
        final int epoch = connectionEpoch.get();
        commandStatus(id, plan.key, "queued", "等待发送");
        try {
            worker.execute(new Runnable() { public void run() { executeSetting(id, plan, requestedAt, epoch, false); } });
            return true;
        } catch (RejectedExecutionException e) { commandBusy.set(false); return false; }
    }

    private static OfficialCarCommand plan(String action, String value) {
        return "drive-mode".equals(action) ? OfficialCarCommand.driveMode(value)
                : "start-stop".equals(action) ? OfficialCarCommand.startStop(value) : null;
    }

    /** The support table is the only gate for these two functions: a failed query
     * must never turn into a blind write. An empty table means "not answered yet",
     * not "unsupported" — the two are told apart by the caller. */
    private int[] supportedValues(OfficialCarCommand command) {
        try {
            return (int[]) call(functions, "getSupportedFunctionValue", new Class<?>[]{int.class}, command.function);
        } catch (Exception | LinkageError e) { return null; }
    }

    private boolean settingSupported(OfficialCarCommand command) {
        int[] values = supportedValues(command);
        return values != null && values.length > 0
                && OfficialCarContract.containsValue(values, command.intValue);
    }

    /** The second SDK setter call site, for the two settings outside the climate
     * profile. Only command() or the startup queue can schedule this method. */
    private void executeSetting(long id, OfficialCarCommand plan, long requestedAt, int epoch, boolean startup) {
        try {
            requireCommandConnection(requestedAt, epoch);
            if (!settingSupported(plan)) throw new IllegalStateException("UNSUPPORTED_VALUE");
            JSONObject field = freshSettingField(plan.key);
            if (field == null || !field.optBoolean("valid")) throw new IllegalStateException("TARGET_READ_INVALID");
            if (OfficialCarCommand.matches(field.opt("value"), plan.expected)) {
                commandStatus(id, plan.key, "unchanged", "目标已达到，无需发送");
                if (startup) memoryResult(plan.key, "unchanged", "当前已是记忆值");
                commandBusy.set(false); pumpMemory(); return;
            }
            requireCommandConnection(requestedAt, epoch);
            Object accepted = call(functions, "setFunctionValue", new Class<?>[]{int.class, int.class},
                    plan.function, plan.intValue);
            if (!Boolean.TRUE.equals(accepted)) throw new IllegalStateException("SDK_REJECTED");
            pending = new PendingCommand(id, plan.key, plan.expected,
                    field.optLong("sourceTimestampNanos", 0), epoch, startup);
            commandStatus(id, plan.key, "sent", startup ? "启动记忆配置：已发送，等待状态读回" : "已发送，等待状态读回");
            refreshSoon();
        } catch (Exception | LinkageError e) {
            lastCommandSettledAtElapsedMs = SystemClock.elapsedRealtime();
            pending = null;
            String reason = failure(e);
            commandStatus(id, plan.key, "failed", reason);
            if (startup) {
                // 开机早期原车还没答复支持表/PA 值属于「稍后再试」，不是失败结论。
                if (reason.contains("UNSUPPORTED_VALUE")) {
                    memoryResult(plan.key, "skipped", "车辆不支持该设置值", MEMORY_MAX_ATTEMPTS);
                } else if (reason.contains("TARGET_READ_INVALID")) {
                    memoryResult(plan.key, "skipped", "未读到当前值，等待原车上报");
                } else if (reason.contains("CONNECTION_CHANGED")) {
                    memoryResult(plan.key, "skipped", "车辆连接已变化，稍后重试");
                } else {
                    memoryResult(plan.key, "failed", reason);
                }
            }
            commandBusy.set(false); pumpMemory();
        }
    }

    /** A fresh HAL read of exactly one setting, used before a write and as the
     * confirmation baseline. Never trusts the SDK getter (see OfficialCarContract). */
    private JSONObject freshSettingField(String key) {
        try {
            int property = OfficialCarCommand.DRIVE_MODE.equals(key)
                    ? OfficialHybridReader.DRIVE_MODE : OfficialHybridReader.START_STOP;
            return new OfficialHybridReader(propertyManager).read(property).json();
        } catch (Exception | LinkageError e) { return null; }
    }

    /**
     * 决定「记忆配置」这一轮要不要落到车上：按节流多次尝试，直到两项都有结论。
     * 开机前几十秒原车往往还没上报 PA 值、SDK 支持表也是空的，所以第一次失败
     * 不等于不支持；只要原因还是「没读到 / 还没上报」就隔 20 秒再试，最多 6 次。
     * 真正不支持、已确认、已是记忆值这三种情况立刻收手。
     *
     * <p>「一轮」原来锚在读取器启动时刻（等于进程启动），窗口只有 5 分钟，而且
     * 每项一旦有了 confirmed/unchanged 就永不再试 —— 桌面是常驻进程，熄火再启动
     * 只要没真的重启进程，记忆就再也不会应用（2026-11-29 实车反馈）。现在改按
     * 点火循环起窗：车辆服务断开重连（连接代次变了）、车机真睡过一觉
     * （elapsedRealtime 走了、uptimeMillis 没走）、或者原车整段读数失效又恢复
     * （熄火后主机还醒着、总线先断），任一成立都算新的一轮，把上一轮的终态清掉
     * 重来一次。当前值本来就等于记忆值时只会读一次、不写，误判也不会有副作用。
     */
    private void queueMemory(int validCount) {
        if (closed) return;
        if (!writeSignaturesAvailable || !permitted()) return;
        long now = SystemClock.elapsedRealtime();
        long uptime = SystemClock.uptimeMillis();
        // 深睡时 elapsed 继续走、uptime 停住，两者差值就是「没被调度」的时长。
        boolean slept = lastReadElapsedMs > 0
                && (now - lastReadElapsedMs) - (uptime - lastReadUptimeMs) > MEMORY_SLEEP_GAP_MS;
        // 一项都读不到：先记下从什么时候开始哑的，别拿这段时间当「正常读数」。
        if (validCount <= 0) {
            if (memorySilentSinceMs == 0) memorySilentSinceMs = now;
            lastReadElapsedMs = now;
            lastReadUptimeMs = uptime;
            return;
        }
        boolean resumed = memorySilentSinceMs > 0
                && now - memorySilentSinceMs >= MEMORY_SILENT_GAP_MS;
        memorySilentSinceMs = 0;
        int epoch = connectionEpoch.get();
        lastReadElapsedMs = now;
        lastReadUptimeMs = uptime;
        if (memoryArmedAtMs == 0 || epoch != memoryEpoch || slept || resumed) {
            memoryEpoch = epoch;
            memoryArmedAtMs = now;
            resetMemoryOutcomes();
            UniLog.i(LogTags.VEHICLE, "记忆配置重新起窗", "epoch", epoch,
                    "slept", slept, "resumed", resumed);
        }
        if (now - memoryArmedAtMs < 3000) return;
        if (now - memoryArmedAtMs > MEMORY_WINDOW_MS) return;
        if (now - lastMemoryAtMs < MEMORY_RETRY_MS) return;
        android.content.SharedPreferences preferences =
                context.getSharedPreferences("launcher", Context.MODE_PRIVATE);
        if (preferences.getBoolean("demo", false)) return;
        boolean queued = false;
        if (preferences.getBoolean("memoryDriveModeEnabled", false)) {
            OfficialCarCommand plan = OfficialCarCommand.driveMode(preferences.getString("memoryDriveMode", ""));
            queued |= enqueueMemory(OfficialCarCommand.DRIVE_MODE, plan, "记忆的驾驶模式值无效", now);
        }
        if (preferences.getBoolean("memoryStartStopEnabled", false)) {
            OfficialCarCommand plan = OfficialCarCommand.startStop(
                    preferences.getBoolean("memoryStartStop", true) ? "on" : "off");
            queued |= enqueueMemory(OfficialCarCommand.START_STOP, plan, "记忆的启停值无效", now);
        }
        if (queued) {
            lastMemoryAtMs = now;
            pumpMemory();
        }
    }

    /** true 表示这一轮还要继续（已入队或需要稍后重试）。 */
    private boolean enqueueMemory(String key, OfficialCarCommand plan, String invalidReason, long now) {
        if (plan == null) { memoryResult(key, "skipped", invalidReason); return false; }
        JSONObject item = memoryState.optJSONObject(key);
        String state = item == null ? "" : item.optString("state", "");
        int attempts = item == null ? 0 : item.optInt("attempts", 0);
        // 有结论的状态：确认、已是记忆值、值无效；以及仍在管线里的排队/已发送。
        if ("confirmed".equals(state) || "unchanged".equals(state)) return false;
        if ("queued".equals(state) || "sent".equals(state)) return false;
        if (attempts >= MEMORY_MAX_ATTEMPTS) return false;
        JSONObject field = settingField(key);
        if (field == null || !field.optBoolean("valid")) {
            memoryResult(key, "skipped", "未读到当前值，等待原车上报", attempts + 1);
            return true;
        }
        memoryResult(key, "queued", "等待发送", attempts + 1);
        memoryQueue.add(new MemoryWrite(key, plan));
        return true;
    }

    private void pumpMemory() {
        if (closed || pending != null) return;
        MemoryWrite write = null;
        while (!memoryQueue.isEmpty()) {
            write = memoryQueue.poll();
            int[] values = supportedValues(write.plan);
            if (values == null || values.length == 0) {
                // 支持表还没答复：留到下一轮，别当成「不支持」。
                memoryResult(write.key, "skipped", "原车尚未报告支持列表，稍后重试");
                write = null;
                continue;
            }
            if (OfficialCarContract.containsValue(values, write.plan.intValue)) break;
            memoryResult(write.key, "skipped", "车辆不支持该设置值", MEMORY_MAX_ATTEMPTS);
            write = null;
        }
        if (write == null) return;
        if (!commandBusy.compareAndSet(false, true)) { memoryQueue.addFirst(write); return; }
        final MemoryWrite step = write;
        final long id = ++commandSequence, requestedAt = SystemClock.elapsedRealtime();
        final int epoch = connectionEpoch.get();
        commandStatus(id, step.key, "queued", "启动记忆配置：等待发送");
        try {
            worker.execute(new Runnable() { public void run() { executeSetting(id, step.plan, requestedAt, epoch, true); } });
        } catch (RejectedExecutionException e) {
            commandBusy.set(false); memoryResult(step.key, "failed", "命令线程不可用");
        }
    }

    private void memoryResult(String key, String state, String reason) {
        memoryResult(key, state, reason, -1);
    }

    private void memoryResult(String key, String state, String reason, int attempts) {
        if (key == null) return;
        try {
            JSONObject item = memoryState.optJSONObject(key);
            if (item == null) { item = new JSONObject(); memoryState.put(key, item); }
            item.put("state", state).put("reason", reason).put("updatedAtMs", System.currentTimeMillis());
            if (attempts >= 0) item.put("attempts", attempts);
        } catch (Exception ignored) {}
    }

    /** 新一轮点火循环：清掉上一轮的结论（含尝试次数），让两项重新判一次。
     * 正在管线里的 queued/sent 不动，由命令回调自己收尾。 */
    private void resetMemoryOutcomes() {
        try {
            java.util.ArrayList<String> keys = new java.util.ArrayList<>();
            for (java.util.Iterator<String> it = memoryState.keys(); it.hasNext(); ) keys.add(it.next());
            for (String key : keys) {
                JSONObject item = memoryState.optJSONObject(key);
                if (item == null) continue;
                // 还在管线里的（排队/已发送）留着：命令回调会把结论写回来，
                // 这时清掉 state 只会在同一轮里重复下发一次写命令。
                String state = item.optString("state", "");
                if ("queued".equals(state) || "sent".equals(state)) continue;
                item.remove("state");
                item.remove("reason");
                item.put("attempts", 0);
            }
        } catch (Exception ignored) {}
    }

    private JSONObject settingField(String key) {
        try {
            JSONObject fields = snapshot().optJSONObject("fields");
            return fields == null ? null : fields.optJSONObject(key);
        } catch (Exception e) { return null; }
    }

    /** Latest official PAC camera gate: -1 disconnected/unknown, otherwise
     * PAC_CAMERA_NONE / REARONLY / 360AM. Refreshed with every poll. */
    public int cameraCapability() { return cameraCapability; }

    /**
     * Borrowed SDK handle for other vehicle features that need the same
     * transport, such as the ambient light writer.
     *
     * The handle belongs to this reader: it is created once per process and
     * the SDK has no unregister callback, so a second Car.create would be
     * wrong. The borrower must never create, bind, subscribe, disconnect or
     * cache it, and must only write when the user asked for it.
     *
     * <h3>The handle is resolved lazily, on every use</h3>
     * {@code getICarFunction()} hands out null while the vehicle service is
     * still connecting, which is the normal state at app start. Caching that
     * one early answer would leave the handle null for the whole process
     * lifetime, and every writer would report "no vehicle handle" even
     * though the service connected a second later. So the lookup is retried
     * until it succeeds, and the result is cached from then on.
     *
     * @return the {@code ICarFunction} handle, or null while the vehicle
     *         service has not handed it out yet
     */
    public static Object borrowedFunctions() {
        Object function = sharedFunctions;
        if (function != null) return function;
        synchronized (OfficialCarReader.class) {
            if (sharedFunctions != null) return sharedFunctions;
            if (sharedSdkCar == null) return null;
            try {
                Object resolved = call(sharedSdkCar, "getICarFunction", NONE);
                if (resolved != null) sharedFunctions = resolved;
                return resolved;
            } catch (Exception | LinkageError ignored) {
                // The service is not ready yet. The next caller tries again.
                return null;
            }
        }
    }

    /** The process-wide {@code ICar} when an earlier reader already created one.
     * Routing reuses it so a second channel never opens a parallel transport. */
    public static Object borrowedSdkCar() { return sharedSdkCar; }

    /**
     * Adopts the {@code ICar} {@link CarOSRouter} already created. {@code start}
     * must run after this. A later {@code Car.create} is skipped while this
     * handle, or {@link #borrowedSdkCar()}, is live.
     */
    public void adoptSdkCar(Object car) { if (car != null) adoptedSdkCar = car; }

    /**
     * Full PA + VehicleSignalManager is used only when the vendor permission,
     * the property manager and the signal manager are all present. Any gap
     * with a live SDK car is the AdaptAPI-only channel (09 and 01 OSN 1.5).
     */
    static boolean adaptApiEligible(boolean permitted, boolean sdkReady, boolean hasCar,
                                    boolean hasSignals, boolean hasManager) {
        if (!sdkReady || !hasCar) return false;
        return !permitted || !hasSignals || !hasManager;
    }

    /** Poll period. A live SDK handle keeps the 1s cadence even without the vendor permission. */
    static int pollSeconds(boolean visible, boolean fast) {
        if (fast) return visible ? 1 : 3;
        return visible ? 15 : 30;
    }

    /** Shared handle wins, then the router handle, otherwise the caller creates one. */
    static Object resolveSdkHandle(Object shared, Object adopted) {
        if (shared != null) return shared;
        return adopted;
    }

    private boolean adaptApiEligible() {
        return adaptApiEligible(permitted(), sdkReady, sdkCar != null, signals != null, propertyManager != null);
    }

    /** Whether the shared SDK has reported itself connected. */
    public static boolean borrowedSdkReady() { return sharedReady; }

    private boolean permitted() {
        return context.checkSelfPermission(OfficialCarContract.PERMISSION) == PackageManager.PERMISSION_GRANTED;
    }

    private final ServiceConnection propertyConnection = new ServiceConnection() {
        @Override public void onServiceConnected(ComponentName name, IBinder binder) {
            if (closed) return;
            try {
                propertyManager = call(androidCar, "getCarManager", new Class<?>[]{String.class}, "property");
                if (propertyManager == null) setupError = "PROPERTY_MANAGER_ABSENT";
            } catch (Exception | LinkageError e) { setupError = failure(e); }
            UniLog.i(LogTags.VEHICLE, "属性通道已连接", "component", String.valueOf(name),
                    "manager", propertyManager != null, "error", setupError.isEmpty() ? null : setupError);
            refreshSoon();
        }
        @Override public void onServiceDisconnected(ComponentName name) {
            connectionEpoch.incrementAndGet();
            OfficialClusterTelemetry.unregister();
            propertyManager = null;
            UniLog.w(LogTags.VEHICLE, "属性通道已断开", "component", String.valueOf(name));
            refreshSoon();
        }
    };

    private void initializeOnMain() {
        if (closed) return;
        UniLog.enter(LogTags.VEHICLE, "vehicle/connect", "source", "official-reader");
        // 09 and 01 OSN 1.5 are ordinary apps: CAR_VENDOR_EXTENSION is absent and
        // AdaptAPI still connects. Missing permission must not skip Car.create.
        boolean vendor = permitted();
        if (!vendor) {
            UniLog.i(LogTags.VEHICLE, "车辆厂商读取权限未授权", "permission", OfficialCarContract.PERMISSION,
                    "phase", "connect", "adaptApi", "continue");
        }
        try {
            attachSharedSdk();
            if (functions != null) {
                try {
                    functions.getClass().getMethod("setFunctionValue", int.class, int.class);
                    functions.getClass().getMethod("setFunctionValue", int.class, int.class, int.class);
                    functions.getClass().getMethod("setCustomizeFunctionValue", int.class, int.class, float.class);
                    writeSignaturesAvailable = true;
                } catch (NoSuchMethodException missingWriteContract) { writeSignaturesAvailable = false; }
            }
            if (vendor) {
                try {
                    // Public Android 9 signature confirmed in the actual android.car.jar.
                    androidCar = Class.forName("android.car.Car")
                            .getMethod("createCar", Context.class, ServiceConnection.class)
                            .invoke(null, context, propertyConnection);
                    if (androidCar == null) throw new IllegalStateException("ANDROID_CAR_ABSENT");
                    call(androidCar, "connect", NONE);
                } catch (Exception | LinkageError e) {
                    setupError = failure(e);
                    propertyManager = null;
                    UniLog.w(LogTags.VEHICLE, "属性通道不可用，遥测改走 AdaptAPI", "error", setupError);
                }
            }
            UniLog.done(LogTags.VEHICLE, "vehicle/connect", "source", "official-reader",
                    "writeSignatures", writeSignaturesAvailable, "sdkReady", sdkReady,
                    "signals", signals != null, "permitted", vendor);
        } catch (Exception | LinkageError e) {
            setupError = failure(e);
            UniLog.e(LogTags.VEHICLE, "官方车辆接口初始化失败", e, "error", setupError);
            UniLog.fail(LogTags.VEHICLE, "vehicle/connect", "source", "official-reader", "error", setupError);
            if (sdkCar == null) publishUnavailable("官方车辆接口初始化失败：" + setupError);
        }
        refreshSoon();
    }

    private void attachSharedSdk() throws Exception {
        synchronized (OfficialCarReader.class) {
            if (sharedSdkCar == null) {
                Object car = resolveSdkHandle(null, adoptedSdkCar);
                boolean created = car == null;
                if (car == null) {
                    car = Class.forName(OfficialCarContract.SDK_CAR).getMethod("create", Context.class).invoke(null, context);
                }
                if (car == null) throw new IllegalStateException("SDK_CAR_ABSENT");
                Object function = null;
                try { function = call(car, "getICarFunction", NONE); }
                catch (Exception | LinkageError e) {
                    UniLog.w(LogTags.VEHICLE, "ICarFunction 暂不可用", "error", failure(e));
                }
                Object signal = null;
                if (!signalsUnavailable) {
                    try {
                        signal = Class.forName(OfficialCarContract.SIGNALS).getMethod("getInstance", Context.class).invoke(null, context);
                    } catch (ClassNotFoundException | NoClassDefFoundError e) {
                        signalsUnavailable = true;
                        UniLog.i(LogTags.VEHICLE, "VehicleSignalManager 不在本机，遥测改走 AdaptAPI", "error", failure(e));
                    } catch (Exception | LinkageError e) {
                        UniLog.w(LogTags.VEHICLE, "VehicleSignalManager 暂不可用", "error", failure(e));
                    }
                }
                Object watcher = null;
                try {
                    Class<?> type = Class.forName(OfficialCarContract.CONNECT_WATCHER);
                    watcher = proxy(type, new Callback() { public void event(String name, Object[] args) { dispatchSharedConnection(name); } });
                    call(car, "registerConnectWatcher", new Class<?>[]{type}, watcher);
                } catch (Exception | LinkageError e) {
                    watcher = null;
                    sharedReady = true;
                    UniLog.w(LogTags.VEHICLE, "连接监听不可用，按已连接轮询 AdaptAPI", "error", failure(e));
                }
                sharedSdkCar = car; sharedFunctions = function; sharedSignals = signal; sharedWatcher = watcher;
                UniLog.i(LogTags.VEHICLE, created ? "官方 SDK 已创建" : "官方 SDK 复用路由句柄",
                        "sdk", OfficialCarContract.SDK_CAR, "signals", signal != null, "adopted", !created);
            } else if (sharedFunctions == null) {
                try {
                    Object function = call(sharedSdkCar, "getICarFunction", NONE);
                    if (function != null) sharedFunctions = function;
                } catch (Exception | LinkageError ignored) {}
            }
            sdkCar = sharedSdkCar; functions = sharedFunctions; signals = sharedSignals;
            sdkReady = sharedReady;
            readers.add(new WeakReference<>(this));
        }
    }

    private static void dispatchSharedConnection(String name) {
        synchronized (OfficialCarReader.class) {
            if ("onConnected".equals(name)) sharedReady = true;
            else if ("onDisConnected".equals(name)) sharedReady = false;
            else return;
            UniLog.i(LogTags.VEHICLE, "官方 SDK 通道状态变更", "event", name, "ready", sharedReady);
            java.util.Iterator<WeakReference<OfficialCarReader>> iterator = readers.iterator();
            while (iterator.hasNext()) {
                OfficialCarReader reader = iterator.next().get();
                if (reader == null || reader.closed) { iterator.remove(); continue; }
                reader.sdkReady = sharedReady;
                if (!sharedReady) reader.connectionEpoch.incrementAndGet();
                reader.refreshSoon();
            }
        }
    }

    private void refreshSoon() {
        if (!started || closed || !queued.compareAndSet(false, true)) return;
        try {
            worker.execute(new Runnable() { public void run() {
                queued.set(false);
                collectSafely();
            } });
        } catch (RejectedExecutionException e) { queued.set(false); }
    }

    /** 空调极速刷新通道：只重读空调核心字段并用 dirty 标记确保连续调节不丢最后一次变化。 */
    private void refreshClimateSoon() {
        if (!started || closed) return;
        climateDirty.set(true);
        if (!climateQueued.compareAndSet(false, true)) return;
        try {
            worker.execute(new Runnable() { public void run() {
                try {
                    while (!closed && climateDirty.getAndSet(false)) {
                        collectClimateFast();
                    }
                } finally {
                    climateQueued.set(false);
                    if (!closed && climateDirty.get()) refreshClimateSoon();
                }
            } });
        } catch (RejectedExecutionException e) { climateQueued.set(false); }
    }

    private static final String[] CLIMATE_FIELD_KEYS = {
            "left", "right", "fan", "auto", "ac", "power", "sync", "recirc",
            "frontDefrostMax", "rearDefrost", "blowing"
    };
    private static final String[] CLIMATE_CAPABILITY_KEYS = {
            "left", "right", "fan", "power", "auto", "ac", "recirc", "sync", "blowing"
    };
    private static final String[] SEAT_CAPABILITY_KEYS = {
            "driverHeat", "driverVent", "passengerHeat"
    };
    private static final String[] RETAINED_CLIMATE_KEYS = {
            "left", "right", "fan", "auto", "ac", "power", "sync", "recirc",
            "blowing", "driverHeat", "driverVent", "passengerHeat"
    };

    private synchronized void collectClimateFast() {
        if (closed) return;
        if (pending != null && SystemClock.elapsedRealtime() > pending.deadline)
            finishCommand("timeout", "未在5秒内获得目标状态读回");
        if (!permitted() || !sdkReady || propertyManager == null || lastFullState == null) {
            collectSafely();
            return;
        }
        try {
            long elapsedNow = SystemClock.elapsedRealtime();
            JSONObject previousFields = lastFullState.optJSONObject("fields");
            JSONObject state = new JSONObject(lastFullState.toString());
            state.put("updatedAtMs", System.currentTimeMillis());
            JSONObject fields = state.getJSONObject("fields");
            JSONObject climate = state.getJSONObject("climate");
            int driverZone = state.optInt("driverZone", 0);
            if (driverZone == 0) {
                driverZone = driverZone(new JSONArray());
                if (driverZone != 0) state.put("driverZone", driverZone);
            }
            readClimateAndSeatFields(fields, driverZone);
            if (SystemClock.elapsedRealtime() - bodyProbeAt >= 600 || bodyProbeAt == 0) {
                bodyProbeAt = SystemClock.elapsedRealtime();
                bodyProbeJson = readBodyProbe().toString();
            }
            JSONObject fastBodyProbe = new JSONObject(bodyProbeJson);
            state.put("bodyProbe", fastBodyProbe);
            OfficialBodySignals.append(fields, fastBodyProbe, driverZone);
            // Must inspect raw hardware reads before stabilizing UI continuity so confirmation never trusts stale state.
            checkPending(fields);
            boolean hasPending = pending != null;
            boolean inTransition = hasPending || (lastCommandSettledAtElapsedMs > 0 && elapsedNow - lastCommandSettledAtElapsedMs <= 1500);
            stabilizeClimateFields(fields, previousFields, hasPending, inTransition, elapsedNow);
            updateRetainedAndClimate(fields, climate, false);
            boolean anyWritable = applyClimateCapabilities(state, fields, climate);
            state.put("writable", anyWritable);
            lastFullState = state;
            publish(state);
        } catch (Exception | LinkageError e) {
            collectSafely();
        }
    }

    private void readClimateAndSeatFields(JSONObject fields, int driverZone) throws Exception {
        add(fields, readField("left", OfficialCarContract.PA_LEFT_TEMP, OfficialCarContract.TEMP, 1, "temp"), "left");
        add(fields, readField("right", OfficialCarContract.PA_RIGHT_TEMP, OfficialCarContract.TEMP, 4, "temp"), "right");
        add(fields, readField("fan", OfficialCarContract.PA_FAN, OfficialCarContract.FAN, 0, "fan"), "fan");
        add(fields, readField("auto", OfficialCarContract.PA_AUTO, OfficialCarContract.AUTO, 0, "switch"), "auto");
        add(fields, readField("ac", OfficialCarContract.PA_AC, OfficialCarContract.AC, 0, "switch"), "ac");
        add(fields, readField("power", OfficialCarContract.PA_POWER, OfficialCarContract.POWER, 0, "switch"), "power");
        add(fields, readField("sync", OfficialCarContract.PA_SYNC, OfficialCarContract.SYNC, 0, "switch"), "sync");
        add(fields, readField("recirc", OfficialCarContract.PA_RECIRC, OfficialCarContract.CIRCULATION, 0, "switch"), "recirc");
        add(fields, readField("frontDefrostMax", OfficialCarContract.PA_FRONT_MAX, OfficialCarContract.FRONT_MAX, 0, "switch"), "frontDefrostMax");
        add(fields, readField("rearDefrost", OfficialCarContract.PA_REAR_DEFROST, OfficialCarContract.REAR_DEFROST, 0, "switch"), "rearDefrost");
        add(fields, readField("blowing", OfficialCarContract.PA_BLOWING, OfficialCarContract.BLOWING, 0, "blowing"), "blowing");
        JSONObject leftHeat = readField("leftSeatHeat", OfficialCarContract.PA_LEFT_HEAT, OfficialCarContract.HEAT, 1, "seat");
        JSONObject rightHeat = readField("rightSeatHeat", OfficialCarContract.PA_RIGHT_HEAT, OfficialCarContract.HEAT, 4, "seat");
        add(fields, leftHeat, "leftSeatHeat");
        add(fields, rightHeat, "rightSeatHeat");
        if (driverZone != 0) {
            add(fields, copy(driverZone == 1 ? leftHeat : rightHeat), "driverHeat");
            add(fields, copy(driverZone == 1 ? rightHeat : leftHeat), "passengerHeat");
            add(fields, readField("driverVent", OfficialCarContract.PA_VENT, OfficialCarContract.VENT, driverZone, "seat"), "driverVent");
        } else {
            add(fields, invalid("驾驶位配置尚未确认"), "driverHeat");
            add(fields, invalid("驾驶位配置尚未确认"), "passengerHeat");
            add(fields, invalid("驾驶位配置尚未确认"), "driverVent");
            add(fields, readField("seatVentilation", OfficialCarContract.PA_VENT, 0, 0, "seat"), "seatVentilation");
        }
    }

    /**
     * Prevents transient ECU transition glitches (PA/SDK mapper lag or brief inactive
     * callbacks while a write is settling) from flashing UI controls to disabled/unknown.
     * Raw fields are always checked by {@link #checkPending(JSONObject)} first.
     */
    static void stabilizeClimateFields(JSONObject fields, JSONObject previousFields,
            boolean hasPending, boolean inTransition, long elapsedNow) throws Exception {
        if ((!hasPending && !inTransition) || fields == null || previousFields == null) return;
        JSONObject powerField = fields.optJSONObject("power");
        boolean powerConfirmedOff = !hasPending && powerField != null
                && powerField.optBoolean("valid")
                && Boolean.FALSE.equals(powerField.opt("value"));
        for (String key : CLIMATE_FIELD_KEYS) {
            stabilizeOneField(fields, previousFields, key, hasPending && !powerConfirmedOff, inTransition && !powerConfirmedOff, elapsedNow);
        }
        for (String key : SEAT_CAPABILITY_KEYS) {
            stabilizeOneField(fields, previousFields, key, hasPending, inTransition, elapsedNow);
        }
    }

    private static void stabilizeOneField(JSONObject fields, JSONObject previousFields, String key,
            boolean keepInvalidPrevious, boolean keepMappingWritable, long elapsedNow) throws Exception {
        JSONObject raw = fields.optJSONObject(key);
        JSONObject prev = previousFields.optJSONObject(key);
        if (raw == null || prev == null || !prev.optBoolean("valid")) return;
        long prevAge = elapsedNow - prev.optLong("updatedAtElapsedMs", -1);
        if (prevAge < 0 || prevAge > 5000) return;
        if (!raw.optBoolean("valid")) {
            if (keepInvalidPrevious) {
                fields.put(key, new JSONObject(prev.toString()));
            }
            return;
        }
        if (keepMappingWritable && !raw.optBoolean("writable") && prev.optBoolean("writable")
                && raw.optBoolean("supported") && "active".equals(raw.optString("supportStatus"))
                && raw.has("sdkMappingConsistent") && !raw.optBoolean("sdkMappingConsistent")) {
            raw.put("writable", true);
        }
    }

    private void updateRetainedAndClimate(JSONObject fields, JSONObject climate, boolean updateFromInvalid) throws Exception {
        JSONObject power = fields.optJSONObject("power");
        if (power != null && power.optBoolean("valid")) lastPowerField = power;
        for (String key : RETAINED_CLIMATE_KEYS) {
            JSONObject field = fields.optJSONObject(key);
            if (field == null) continue;
            if (field.optBoolean("valid")) {
                climate.put(key, field.get("value"));
                retainedClimate.put(key, field.opt("value"));
            } else if (!updateFromInvalid && retainedClimate.has(key)) {
                climate.put(key, retainedClimate.opt(key));
            }
        }
        JSONObject frontMax = fields.optJSONObject("frontDefrostMax");
        if (frontMax != null && frontMax.optBoolean("valid")) climate.put("frontDefrostMax", frontMax.get("value"));
        JSONObject rearDefrost = fields.optJSONObject("rearDefrost");
        if (rearDefrost != null && rearDefrost.optBoolean("valid")) climate.put("rearDefrost", rearDefrost.get("value"));
    }

    private boolean applyClimateCapabilities(JSONObject state, JSONObject fields, JSONObject climate) throws Exception {
        JSONObject seats = state.optJSONObject("seatCapabilities");
        if (seats == null) {
            seats = new JSONObject();
            state.put("seatCapabilities", seats);
        }
        for (String key : SEAT_CAPABILITY_KEYS) {
            JSONObject field = fields.getJSONObject(key);
            seats.put(key, new JSONObject().put("supported", field.optBoolean("supported"))
                    .put("readable", field.optBoolean("valid")).put("writable", freshWritable(field))
                    .put("reason", field.optBoolean("valid") ? "官方接口已读取" : field.optString("reason")));
        }
        JSONObject capabilities = new JSONObject();
        boolean anyWritable = false;
        for (String key : CLIMATE_CAPABILITY_KEYS) {
            JSONObject field = fields.getJSONObject(key);
            boolean writable = freshWritable(field);
            if ("power".equals(key) && !writable && lastPowerField != null
                    && Boolean.FALSE.equals(retainedClimate.opt("power"))) {
                field = powerFallback(field);
                writable = freshWritable(field);
            }
            anyWritable |= writable;
            capabilities.put(key, new JSONObject().put("supported", field.optBoolean("supported"))
                    .put("readable", field.optBoolean("valid") || writable).put("writable", writable));
        }
        java.util.Iterator<String> retainedKeys = retainedClimate.keys();
        while (retainedKeys.hasNext()) {
            String key = retainedKeys.next();
            if (!climate.has(key)) climate.put(key, retainedClimate.opt(key));
        }
        state.put("writable", anyWritable).put("readOnly", false).put("climateCapabilities", capabilities);
        return anyWritable;
    }

    /**
     * 记录「读不到」的原因，但只在**变化时**落盘。
     *
     * <p>轮询每秒一次；原因不变时重复写同一句话只会把真正的变化冲掉，
     * 而且几小时就能把日志写满。恢复读取后原因会被清空，下次再坏会重新记。
     */
    private boolean noteUnavailable(String reason, Object... fields) {
        if (reason.equals(lastUnavailableReason)) return false;
        lastUnavailableReason = reason;
        lastReadSummary = "";
        UniLog.i(LogTags.VEHICLE, reason, fields);
        return true;
    }

    private Object resolveSharedTpms() {
        if (sharedTpms != null) return sharedTpms;
        if (tpmsUnavailable) return null;
        synchronized (OfficialCarReader.class) {
            if (sharedTpms != null) return sharedTpms;
            if (tpmsUnavailable) return null;
            try {
                sharedTpms = Class.forName(AdaptApiTelemetry.TPMS_CLASS)
                        .getMethod("create", Context.class).invoke(null, context);
            } catch (ClassNotFoundException | NoClassDefFoundError e) {
                tpmsUnavailable = true;
            } catch (Exception | LinkageError ignored) {}
            return sharedTpms;
        }
    }

    /** AdaptAPI snapshot. Listener registration is best-effort and never aborts the read. */
    private void collectAdaptApi() {
        try {
            if (functions == null && sdkCar != null) {
                try {
                    Object resolved = call(sdkCar, "getICarFunction", NONE);
                    if (resolved != null) {
                        functions = resolved;
                        synchronized (OfficialCarReader.class) {
                            if (sharedFunctions == null) sharedFunctions = resolved;
                        }
                    }
                } catch (Exception | LinkageError ignored) {}
            }
            int epoch = connectionEpoch.get();
            if (adaptCache == null || adaptCacheEpoch != epoch) {
                adaptCache = new AdaptApiTelemetry.SupportCache();
                adaptCacheEpoch = epoch;
                adaptSubscribed = false;
            }
            Object sensors = null, info = null;
            try { sensors = call(sdkCar, "getSensorManager", NONE); }
            catch (Exception | LinkageError ignored) {}
            try { info = call(sdkCar, "getCarInfoManager", NONE); }
            catch (Exception | LinkageError ignored) {}
            if (!adaptSubscribed) {
                adaptSubscribed = true;
                int failed = AdaptApiTelemetry.subscribe(sensors, AdaptApiTelemetry.polledSensorIds());
                if (failed > 0) UniLog.i(LogTags.VEHICLE, "部分传感器监听注册失败，继续轮询", "failed", failed);
            }
            Object tpms = resolveSharedTpms();
            JSONObject state = AdaptApiTelemetry.read(sensors, functions, info, tpms, adaptCache);
            VehicleIdentity.Info id = resolveIdentity();
            if (id != null) {
                if (!id.brand.isEmpty()) state.put("brand", id.brand);
                if (!id.model.isEmpty()) state.put("model", id.model);
                if (!id.vehicleType.isEmpty()) state.put("vehicleType", id.vehicleType);
                if (!id.projectCode.isEmpty()) state.put("projectCode", id.projectCode);
                if (!id.displayName.isEmpty()) state.put("displayName", id.displayName);
            }
            state.put("channel", "ECARX");
            int cap = AdaptApiTelemetry.readCameraCapability(functions, adaptCache, System.currentTimeMillis());
            cameraCapability = cap;
            state.put("cameraCapability", cap);
            lastFullState = state;
            publish(state);
            lastUnavailableReason = "";
            int validCount = state.optInt("validFieldCount");
            String readSummary = "adapt/" + validCount;
            if (!readSummary.equals(lastReadSummary)) {
                lastReadSummary = readSummary;
                UniLog.done(LogTags.VEHICLE, "vehicle/read", "transport", "adaptapi", "validFields", validCount);
            } else {
                UniLog.heartbeat(LogTags.VEHICLE, "vehicle/read", "transport", "adaptapi", "validFields", validCount);
            }
        } catch (Exception | LinkageError e) {
            UniLog.fail(LogTags.VEHICLE, "vehicle/read", "transport", "adaptapi", "error", failure(e));
            publishUnavailable("AdaptAPI 读取失败：" + failure(e));
        }
    }

    private synchronized void collectSafely() {
        if (closed) return;
        // One read per poll second: enter stays out of the ledger to keep it
        // readable, and the summary line below only hits the file on change.
        if (pending != null && SystemClock.elapsedRealtime() > pending.deadline) finishCommand("timeout", "未在5秒内获得目标状态读回");
        // PA + signals stay the only path when all three are present. Otherwise a
        // live ICar is read through AdaptAPI instead of publishing a hard failure.
        if (adaptApiEligible()) {
            collectAdaptApi();
            return;
        }
        if (!permitted()) {
            if (sdkCar != null) {
                if (noteUnavailable("等待 AdaptAPI 车辆服务连接", "sdkReady", sdkReady)) {
                    UniLog.skipDebug(LogTags.VEHICLE, "vehicle/read", "reason", "ADAPTAPI_NOT_READY");
                }
                publishUnavailable("等待 AdaptAPI 车辆服务连接");
                return;
            }
            // 原因没变就只留一条：每秒一条 DEBUG 会把 logd 喂到 chatty，
            // 一触发限流写入就阻塞，慢机器上这是实打实的卡顿源。
            if (noteUnavailable("车辆厂商读取权限未授权", "permission", OfficialCarContract.PERMISSION)) {
                UniLog.skipDebug(LogTags.VEHICLE, "vehicle/read", "reason", "PERMISSION_DENIED");
            }
            publishUnavailable("车辆厂商读取权限未授权");
            return;
        }
        if (!sdkReady || propertyManager == null) {
            if (pending != null) finishCommand("failed", "车辆服务已断开；命令不重放");
            String error = setupError;
            String reason = error.isEmpty() ? "等待官方车辆服务连接" : error;
            if (noteUnavailable(reason, "sdkReady", sdkReady, "manager", propertyManager != null,
                    "error", error.isEmpty() ? null : error)) {
                UniLog.skipDebug(LogTags.VEHICLE, "vehicle/read", "reason", "SERVICE_NOT_READY",
                        "sdkReady", sdkReady, "manager", propertyManager != null,
                        "error", error.isEmpty() ? null : error);
            }
            publishUnavailable(reason);
            return;
        }
        try {
            JSONObject state = base();
            JSONObject fields = state.getJSONObject("fields"), climate = state.getJSONObject("climate");
            JSONArray errors = state.getJSONArray("errors");
            subscribe(errors);
            int driverZone = driverZone(errors);
            state.put("driverZone", driverZone);
            readClimateAndSeatFields(fields, driverZone);
            add(fields, readField("pressureFrontLeft", OfficialCarContract.PA_PRESSURE_FL, 0, 0, "pressure"), "pressureFrontLeft");
            add(fields, readField("pressureFrontRight", OfficialCarContract.PA_PRESSURE_FR, 0, 0, "pressure"), "pressureFrontRight");
            add(fields, readField("pressureRearLeft", OfficialCarContract.PA_PRESSURE_RL, 0, 0, "pressure"), "pressureRearLeft");
            add(fields, readField("pressureRearRight", OfficialCarContract.PA_PRESSURE_RR, 0, 0, "pressure"), "pressureRearRight");
            add(fields, readField("pressureUnitPreference", OfficialCarContract.PA_PRESSURE_UNIT, 0, 0, "pressureUnit"), "pressureUnitPreference");
            // Owner-confirmed on 2026-10-25: the original UI shows driving range in km.
            // Confirmed on 2026-11-02: vehicle speed 1048832 / getPaNaviVehSpeed normalized to km/h (m/s * 3.6).
            int sensorEpoch = connectionEpoch.get();
            if (sensorCache == null || sensorCacheEpoch != sensorEpoch) {
                sensorCache = new OfficialVehicleSensors.Cache();
                sensorCacheEpoch = sensorEpoch;
            }
            JSONObject extraSensors=new OfficialVehicleSensors(sdkCar,signals,
                    OfficialVehicleSensors.Units.confirmed("km/h", "km", "owner confirmed range km and speed km/h 2026-11-02"),
                    sensorCache).appendTo(fields);
            if (extraSensors.has("fuelCapacity") && extraSensors.optDouble("fuelCapacity", -1) > 0) {
                state.put("fuelCapacity", extraSensors.getDouble("fuelCapacity"));
            }
            String pt = extraSensors.optString("powertrainType", "");
            if (!pt.isEmpty() && !"UNKNOWN".equals(pt)) state.put("powertrainType", pt);
            new OfficialHybridReader(propertyManager).appendTo(fields);
            try {
                new OfficialClusterTelemetry(propertyManager, sdkCar, androidCar).appendTo(fields);
            } catch (Exception | LinkageError ignored) {
            }
            OfficialGearReader gearReader = new OfficialGearReader(propertyManager);
            JSONObject gear = gearReader.read();
            JSONObject currentGear = gearReader.readCurrent();
            JSONObject sdkGear = OfficialGearReader.readSdkDiagnostic(sdkCar);
            JSONObject parkingBrake = gearReader.readParkingBrake();
            fields.put("gear", gear);
            fields.put("gearCurrentDiagnostic", currentGear);
            state.put("gearSdkDiagnostic", sdkGear);
            fields.put("parkingBrake", parkingBrake);
            String gearDiagnostic = TIMESTAMP_PATTERN.matcher(new JSONObject()
                    .put("selection", gear).put("current", currentGear)
                    .put("sdk", sdkGear).put("parkingBrake", parkingBrake).toString())
                    .replaceAll("\"$1\":0").replaceAll("\"freshnessTick\":-?\\d+", "\"freshnessTick\":0");
            if (!gearDiagnostic.equals(lastGearDiagnostic)) {
                lastGearDiagnostic = gearDiagnostic;
                UniLog.i(LogTags.VEHICLE, "档位和驻车制动只读探针变化", "diagnostic", gearDiagnostic);
            }
            state.put("settings", settingsSnapshot(fields, errors));
            // 车身门/尾门只读探针缩短至 600ms，让主页 3D 车模开合秒级跟手
            if (SystemClock.elapsedRealtime() - bodyProbeAt >= 600 || bodyProbeAt == 0) {
                bodyProbeAt = SystemClock.elapsedRealtime();
                bodyProbeJson = readBodyProbe().toString();
            }
            JSONObject bodyProbeObj = new JSONObject(bodyProbeJson);
            state.put("bodyProbe", bodyProbeObj);
            OfficialBodySignals.append(fields, bodyProbeObj, driverZone);
            long elapsedNow = SystemClock.elapsedRealtime();
            JSONObject previousFields = lastFullState == null ? null : lastFullState.optJSONObject("fields");
            checkPending(fields);
            boolean hasPending = pending != null;
            boolean inTransition = hasPending || (lastCommandSettledAtElapsedMs > 0 && elapsedNow - lastCommandSettledAtElapsedMs <= 1500);
            stabilizeClimateFields(fields, previousFields, hasPending, inTransition, elapsedNow);
            updateRetainedAndClimate(fields, climate, true);
            refreshSupport();
            int capability = cachedCameraCapability;
            cameraCapability = capability;
            state.put("cameraCapability", capability);
            JSONArray sensorErrors=extraSensors.optJSONArray("errors");
            if(sensorErrors!=null)for(int i=0;i<sensorErrors.length();i++)errors.put(sensorErrors.get(i));
            int validCount = 0;
            // One summary per cycle: the getter loop runs on every poll, so a line
            // per field would drown the log file. The raw value stays next to the
            // reason so a diagnostic package can settle the question on the car.
            int invalidCount = 0;
            StringBuilder invalidDetail = new StringBuilder();
            StringBuilder unsupported = new StringBuilder();
            java.util.Iterator<String> keys = fields.keys();
            while (keys.hasNext()) {
                String key = keys.next(); JSONObject field = fields.getJSONObject(key);
                if (field.optBoolean("valid")) {
                    validCount++;
                    if (!key.startsWith("pressure")) climate.put(key, field.get("value"));
                } else {
                    errors.put(key + ":" + field.optString("reason"));
                    invalidCount++;
                    String reason = field.optString("reason");
                    if (invalidDetail.length() > 0) invalidDetail.append(';');
                    invalidDetail.append(key).append('(').append(reason)
                            .append(",raw=").append(field.opt("raw"))
                            .append(",avail=").append(field.opt("availabilityRaw"))
                            .append(",format=").append(field.opt("formatRaw"))
                            .append(",status=").append(field.opt("statusRaw"))
                            .append(",support=").append(field.optString("supportStatus")).append(')');
                    if (reason.startsWith("FUNCTION_")) {
                        if (unsupported.length() > 0) unsupported.append(';');
                        unsupported.append(key).append('(').append(reason)
                                .append(",function=").append(field.opt("functionId")).append(')');
                    }
                }
            }
            if (invalidCount > 0) {
                String detailStr = invalidDetail.toString();
                if (!detailStr.equals(lastInvalidDetail)) {
                    lastInvalidDetail = detailStr;
                    UniLog.w(LogTags.VEHICLE, "部分字段未取得有效读数", "invalidCount", invalidCount,
                            "validCount", validCount, "details", detailStr);
                }
            } else {
                lastInvalidDetail = "";
            }
            if (unsupported.length() > 0)
                UniLog.i(LogTags.VEHICLE, "功能不受支持", "features", unsupported.toString());
            // A Fahrenheit car would silently lose the temperature write contract.
            JSONObject leftTemp = fields.optJSONObject("left");
            if (leftTemp != null && leftTemp.optBoolean("valid")) {
                String sourceUnit = leftTemp.optString("sourceUnit");
                if (!sourceUnit.isEmpty() && !"°C".equals(sourceUnit))
                    UniLog.w(LogTags.VEHICLE, "温度单位与写入契约不一致，温度写入已禁用",
                            "sourceUnit", sourceUnit, "expected", "°C");
            }
            boolean anyWritable = applyClimateCapabilities(state, fields, climate);
            state.put("memory", new JSONObject(memoryState.toString()));
            state.put("connected", true).put("validFieldCount", validCount)
                    .put("reason", validCount > 0 ? "已读取官方车辆状态；按各项能力接受用户操作" : "服务已连接，字段尚无有效读数");
            lastFullState = state;
            publish(state);
            // 读到了就把「读不到」的原因清掉，下次再坏会重新记一条。
            lastUnavailableReason = "";
            queueMemory(validCount);
            pumpMemory();
            String readSummary = validCount + "/" + invalidCount + "/" + anyWritable + "/" + errors.length();
            if (!readSummary.equals(lastReadSummary)) {
                lastReadSummary = readSummary;
                UniLog.done(LogTags.VEHICLE, "vehicle/read", "validFields", validCount,
                        "invalidFields", invalidCount, "writable", anyWritable, "errors", errors.length());
            } else {
                UniLog.heartbeat(LogTags.VEHICLE, "vehicle/read", "validFields", validCount,
                        "invalidFields", invalidCount, "writable", anyWritable, "errors", errors.length());
            }
        } catch (Exception | LinkageError e) {
            UniLog.fail(LogTags.VEHICLE, "vehicle/read", "error", failure(e));
            publishUnavailable("官方车辆读取失败：" + failure(e));
        }
    }

    /** Candidate SDK values for supervised diagnostics only; never writes and
     * deliberately does not convert them to door-open/closed UI states. */
    private JSONObject readBodyProbe() {
        JSONObject result = new JSONObject();
        try {
            final int function = 553779968;
            JSONArray zones = new JSONArray();
            for (int zone : new int[]{1, 4, 16, 64}) {
                JSONObject entry = new JSONObject().put("zone", zone);
                try {
                    Object supported = bodyZoneSupport(function, zone);
                    entry.put("support", String.valueOf(supported));
                    if ("active".equalsIgnoreCase(String.valueOf(supported))) {
                        Object raw = call(functions, "getFunctionValue", new Class<?>[]{int.class, int.class}, function, zone);
                        if (raw instanceof Number) entry.put("raw", ((Number) raw).intValue());
                    }
                } catch (Exception | LinkageError e) { entry.put("reason", failure(e)); }
                zones.put(entry);
            }
            JSONArray properties = new JSONArray();
            String[] names = {"driver", "driverRear", "passenger", "passengerRear", "trunk"};
            for (int i = 0; i < names.length; i++) {
                int property = 560993300 + i;
                JSONObject entry = new JSONObject().put("name", names[i]).put("propertyId", property);
                try {
                    Object value = call(propertyManager, "getProperty", new Class<?>[]{Class.class, int.class, int.class}, byte[].class, property, 0);
                    if (value == null) throw new IllegalStateException("PROPERTY_VALUE_ABSENT");
                    int status = ((Number) call(value, "getStatus", NONE)).intValue();
                    entry.put("halStatus", status).put("sourceTimestampNanos", call(value, "getTimestamp", NONE));
                    if (status != 0) throw new IllegalStateException("HAL_STATUS_" + status);
                    OfficialCarPayload payload = OfficialCarPayload.parse((byte[]) call(value, "getValue", NONE));
                    entry.put("availabilityRaw", payload.availability).put("formatRaw", payload.format)
                            .put("statusRaw", payload.status).put("raw", payload.data).put("active", payload.active());
                } catch (Exception | LinkageError e) { entry.put("reason", failure(e)); }
                properties.put(entry);
            }
            result.put("functionId", function).put("zones", zones).put("properties", properties)
                    .put("verified", false).put("observedAtMs", System.currentTimeMillis());
        } catch (Exception ignored) { }
        // Aggregate instead of one line per zone/property: the door raw values are
        // the point of this probe, and a diagnostic package needs them with the
        // reason next to them.
        int zoneRaw = 0, propertyRaw = 0;
        StringBuilder details = new StringBuilder();
        JSONArray probedZones = result.optJSONArray("zones");
        if (probedZones != null) for (int i = 0; i < probedZones.length(); i++) {
            JSONObject entry = probedZones.optJSONObject(i);
            if (entry == null) continue;
            if (entry.has("raw")) zoneRaw++;
            else appendProbeDetail(details, "zone" + entry.optInt("zone"), entry.optString("reason"));
        }
        JSONArray probedProperties = result.optJSONArray("properties");
        if (probedProperties != null) for (int i = 0; i < probedProperties.length(); i++) {
            JSONObject entry = probedProperties.optJSONObject(i);
            if (entry == null) continue;
            if (entry.has("raw")) {
                propertyRaw++;
                if (details.length() > 0) details.append(';');
                details.append(entry.optString("name")).append("(raw=").append(entry.opt("raw"))
                        .append(",avail=").append(entry.opt("availabilityRaw"))
                        .append(",status=").append(entry.opt("statusRaw")).append(')');
            } else appendProbeDetail(details, entry.optString("name"), entry.optString("reason"));
        }
        String probeSummary = zoneRaw + "/" + propertyRaw + "/" + details;
        if (probeSummary.equals(lastBodyProbeSummary)) {
            UniLog.heartbeat(LogTags.VEHICLE, "body/probe", "zonesWithRaw", zoneRaw,
                    "propertiesWithRaw", propertyRaw);
        } else {
            lastBodyProbeSummary = probeSummary;
            UniLog.done(LogTags.VEHICLE, "body/probe", "zonesWithRaw", zoneRaw,
                    "propertiesWithRaw", propertyRaw, "details", details.toString());
        }
        return result;
    }

    private static void appendProbeDetail(StringBuilder details, String name, String reason) {
        if (details.length() > 0) details.append(';');
        details.append(name).append("(reason=").append(reason).append(')');
    }

    /** Read and support surface of the two 记忆配置 settings. Support comes from
     * the SDK value table, never from PA availability alone. */
    private JSONObject settingsSnapshot(JSONObject fields, JSONArray errors) throws Exception {
        JSONObject settings = new JSONObject();
        JSONArray modes = driveModes(errors);
        boolean startStopTable = cachedStartStopTable;
        boolean commandable = writeSignaturesAvailable && permitted();
        JSONObject driveMode = fields.optJSONObject("driveMode"), startStop = fields.optJSONObject("startStop");
        boolean driveModeReadable = driveMode != null && driveMode.optBoolean("valid");
        boolean startStopReadable = startStop != null && startStop.optBoolean("valid");
        settings.put("driveMode", new JSONObject()
                .put("propertyId", OfficialCarContract.PA_DRIVE_MODE)
                .put("writeFunction", OfficialCarContract.DRIVE_MODE)
                .put("writeChannel", OfficialCarContract.CB_DRIVE_MODE)
                .put("supported", modes).put("readable", driveModeReadable)
                .put("current", driveModeReadable ? driveMode.opt("value") : JSONObject.NULL)
                .put("commandable", commandable && modes.length() > 0));
        settings.put("startStop", new JSONObject()
                .put("propertyId", OfficialCarContract.PA_START_STOP)
                .put("writeFunction", OfficialCarContract.START_STOP)
                .put("writeChannel", OfficialCarContract.CB_START_STOP)
                .put("supported", new JSONArray().put(Boolean.FALSE).put(Boolean.TRUE))
                .put("readable", startStopReadable)
                .put("current", startStopReadable ? startStop.opt("value") : JSONObject.NULL)
                .put("commandable", commandable && startStopTable));
        return settings;
    }

    /**
     * 驱动模式支持表，按连接代次缓存。
     *
     * <p>厂商的 getSupportedFunctionValue 在模拟器与部分车机上每次都会对空
     * CarPropertyValue 调 getValue，先往 System.err 打十几份完整堆栈再返回
     * notavailable。这张表在一次连接里不变，按 {@link #DRIVE_MODE_REFRESH_MS}
     * 重探即可，避免每秒把主 logcat 缓冲区洗一遍。</p>
     */
    private JSONArray driveModes(JSONArray errors) {
        int epoch = connectionEpoch.get();
        long now = SystemClock.elapsedRealtime();
        boolean due = cachedDriveModeEpoch != epoch
                || now - cachedDriveModeAtMs >= DRIVE_MODE_REFRESH_MS
                || now < cachedDriveModeAtMs;
        if (!due) return cachedDriveModes;
        JSONArray modes = new JSONArray();
        try {
            int[] values = (int[]) call(functions, "getSupportedFunctionValue", new Class<?>[]{int.class},
                    OfficialCarContract.DRIVE_MODE);
            if (values != null)
                for (int value : values) {
                    String name = OfficialCarContract.driveModeNameForSelection(value);
                    if (name != null) modes.put(name);
                }
        } catch (Exception | LinkageError e) {
            errors.put("driveModes:" + failure(e));
            // 失败也记下时间：下一轮再试只会再刷一屏堆栈，留到下一个窗口更稳。
            cachedDriveModeEpoch = epoch;
            cachedDriveModeAtMs = now;
            return cachedDriveModes;
        }
        cachedDriveModeEpoch = epoch;
        cachedDriveModeAtMs = now;
        cachedDriveModes = modes;
        return modes;
    }

    /**
     * 摄像头能力与自动启停支持表。
     *
     * <p>两者都是「这个功能装没装」的静态事实，厂商实现却在未实现时每次调用都
     * 打一行 E 日志（摄像头）或对空属性打整段堆栈（启停）。按连接代次缓存，
     * 60 秒重探一次即可。</p>
     */
    private void refreshSupport() {
        int epoch = connectionEpoch.get();
        long now = SystemClock.elapsedRealtime();
        boolean due = cachedSupportEpoch != epoch
                || now - cachedSupportAtMs >= SUPPORT_REFRESH_MS
                || now < cachedSupportAtMs;
        if (!due) return;
        int capability = -1;
        try {
            Object value = call(functions, "getFunctionValue", new Class<?>[]{int.class},
                    OfficialCarContract.PAC_CAMERA_CAPABILITY);
            if (value instanceof Number) capability = ((Number) value).intValue();
        } catch (Exception | LinkageError ignored) {}
        if (capability < 0 || capability == 0xFF) {
            try {
                Object legacy = call(functions, "getFunctionValue", new Class<?>[]{int.class},
                        OfficialCarContract.PAS_FUNC_PAC_CAMERA_TYPE);
                if (legacy instanceof Number) {
                    int lv = ((Number) legacy).intValue();
                    if (lv >= 0 && lv != 0xFF) capability = OfficialCarContract.normalizeCameraCapability(lv);
                }
            } catch (Exception | LinkageError ignored) {}
        }
        boolean startStopTable = false;
        try {
            int[] values = (int[]) call(functions, "getSupportedFunctionValue", new Class<?>[]{int.class},
                    OfficialCarContract.START_STOP);
            startStopTable = values != null && OfficialCarContract.containsValue(values, 0)
                    && OfficialCarContract.containsValue(values, 1);
        } catch (Exception | LinkageError ignored) {}
        cachedSupportEpoch = epoch;
        cachedSupportAtMs = now;
        cachedCameraCapability = capability;
        cachedStartStopTable = startStopTable;
    }

    /** 车身门控 zone 支持表，600ms 探针里只需按窗口重问一次。 */
    private Object bodyZoneSupport(int function, int zone) throws Exception {
        int epoch = connectionEpoch.get();
        long now = SystemClock.elapsedRealtime();
        String key = function + ":" + zone;
        boolean expired = cachedBodyZoneEpoch != epoch
                || now - cachedBodyZoneAtMs >= SUPPORT_REFRESH_MS
                || now < cachedBodyZoneAtMs;
        if (expired) {
            cachedBodyZoneEpoch = epoch;
            cachedBodyZoneAtMs = now;
            cachedBodyZones = new JSONObject();
        } else if (cachedBodyZones.has(key)) {
            return cachedBodyZones.get(key);
        }
        Object supported = call(functions, "isFunctionSupported", new Class<?>[]{int.class, int.class}, function, zone);
        cachedBodyZones.put(key, String.valueOf(supported));
        return supported;
    }

    private JSONObject readField(String key, int property, int function, int zone, String kind) throws Exception {
        JSONObject field = invalid("尚未获得有效读数").put("propertyId", property)
                .put("propertyHex", String.format("0x%08x", property)).put("areaId", 0)
                .put("functionId", function).put("zone", zone).put("encoding", "GeelyProto.PublicAttrValue");
        field.put("kind", kind).put("source", "官方 CarPropertyManager PA");
        try {
            Object value = call(propertyManager, "getProperty", new Class<?>[]{Class.class, int.class, int.class}, byte[].class, property, 0);
            if (value == null) throw new IllegalStateException("PROPERTY_VALUE_ABSENT");
            int halStatus = ((Number) call(value, "getStatus", NONE)).intValue();
            field.put("halStatus", halStatus).put("sourceTimestampNanos", call(value, "getTimestamp", NONE));
            if (halStatus != 0) throw new IllegalStateException("HAL_STATUS_" + halStatus);
            OfficialCarPayload pa = OfficialCarPayload.parse((byte[]) call(value, "getValue", NONE));
            field.put("availabilityRaw", pa.availability).put("formatRaw", pa.format)
                    .put("statusRaw", pa.status).put("raw", pa.data).put("wireInt32", pa.int32Wire).put("levelRaw", pa.level);
            field.put("supported", pa.availability != null && pa.availability != 0);
            if (!pa.active()) throw new IllegalStateException("PA_NOT_ACTIVE_" + pa.availability);
            if (function != 0) {
                Object support = zone == 0
                        ? call(functions, "isFunctionSupported", new Class<?>[]{int.class}, function)
                        : call(functions, "isFunctionSupported", new Class<?>[]{int.class, int.class}, function, zone);
                String status = String.valueOf(support);
                field.put("supportStatus", status);
                if (!"active".equals(status)) {
                    field.put("supported", !"notavailable".equals(status) && !"error".equals(status));
                    throw new IllegalStateException("FUNCTION_" + status);
                }
            }
            Object decoded = decode(pa, kind, field);
            if ("pressureUnit".equals(kind)) {
                try { field.put("sdkMappedValue", call(functions, "getFunctionValue", new Class<?>[]{int.class}, OfficialCarContract.TIRE_PRESSURE_UNIT)); }
                catch (Exception e) { field.put("sdkReadError", failure(e)); }
            }
            if (decoded == null) throw new IllegalStateException("UNKNOWN_ENUM_OR_RANGE");
            boolean mappingConsistent = checkSdkMapping(function, zone, kind, pa, field);
            field.put("valid", true).put("value", decoded).put("updatedAtMs", System.currentTimeMillis())
                    .put("updatedAtElapsedMs", SystemClock.elapsedRealtime())
                    .put("reason", "");
            boolean control = function == OfficialCarContract.TEMP || function == OfficialCarContract.FAN
                    || function == OfficialCarContract.POWER || function == OfficialCarContract.AUTO
                    || function == OfficialCarContract.AC || function == OfficialCarContract.CIRCULATION
                    || function == OfficialCarContract.SYNC || function == OfficialCarContract.HEAT || function == OfficialCarContract.VENT
                    || function == OfficialCarContract.BLOWING;
            field.put("writable", control && writeSignaturesAvailable && permitted()
                    && mappingConsistent
                    && (!"temp".equals(kind) || "°C".equals(field.optString("sourceUnit")))
                    && (!"fan".equals(kind) || !field.optBoolean("automatic")));
        } catch (Exception | LinkageError e) { field.put("reason", failure(e)); }
        return field;
    }

    /** Compare native PA with the real official mapper, rather than visual icon guesses.
     * A transient change between two reads is diagnostic and disables only that write.
     */
    private boolean checkSdkMapping(int function, int zone, String kind, OfficialCarPayload pa, JSONObject field) throws Exception {
        if (function == 0) return true;
        try {
            Number expected;
            if ("temp".equals(kind)) expected = pa.doubleData();
            else if ("seat".equals(kind)) expected = pa.integerData() == 0 ? 0 : function + pa.integerData();
            else if ("fan".equals(kind)) expected = field.getInt("sdkValue");
            else if ("blowing".equals(kind)) expected = OfficialCarContract.blowingSdkValue(pa.integerData());
            else if (function == OfficialCarContract.CIRCULATION)
                expected = pa.integerData() == 1 ? OfficialCarContract.CIRCULATION_INNER : OfficialCarContract.CIRCULATION_OUTSIDE;
            else expected = pa.integerData();
            String getter = "temp".equals(kind) ? "getCustomizeFunctionValue" : "getFunctionValue";
            Object actual = zone == 0 ? call(functions, getter, new Class<?>[]{int.class}, function)
                    : call(functions, getter, new Class<?>[]{int.class, int.class}, function, zone);
            boolean consistent = OfficialCarCommand.matches(actual, expected);
            field.put("sdkExpectedValue", expected).put("sdkMappedValue", actual).put("sdkMappingConsistent", consistent);
            return consistent;
        } catch (Exception e) { field.put("sdkReadError", failure(e)).put("sdkMappingConsistent", false); return false; }
    }

    private boolean freshWritable(JSONObject field) {
        if (field == null || !field.optBoolean("valid") || !field.optBoolean("supported") || !field.optBoolean("writable")) return false;
        long age = SystemClock.elapsedRealtime() - field.optLong("updatedAtElapsedMs", -1);
        return age >= 0 && age <= 2500 && "active".equals(field.optString("supportStatus"));
    }

    /** The sole SDK setter call site. Only command() can schedule this method. */
    private void executeUiCommand(long id, String key, String action, String zone, String mode, long requestedAt, int epoch) {
        try {
            requireCommandConnection(requestedAt, epoch);
            JSONObject snapshot = snapshot();
            JSONObject previous = snapshot.getJSONObject("fields").getJSONObject(key);
            if ("power".equals(key) && retainedClimate.optBoolean("power", true) == false)
                previous = powerFallback(previous);
            if (!freshWritable(previous)) throw new IllegalStateException("STALE_OR_UNSUPPORTED");
            JSONObject fresh = readField(key, previous.getInt("propertyId"), previous.getInt("functionId"), previous.getInt("zone"), previous.getString("kind"));
            if ("power".equals(key) && retainedClimate.optBoolean("power", true) == false)
                fresh = powerFallback(fresh);
            if (!freshWritable(fresh)) throw new IllegalStateException("TARGET_READ_INVALID:" + fresh.optString("reason"));
            int driver = snapshot.optInt("driverZone");
            if (("seat-heat".equals(action) || "seat-vent".equals(action)) && driver != driverZone(new JSONArray()))
                throw new IllegalStateException("DRIVER_ZONE_CHANGED");
            double min = 16, max = 31, step = 0.5;
            if ("temp-up".equals(action) || "temp-down".equals(action)) {
                if (cachedTempEpoch != epoch || Double.isNaN(cachedTempMin) || Double.isNaN(cachedTempMax) || Double.isNaN(cachedTempStep)) {
                    cachedTempMin = ((Number) call(functions, "getCustomizeFunctionValue", new Class<?>[]{int.class}, OfficialCarContract.TEMP_MIN)).doubleValue();
                    cachedTempMax = ((Number) call(functions, "getCustomizeFunctionValue", new Class<?>[]{int.class}, OfficialCarContract.TEMP_MAX)).doubleValue();
                    cachedTempStep = ((Number) call(functions, "getCustomizeFunctionValue", new Class<?>[]{int.class}, OfficialCarContract.TEMP_STEP)).doubleValue();
                    cachedTempEpoch = epoch;
                }
                min = cachedTempMin; max = cachedTempMax; step = cachedTempStep;
            }
            OfficialCarCommand plan = OfficialCarCommand.plan(action, zone, mode, fresh.opt("value"), driver, min, max, step);
            if (plan == null) throw new IllegalArgumentException("COMMAND_VALUE_OR_RANGE");
            if (OfficialCarCommand.matches(fresh.opt("value"), plan.expected)) {
                commandStatus(id, key, "unchanged", "目标已达到，无需发送");
                UniLog.done(LogTags.VEHICLE, "vehicle/command", "id", id, "key", key, "result", "unchanged");
                commandBusy.set(false); return;
            }
            requireCommandConnection(requestedAt, epoch);
            Object accepted;
            if (plan.temperature != null) {
                accepted = call(functions, "setCustomizeFunctionValue", new Class<?>[]{int.class, int.class, float.class}, plan.function, plan.zone, plan.temperature);
            } else if (plan.zone != 0) {
                accepted = call(functions, "setFunctionValue", new Class<?>[]{int.class, int.class, int.class}, plan.function, plan.zone, plan.intValue);
            } else {
                accepted = call(functions, "setFunctionValue", new Class<?>[]{int.class, int.class}, plan.function, plan.intValue);
            }
            if (!Boolean.TRUE.equals(accepted)) throw new IllegalStateException("SDK_REJECTED");
            if ("power".equals(key) && Boolean.TRUE.equals(plan.expected)) {
                // 领克 05 空调关闭状态下单独发 POWER=1 可能不会唤醒 ECU；
                // 按关机前记住的 retainedClimate 自动补发 AUTO=1 或上次手动风量档位唤醒。
                try {
                    if (retainedClimate.optBoolean("auto", true)) {
                        call(functions, "setFunctionValue", new Class<?>[]{int.class, int.class},
                                OfficialCarContract.AUTO, 1);
                    } else {
                        int savedFan = retainedClimate.optInt("fan", 2);
                        if (savedFan < 1 || savedFan > 7) savedFan = 2;
                        call(functions, "setFunctionValue", new Class<?>[]{int.class, int.class},
                                OfficialCarContract.FAN, OfficialCarContract.FAN + savedFan);
                    }
                } catch (Throwable ignored) {}
            }
            pending = new PendingCommand(id, key, plan.expected, fresh.optLong("sourceTimestampNanos"), epoch);
            commandStatus(id, key, "sent", "已发送，等待状态读回");
            UniLog.i(LogTags.VEHICLE, "写入已发送，等待状态读回", "id", id, "key", key,
                    "function", plan.function, "zone", plan.zone, "expected", plan.expected,
                    "temperature", plan.temperature);
            UniLog.done(LogTags.VEHICLE, "vehicle/command", "id", id, "key", key,
                    "function", plan.function, "zone", plan.zone);
            refreshClimateSoon();
        } catch (Exception | LinkageError e) {
            lastCommandSettledAtElapsedMs = SystemClock.elapsedRealtime();
            pending = null; commandStatus(id, key, "failed", failure(e)); commandBusy.set(false);
            UniLog.fail(LogTags.VEHICLE, "vehicle/command", "id", id, "key", key, "error", failure(e));
        }
    }

    private JSONObject powerFallback(JSONObject fresh) {
        if (freshWritable(fresh) || lastPowerField == null
                || !Boolean.FALSE.equals(lastPowerField.opt("value"))) return fresh;
        try {
            JSONObject fallback = new JSONObject(lastPowerField.toString());
            long now = System.currentTimeMillis();
            fallback.put("valid", true).put("value", false).put("reason", "电源关闭；保留最后一次可写元数据")
                    .put("updatedAtMs", now).put("updatedAtElapsedMs", SystemClock.elapsedRealtime())
                    .put("supportStatus", "active").put("writable", true);
            return fallback;
        } catch (Exception e) { return fresh; }
    }

    private JSONObject captureClimateProfile(JSONObject state) throws Exception {
        JSONObject profile = new JSONObject(); JSONObject fields = state.optJSONObject("fields");
        if (fields == null) return profile;
        for (String key : new String[]{"left", "right", "fan", "auto", "ac", "sync", "recirc"}) {
            JSONObject field = fields.optJSONObject(key);
            if (field != null && field.optBoolean("valid")) profile.put(key, field.opt("value"));
        }
        return profile;
    }

    private void beginClimateRestore() {
        JSONObject profile = restoreProfile;
        if (profile == null || profile.length() == 0) return;
        restoreQueue.clear(); restoringClimate = true;
        for (String key : new String[]{"left", "right", "fan", "auto", "ac", "sync", "recirc"}) {
            if (!profile.has(key)) continue;
            // AUTO has no safe direct fan write on this firmware; the AUTO switch restores that mode.
            if ("fan".equals(key) && "auto".equals(profile.opt(key))) continue;
            restoreQueue.add(new RestoreStep(key, profile.opt(key)));
        }
        UniLog.enter(LogTags.VEHICLE, "vehicle/restore", "steps", restoreQueue.size());
        scheduleNextRestore();
    }

    private void scheduleNextRestore() {
        if (!restoringClimate) return;
        if (restoreQueue.isEmpty()) { restoringClimate = false; commandBusy.set(false); return; }
        try { worker.schedule(new Runnable() { public void run() { executeRestoreStep(); } }, 240, TimeUnit.MILLISECONDS); }
        catch (RuntimeException e) { cancelRestore("恢复队列无法执行：" + e.getMessage()); }
    }

    private void executeRestoreStep() {
        if (!restoringClimate || closed) return;
        RestoreStep step = restoreQueue.poll();
        if (step == null) { restoringClimate = false; commandBusy.set(false); return; }
        try {
            requireCommandConnection(SystemClock.elapsedRealtime(), connectionEpoch.get());
            JSONObject snapshot = snapshot();
            JSONObject previous = snapshot.getJSONObject("fields").optJSONObject(step.key);
            if (previous == null) throw new IllegalStateException("FIELD_METADATA_ABSENT");
            JSONObject fresh = readField(step.key, previous.getInt("propertyId"), previous.getInt("functionId"),
                    previous.getInt("zone"), previous.getString("kind"));
            if (!freshWritable(fresh)) throw new IllegalStateException("TARGET_READ_INVALID:" + fresh.optString("reason"));
            OfficialCarCommand plan = OfficialCarCommand.restore(step.key, step.value, snapshot.optInt("driverZone"));
            if (plan == null) throw new IllegalArgumentException("RESTORE_VALUE_OR_RANGE");
            if (OfficialCarCommand.matches(fresh.opt("value"), plan.expected)) {
                commandStatus(++commandSequence, step.key, "confirmed", "打开后配置已保留");
                UniLog.done(LogTags.VEHICLE, "vehicle/restore", "key", step.key, "result", "unchanged");
                scheduleNextRestore(); return;
            }
            Object accepted;
            if (plan.temperature != null) accepted = call(functions, "setCustomizeFunctionValue",
                    new Class<?>[]{int.class, int.class, float.class}, plan.function, plan.zone, plan.temperature);
            else if (plan.zone != 0) accepted = call(functions, "setFunctionValue",
                    new Class<?>[]{int.class, int.class, int.class}, plan.function, plan.zone, plan.intValue);
            else accepted = call(functions, "setFunctionValue", new Class<?>[]{int.class, int.class},
                    plan.function, plan.intValue);
            if (!Boolean.TRUE.equals(accepted)) throw new IllegalStateException("SDK_REJECTED");
            pending = new PendingCommand(++commandSequence, step.key, plan.expected,
                    fresh.optLong("sourceTimestampNanos"), connectionEpoch.get());
            commandStatus(pending.id, step.key, "sent", "打开后恢复关闭前配置");
            UniLog.done(LogTags.VEHICLE, "vehicle/restore", "key", step.key, "function", plan.function,
                    "zone", plan.zone, "expected", plan.expected);
            refreshSoon();
        } catch (Exception | LinkageError e) {
            UniLog.fail(LogTags.VEHICLE, "vehicle/restore", "key", step.key, "error", failure(e));
            cancelRestore("部分配置未恢复：" + failure(e));
        }
    }

    private void cancelRestore(String reason) {
        restoreQueue.clear(); restoringClimate = false; commandBusy.set(false);
        if (pending != null) { commandStatus(pending.id, pending.key, "failed", reason); pending = null; }
        else commandStatus(++commandSequence, "climate", "failed", reason);
        UniLog.fail(LogTags.VEHICLE, "vehicle/restore", "reason", reason);
    }

    private void requireCommandConnection(long requestedAt, int epoch) {
        if (closed || !sdkReady || propertyManager == null || !permitted() || epoch != connectionEpoch.get())
            throw new IllegalStateException("CONNECTION_CHANGED");
        if (SystemClock.elapsedRealtime() - requestedAt > 2000) throw new IllegalStateException("COMMAND_EXPIRED");
    }

    private void checkPending(JSONObject fields) {
        if (pending == null) return;
        if (pending.epoch != connectionEpoch.get()) { finishCommand("failed", "车辆服务曾断开；命令不重放"); return; }
        JSONObject field = fields.optJSONObject(pending.key);
        if (field != null && field.optBoolean("valid")
                && field.optLong("updatedAtElapsedMs") >= pending.sentAt
                && (pending.sourceTimestamp <= 0 || field.optLong("sourceTimestampNanos") > pending.sourceTimestamp)
                && OfficialCarCommand.matches(field.opt("value"), pending.expected))
            finishCommand("confirmed", "目标状态已读回");
        else if (SystemClock.elapsedRealtime() > pending.deadline) finishCommand("timeout", "未在5秒内获得目标状态读回");
    }

    private void finishCommand(String status, String reason) {
        if (pending == null) return;
        commandStatus(pending.id, pending.key, status, reason);
        boolean powerOffConfirmed = "power".equals(pending.key) && Boolean.FALSE.equals(pending.expected) && "confirmed".equals(status);
        boolean powerOnConfirmed = "power".equals(pending.key) && Boolean.TRUE.equals(pending.expected) && "confirmed".equals(status);
        if (powerOffConfirmed) { restoreProfile = nextRestoreProfile; nextRestoreProfile = null; }
        if (!"confirmed".equals(status)) { restoreQueue.clear(); restoringClimate = false; }
        boolean startupSetting = pending.startup;
        if (startupSetting) memoryResult(pending.key, status, reason);
        lastCommandSettledAtElapsedMs = SystemClock.elapsedRealtime();
        pending = null;
        if (powerOnConfirmed && restoreProfile != null && restoreProfile.length() > 0) {
            beginClimateRestore(); return;
        }
        if (restoringClimate && !restoreQueue.isEmpty()) { scheduleNextRestore(); return; }
        restoringClimate = false; commandBusy.set(false);
        if (startupSetting) pumpMemory();
    }

    private void commandStatus(long id, String key, String status, String reason) {
        try { lastCommandJson = new JSONObject().put("id", id).put("field", key).put("status", status)
                .put("reason", reason).put("updatedAtMs", System.currentTimeMillis()).toString(); }
        catch (Exception ignored) {}
        // Every command transition passes through here, so this is the one place
        // that can say whether a write went out and whether it was read back.
        if ("failed".equals(status) || "timeout".equals(status) || "cancelled".equals(status))
            UniLog.w(LogTags.VEHICLE, "命令未成功", "id", id, "key", key, "status", status, "reason", reason);
        else if (!"queued".equals(status))
            UniLog.i(LogTags.VEHICLE, "命令状态变更", "id", id, "key", key, "status", status, "reason", reason);
        notifyChanged();
    }

    private static final class RestoreStep {
        final String key; final Object value;
        RestoreStep(String key, Object value) { this.key = key; this.value = value; }
    }

    private static final class PendingCommand {
        final long id, sourceTimestamp, sentAt = SystemClock.elapsedRealtime(), deadline = sentAt + 5000;
        final String key;
        final Object expected;
        final int epoch;
        /** true when the startup 记忆配置 profile issued this write. */
        final boolean startup;
        PendingCommand(long id, String key, Object expected, long sourceTimestamp, int epoch) {
            this(id, key, expected, sourceTimestamp, epoch, false);
        }
        PendingCommand(long id, String key, Object expected, long sourceTimestamp, int epoch, boolean startup) {
            this.id = id; this.key = key; this.expected = expected; this.sourceTimestamp = sourceTimestamp;
            this.epoch = epoch; this.startup = startup;
        }
    }

    private static final class MemoryWrite {
        final String key;
        final OfficialCarCommand plan;
        MemoryWrite(String key, OfficialCarCommand plan) { this.key = key; this.plan = plan; }
    }

    private static Object decode(OfficialCarPayload pa, String kind, JSONObject field) throws Exception {
        if ("temp".equals(kind)) {
            Double raw = pa.doubleData();
            if (raw == null || pa.format == null || (pa.format != 0 && pa.format != 1)) return null;
            double celsius = pa.format == 0 ? raw : (raw - 32) * 5 / 9;
            // Actual framework constants: 16.0, 31.0, 0.5. No legacy x2 decoding.
            if (celsius < 16 || celsius > 31 || Math.abs(celsius * 2 - Math.rint(celsius * 2)) > 0.01) return null;
            field.put("unit", "°C").put("sourceUnit", pa.format == 0 ? "°C" : "°F");
            return celsius;
        }
        if ("pressure".equals(kind)) {
            Double raw = pa.doubleData();
            field.put("unit", "bar").put("unitVerified", true).put("scale", 0.01);
            // 乘用车正常胎压为 1.5 ~ 3.5 bar，极端上限不超过 4.5 bar。
            // 领克/吉利 CAN 协议中 0xFF (255 / 6.375 bar / 637.5) 为熄火/离线/传感器休眠保留标志 (SNA)。
            return raw != null && raw >= 50 && raw <= 450 ? raw / 100.0 : null;
        }
        Integer raw = pa.integerData();
        if (raw == null) return null;
        field.put("unit", "");
        if ("switch".equals(kind)) return OfficialCarContract.switchValue(raw) ? raw == 1 : null;
        if ("seat".equals(kind)) { field.put("unit", "档"); return OfficialCarContract.seatLevel(raw) ? raw : null; }
        if ("fan".equals(kind)) {
            if (!OfficialCarContract.fanLevel(raw)) return null;
            field.put("automatic", raw == 8).put("sdkValue", raw == 0 ? 0 : OfficialCarContract.FAN + (raw == 8 ? 10 : raw));
            // AUTO is a mode, not a ninth manual fan level.
            return raw == 8 ? "auto" : raw;
        }
        if ("pressureUnit".equals(kind)) {
            String preference = OfficialCarContract.pressurePreference(raw);
            if (preference == null) field.put("sdkFallback", "kPa").put("unitVerified", false);
            return preference;
        }
        if ("blowing".equals(kind)) {
            field.put("sdkValue", OfficialCarContract.blowingSdkValue(raw));
            return OfficialCarContract.blowingMode(raw);
        }
        return null;
    }

    private int driverZone(JSONArray errors) {
        try {
            Object value = call(propertyManager, "getProperty", new Class<?>[]{Class.class, int.class, int.class}, Integer[].class, OfficialCarContract.CAR_CONFIG, 0);
            if (value == null || ((Number) call(value, "getStatus", NONE)).intValue() != 0) return 0;
            Integer[] config = (Integer[]) call(value, "getValue", NONE);
            if (config == null || config.length <= 8 || config[8] == null) return 0;
            // Framework CarFunctionValueImpl.isSteeringwheelRight uses index 8 == 2.
            return config[8] == 1 ? 1 : config[8] == 2 ? 4 : 0;
        } catch (Exception | LinkageError e) { errors.put("driverZone:" + failure(e)); return 0; }
    }

    private void subscribe(JSONArray errors) {
        if (subscribed) return;
        subscribed = true;
        try {
            Class<?> type = Class.forName(OfficialCarContract.FUNCTION_WATCHER);
            Object listener = proxy(type, new Callback() { public void event(String name, Object[] args) { refreshClimateSoon(); } });
            Object registered = call(functions, "registerFunctionValueWatcher", new Class<?>[]{int[].class, type}, OfficialCarContract.WATCHED_FUNCTIONS.clone(), listener);
            if (!Boolean.TRUE.equals(registered)) throw new IllegalStateException("WATCHER_REJECTED");
            registrations.add(new Registration(functions, type, listener, "unregisterFunctionValueWatcher"));
            UniLog.i(LogTags.VEHICLE, "已注册官方属性回调", "functions", OfficialCarContract.WATCHED_FUNCTIONS.length);
        } catch (Exception | LinkageError e) {
            errors.put("functionCallback:" + failure(e));
            UniLog.w(LogTags.VEHICLE, "官方属性回调注册失败", e, "error", failure(e));
        }
        int registered = 0;
        for (String prefix : new String[]{"PaDTpmsTirePressureFrntLe", "PaDTpmsTirePressureFrntRi", "PaDTpmsTirePressureReLe", "PaDTpmsTirePressureReRi", "PaDTpmsUnitSetting"}) {
            try {
                Class<?> type = Class.forName(OfficialCarContract.SIGNAL_PACKAGE + prefix + "ChangedCallback");
                Object listener = proxy(type, new Callback() { public void event(String name, Object[] args) { refreshSoon(); } });
                call(signals, "registerSignalChangedCallback", new Class<?>[]{type}, listener);
                registrations.add(new Registration(signals, type, listener, "unregisterSignalChangedCallback"));
                registered++;
            } catch (Exception | LinkageError e) { errors.put(prefix + ":" + failure(e)); }
        }
        // One line for the whole group: the five registrations are one decision.
        if (registered > 0) UniLog.i(LogTags.VEHICLE, "已注册官方信号回调", "count", registered);
    }

    private VehicleIdentity.Info resolveIdentity() {
        VehicleIdentity.Info current = cachedIdentity;
        if (current != null && current.isKnown()) return current;
        VehicleIdentity.Info probed = VehicleIdentityReader.read(context, sdkCar, androidCar);
        if (probed.isKnown() || current == null) {
            cachedIdentity = probed;
            if (probed.isKnown()) {
                UniLog.i(LogTags.VEHICLE, "识别车辆品牌型号",
                        "brand", probed.brand, "model", probed.model,
                        "vehicleType", probed.vehicleType, "projectCode", probed.projectCode,
                        "displayName", probed.displayName);
            }
        }
        return cachedIdentity;
    }

    private JSONObject base() throws Exception {
        JSONObject j = new JSONObject().put("connected", false).put("writable", false).put("readOnly", true)
                .put("source", "官方 Car.create / CarPropertyManager PA 只读")
                .put("fields", new JSONObject()).put("climate", new JSONObject())
                .put("seatCapabilities", new JSONObject()).put("errors", new JSONArray())
                .put("updatedAtMs", System.currentTimeMillis());
        VehicleIdentity.Info id = resolveIdentity();
        if (id != null) {
            if (!id.brand.isEmpty()) j.put("brand", id.brand);
            if (!id.model.isEmpty()) j.put("model", id.model);
            if (!id.vehicleType.isEmpty()) j.put("vehicleType", id.vehicleType);
            if (!id.projectCode.isEmpty()) j.put("projectCode", id.projectCode);
            if (!id.displayName.isEmpty()) j.put("displayName", id.displayName);
        }
        return j;
    }

    private JSONObject unavailable(String reason) {
        try { return base().put("reason", reason); }
        catch (Exception e) { return new JSONObject(); }
    }

    private static JSONObject invalid(String reason) throws Exception {
        return new JSONObject().put("valid", false).put("verified", false).put("apiVerified", true)
                .put("supported", false).put("writable", false).put("reason", reason);
    }

    private static JSONObject copy(JSONObject value) throws Exception { return new JSONObject(value.toString()); }
    private static void add(JSONObject fields, JSONObject value, String key) throws Exception { fields.put(key, value); }
    private void publishUnavailable(String reason) { cameraCapability = -1; publish(unavailable(reason)); }
    private void publish(JSONObject state) {
        if (closed) return;
        String raw = state.toString();
        stateJson = raw;
        publishedAtElapsed = SystemClock.elapsedRealtime();
        String sig = TIMESTAMP_PATTERN.matcher(raw).replaceAll("\"t\":0");
        if (!sig.equals(lastNotifiedSignature)) {
            lastNotifiedSignature = sig;
            notifyChanged();
        }
    }

    private void notifyChanged() {
        if (changed != null) main.post(new Runnable() { public void run() { if (!closed) changed.run(); } });
    }

    private interface Callback { void event(String name, Object[] args); }
    private static Object proxy(final Class<?> type, final Callback callback) {
        return Proxy.newProxyInstance(type.getClassLoader(), new Class<?>[]{type}, new InvocationHandler() {
          public Object invoke(Object instance, Method method, Object[] args) {
            if (method.getDeclaringClass() == Object.class) {
                if ("hashCode".equals(method.getName())) return System.identityHashCode(instance);
                if ("equals".equals(method.getName())) return args != null && instance == args[0];
                return "OfficialCarReader:" + type.getSimpleName();
            }
            callback.event(method.getName(), args);
            return null;
          }
        });
    }

    private static Object call(Object receiver, String name, Class<?>[] types, Object... args) throws Exception {
        if (receiver == null) throw new IllegalStateException("RECEIVER_ABSENT_" + name);
        Method method = receiver.getClass().getMethod(name, types);
        return method.invoke(receiver, args);
    }

    private static String failure(Throwable error) {
        while (error instanceof InvocationTargetException && error.getCause() != null) error = error.getCause();
        String message = error.getMessage();
        return error.getClass().getSimpleName() + (message == null ? "" : ":" + message);
    }

    @Override public synchronized void close() {
        if (closed) return;
        closed = true; sdkReady = false;
        UniLog.i(LogTags.VEHICLE, "车辆读取器关闭", "source", "official");
        stateJson = unavailable("官方车辆读取器已关闭").toString();
        publishedAtElapsed = SystemClock.elapsedRealtime();
        worker.execute(new Runnable() { public void run() {
            if (pending != null) finishCommand("cancelled", "读取器已关闭");
            for (Registration item : registrations) {
                try { call(item.receiver, item.remove, new Class<?>[]{item.type}, item.listener); }
                catch (Exception | LinkageError ignored) { /* Local listener release is best effort. */ }
            }
            registrations.clear();
        } });
        worker.shutdown();
        main.post(new Runnable() { public void run() {
            synchronized (OfficialCarReader.class) {
                java.util.Iterator<WeakReference<OfficialCarReader>> iterator = readers.iterator();
                while (iterator.hasNext()) {
                    OfficialCarReader reader = iterator.next().get();
                    if (reader == null || reader == OfficialCarReader.this) iterator.remove();
                }
            }
            OfficialClusterTelemetry.unregister();
            try { if (androidCar != null) call(androidCar, "disconnect", NONE); }
            catch (Exception | LinkageError ignored) {}
            propertyManager = null;
            UniLog.i(LogTags.VEHICLE, "车辆通道已断开", "source", "official");
        } });
    }

    private static final class Registration {
        final Object receiver, listener;
        final Class<?> type;
        final String remove;
        Registration(Object receiver, Class<?> type, Object listener, String remove) {
            this.receiver = receiver; this.type = type; this.listener = listener; this.remove = remove;
        }
    }
}
