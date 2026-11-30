package xyz.i4o.uni.launcher.core;

/**
 * 方控单/双/长按手势合成器（纯 Java，无 Android 依赖，可 JVM 单测）。
 *
 * <p>车机系统不发双击事件（把双击当两次单击发），因此：
 * <ul>
 *   <li>当双击槽位未配置动作时（{@code hasDoubleAction == false}），单击<b>零延迟</b>立刻触发；</li>
 *   <li>当双击槽位已配置动作时，第一次单击进入待定，{@link #DOUBLE_WINDOW_MS} 内再来一次合成 {@link Gesture#DOUBLE}，超时则结算 {@link Gesture#CLICK}；</li>
 *   <li>长按直接输出 {@link Gesture#LONG} 并清除任何未结算单击。</li>
 * </ul>
 */
public final class OemKeyGesture {
    public static final long DOUBLE_WINDOW_MS = 350L;

    public enum Gesture { CLICK, DOUBLE, LONG }

    public enum Outcome {
        NONE,
        FIRE_CLICK,
        WAIT_DOUBLE,
        FIRE_DOUBLE,
        FIRE_LONG
    }

    private final long windowMs;
    private boolean pendingClick;
    private long pendingAtMs;

    public OemKeyGesture() {
        this(DOUBLE_WINDOW_MS);
    }

    public OemKeyGesture(long windowMs) {
        this.windowMs = Math.max(50L, windowMs);
    }

    public synchronized boolean hasPendingClick() {
        return pendingClick;
    }

    public synchronized void reset() {
        pendingClick = false;
        pendingAtMs = 0L;
    }

    public synchronized Outcome onEvent(OemKeyProtocol.Press press, long nowMs, boolean hasDoubleAction) {
        if (press == OemKeyProtocol.Press.LONG) {
            pendingClick = false;
            return Outcome.FIRE_LONG;
        }
        if (!hasDoubleAction) {
            pendingClick = false;
            return Outcome.FIRE_CLICK;
        }
        if (pendingClick && nowMs >= pendingAtMs && (nowMs - pendingAtMs) <= windowMs) {
            pendingClick = false;
            return Outcome.FIRE_DOUBLE;
        }
        pendingClick = true;
        pendingAtMs = nowMs;
        return Outcome.WAIT_DOUBLE;
    }

    /** 双击窗口超时回调：若仍处于待定则返回 true（应结算单击）。 */
    public synchronized boolean onDoubleTimeout(long nowMs) {
        if (!pendingClick) return false;
        if (nowMs - pendingAtMs < windowMs) return false;
        pendingClick = false;
        return true;
    }
}
