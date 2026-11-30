package xyz.i4o.uni.launcher.core;

/**
 * Home 键双击手势判定（纯 Java，无 Android 依赖，可 JVM 单测）。
 *
 * <ul>
 *   <li>第一次按压 → {@link Action#GO_HOME}；</li>
 *   <li>在 {@link #DOUBLE_WINDOW_MS}（350ms）内再次按压 → {@link Action#SHOW_RECENTS}，并清零；</li>
 *   <li>连按三下 = 回桌面 → 最近任务 → 回桌面，不会误判成两次双击。</li>
 * </ul>
 */
public final class HomeKeyPolicy {
    public static final long DOUBLE_WINDOW_MS = 350L;
    private static final long NO_PRESS = Long.MIN_VALUE;

    public enum Action {
        NONE,
        GO_HOME,
        SHOW_RECENTS
    }

    public static final class Detector {
        private final long windowMs;
        private long lastPressAt = NO_PRESS;

        public Detector() {
            this(DOUBLE_WINDOW_MS);
        }

        public Detector(long windowMs) {
            this.windowMs = Math.max(50L, windowMs);
        }

        public synchronized boolean pending() {
            return lastPressAt != NO_PRESS;
        }

        public synchronized void reset() {
            lastPressAt = NO_PRESS;
        }

        public synchronized Action onPress(long nowUptimeMs, boolean enabled, boolean doubleRecents) {
            if (!enabled) {
                lastPressAt = NO_PRESS;
                return Action.NONE;
            }
            boolean isDouble = doubleRecents
                    && lastPressAt != NO_PRESS
                    && nowUptimeMs >= lastPressAt
                    && (nowUptimeMs - lastPressAt) <= windowMs;
            lastPressAt = isDouble ? NO_PRESS : nowUptimeMs;
            return isDouble ? Action.SHOW_RECENTS : Action.GO_HOME;
        }
    }

    private HomeKeyPolicy() {}
}
