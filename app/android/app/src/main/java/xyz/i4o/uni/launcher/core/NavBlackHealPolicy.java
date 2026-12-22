package xyz.i4o.uni.launcher.core;

/**
 * 嵌入导航地图防黑屏分级自愈与冷启动跳板拦回策略（纯 Java，无 Android 依赖，可 JVM 单测）。
 *
 * <p>对齐 CarDesk {@code PipBlackHeal} 实车验证方案：
 * <ul>
 *   <li>Stage 0 → {@link Action#RELAUNCH}（冷却 8s）：重新把导航 task 迁回虚拟屏或重发启动；</li>
 *   <li>Stage 1 → {@link Action#REBUILD}（冷却 20s）：释放并重建 VirtualDisplay + SurfaceTexture；</li>
 *   <li>Stage 2 → {@link Action#NONE}（放弃，绝不无限重启循环）；</li>
 *   <li>一旦收到有效新帧（{@link #onFrameArrived(long)}）立即复位至 Stage 0。</li>
 * </ul>
 */
public final class NavBlackHealPolicy {
    public static final int STAGE_NONE = 0;
    public static final int STAGE_RELAUNCH = 1;
    public static final int STAGE_REBUILD = 2;

    public static final long COOLDOWN_FIRST_MS = 8_000L;
    public static final long COOLDOWN_SECOND_MS = 20_000L;
    public static final long STALL_TIMEOUT_MS = 12_000L;
    public static final long COLD_START_GUARD_MS = 3_500L;

    public enum Action {
        NONE,
        RELAUNCH,
        REBUILD
    }

    public static final class Decision {
        public final Action action;
        public final String reason;

        public Decision(Action action, String reason) {
            this.action = action;
            this.reason = reason;
        }
    }

    private int stage = STAGE_NONE;
    private long lastHealAtMs = Long.MIN_VALUE;
    private long activeSinceMs = Long.MIN_VALUE;
    private long lastFrameAtMs = Long.MIN_VALUE;
    private long coldStartGuardUntilMs = Long.MIN_VALUE;
    private int relaunchCount;
    private int rebuildCount;
    private int hijackInterceptCount;
    private String lastReason = "";

    public static long cooldownFor(int stage) {
        if (stage == STAGE_NONE) return COOLDOWN_FIRST_MS;
        if (stage == STAGE_RELAUNCH) return COOLDOWN_SECOND_MS;
        return Long.MAX_VALUE;
    }

    public synchronized void onActivated(long nowMs, boolean freshLaunch) {
        activeSinceMs = nowMs;
        if (freshLaunch) {
            coldStartGuardUntilMs = nowMs + COLD_START_GUARD_MS;
        }
    }

    public synchronized void onFrameArrived(long nowMs) {
        lastFrameAtMs = nowMs;
        stage = STAGE_NONE;
        lastReason = "";
    }

    public synchronized void onDeactivated() {
        activeSinceMs = Long.MIN_VALUE;
    }

    /** 严格白名单：仅当主屏顶层包名严格等于当前嵌入地图包名时才允许触发冷启动跳板拦回。 */
    public static boolean matchesEmbeddedMapPackage(String topPackage, String embeddedMapPackage) {
        return topPackage != null
                && embeddedMapPackage != null
                && !embeddedMapPackage.isEmpty()
                && embeddedMapPackage.equals(topPackage);
    }

    /** 严格白名单：仅当全局焦点明确落在我们自己的嵌入式虚拟屏上时才回收焦点至宿主桌面。 */
    public static boolean shouldReclaimVirtualDisplayFocus(
            int focusedDisplayId, int virtualDisplayId, int defaultDisplayId) {
        return virtualDisplayId != defaultDisplayId
                && virtualDisplayId >= 0
                && focusedDisplayId == virtualDisplayId;
    }

    /** 是否处于嵌入冷启动防抢主屏拦回窗口内（例如高德跳板 Activity 刚拉起把桌面挤到 onPause）。 */
    public synchronized boolean shouldInterceptColdStartHijack(long nowMs) {
        if (coldStartGuardUntilMs == Long.MIN_VALUE || nowMs > coldStartGuardUntilMs) return false;
        coldStartGuardUntilMs = Long.MIN_VALUE;
        hijackInterceptCount++;
        return true;
    }

    /** 评估当前是否需要触发分级自愈。 */
    public synchronized Decision evaluate(long nowMs, boolean visible, boolean ready, boolean taskOffDisplay) {
        if (!visible || activeSinceMs == Long.MIN_VALUE) {
            return new Decision(Action.NONE, "不可见或未激活");
        }
        if (stage >= STAGE_REBUILD) {
            return new Decision(Action.NONE, "已达自愈上限，停止重试");
        }
        boolean frameMissing = !ready && (nowMs - activeSinceMs) >= STALL_TIMEOUT_MS;
        boolean frameStalledAfterResume = ready
                && lastFrameAtMs != Long.MIN_VALUE
                && lastFrameAtMs < activeSinceMs
                && (nowMs - activeSinceMs) >= STALL_TIMEOUT_MS;
        String fault = null;
        if (taskOffDisplay) fault = "导航任务不在虚拟屏上";
        else if (frameMissing) fault = "首帧超时未到达";
        else if (frameStalledAfterResume) fault = "恢复可见后无新帧输出";

        if (fault == null) return new Decision(Action.NONE, "画面正常");

        long sinceLast = lastHealAtMs == Long.MIN_VALUE ? Long.MAX_VALUE : (nowMs - lastHealAtMs);
        if (sinceLast < cooldownFor(stage)) {
            return new Decision(Action.NONE, "自愈冷却中");
        }

        lastHealAtMs = nowMs;
        lastReason = fault;
        if (stage == STAGE_NONE) {
            stage = STAGE_RELAUNCH;
            relaunchCount++;
            return new Decision(Action.RELAUNCH, fault);
        }
        stage = STAGE_REBUILD;
        rebuildCount++;
        return new Decision(Action.REBUILD, fault);
    }

    public synchronized int stage() { return stage; }
    public synchronized int relaunchCount() { return relaunchCount; }
    public synchronized int rebuildCount() { return rebuildCount; }
    public synchronized int hijackInterceptCount() { return hijackInterceptCount; }
    public synchronized String lastReason() { return lastReason; }
}
