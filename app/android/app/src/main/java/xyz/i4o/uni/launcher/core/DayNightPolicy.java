package xyz.i4o.uni.launcher.core;

/**
 * 真实日夜模式联动纯逻辑（无 Android 依赖，可 JVM 单测）。
 *
 * <p>支持四种判定策略：
 * <ul>
 *   <li>{@link #STRATEGY_SYSTEM}：仅跟随 Android 系统 UI 夜间态（保持 UNI 既有行为）；</li>
 *   <li>{@link #STRATEGY_SENSOR}：优先车机大灯/光感（AdaptAPI {@code IDayNightMode}），读不到回落系统；</li>
 *   <li>{@link #STRATEGY_AMAP}：优先高德广播（{@code KEY_TYPE=10019}，37 白天 / 38 黑夜），回落光感与系统；</li>
 *   <li>{@link #STRATEGY_SCHEDULE}：按自定义昼夜起始分钟数切换（默认 06:30–18:30 为白天）。</li>
 * </ul>
 */
public final class DayNightPolicy {
    public static final String STRATEGY_SYSTEM = "system";
    public static final String STRATEGY_SENSOR = "sensor";
    public static final String STRATEGY_AMAP = "amap";
    public static final String STRATEGY_SCHEDULE = "schedule";

    public static final int DEFAULT_DAY_START_MIN = 6 * 60 + 30;    // 06:30
    public static final int DEFAULT_NIGHT_START_MIN = 18 * 60 + 30; // 18:30

    /** 高德车机版广播协议常量（与高德 9.5 实车协议一致）。 */
    public static final String AMAP_ACTION_SEND = "AUTONAVI_STANDARD_BROADCAST_SEND";
    public static final String AMAP_ACTION_RECV = "AUTONAVI_STANDARD_BROADCAST_RECV";
    public static final String AMAP_RECEIVER = "com.autonavi.amapauto.adapter.internal.AmapAutoBroadcastReceiver";
    public static final String AMAP_KEY_TYPE = "KEY_TYPE";
    public static final String AMAP_EXTRA_STATE = "EXTRA_STATE";
    public static final String AMAP_EXTRA_DAY_NIGHT_MODE = "EXTRA_DAY_NIGHT_MODE";
    public static final int AMAP_KEY_AUTO_STATUS = 10019;
    public static final int AMAP_KEY_SET_DAY_NIGHT = 10048;
    public static final int AMAP_KEY_QUERY_DAY_NIGHT = 13030;
    public static final int AMAP_STATE_DAY = 37;
    public static final int AMAP_STATE_NIGHT = 38;
    public static final int AMAP_MODE_AUTO = 0;
    public static final int AMAP_MODE_DAY = 1;
    public static final int AMAP_MODE_NIGHT = 2;

    /** AdaptAPI IDayNightMode.getDayNight() 显示态：1 白天 / 2 夜间。 */
    public static final int DISPLAY_DAY = 1;
    public static final int DISPLAY_NIGHT = 2;

    private DayNightPolicy() {}

    public static String normalizeStrategy(String raw) {
        if (STRATEGY_SENSOR.equals(raw) || STRATEGY_AMAP.equals(raw) || STRATEGY_SCHEDULE.equals(raw)) {
            return raw;
        }
        return STRATEGY_SYSTEM;
    }

    public static int clampMinute(int minuteOfDay, int fallback) {
        if (minuteOfDay < 0 || minuteOfDay >= 24 * 60) return fallback;
        return minuteOfDay;
    }

    public static int minuteOfDay(int hour, int minute) {
        return Math.max(0, Math.min(23, hour)) * 60 + Math.max(0, Math.min(59, minute));
    }

    /** AdaptAPI getDayNight() 返回值转明暗：1=白天，2=夜间，其它（如 0）=未知。 */
    public static Boolean nightFromDisplay(int displayValue) {
        if (displayValue == DISPLAY_DAY) return Boolean.FALSE;
        if (displayValue == DISPLAY_NIGHT) return Boolean.TRUE;
        return null;
    }

    /** 高德 KEY_TYPE=10019 EXTRA_STATE 转明暗：37=白天，38=夜间，其它=非日夜事件。 */
    public static Boolean nightFromAmapState(int extraState) {
        if (extraState == AMAP_STATE_DAY) return Boolean.FALSE;
        if (extraState == AMAP_STATE_NIGHT) return Boolean.TRUE;
        return null;
    }

    /** 桌面明暗转高德 10048 EXTRA_DAY_NIGHT_MODE。 */
    public static int amapModeForNight(boolean night) {
        return night ? AMAP_MODE_NIGHT : AMAP_MODE_DAY;
    }

    /** 按时段判断当前是否为夜间（支持日间起点早于或晚于夜间起点两种配置）。 */
    public static boolean isNightBySchedule(int minuteOfDay, int dayStartMin, int nightStartMin) {
        int m = clampMinute(minuteOfDay, 0);
        int day = clampMinute(dayStartMin, DEFAULT_DAY_START_MIN);
        int night = clampMinute(nightStartMin, DEFAULT_NIGHT_START_MIN);
        if (day == night) return false;
        if (day < night) {
            return m < day || m >= night;
        }
        // 跨午夜的非常规配置：night..day 为夜间
        return m >= night && m < day;
    }

    public static final class Decision {
        public final boolean night;
        public final String activeSource;

        public Decision(boolean night, String activeSource) {
            this.night = night;
            this.activeSource = activeSource;
        }
    }

    /** 综合各通道输出最终夜间态及命中来源（供主线程无锁判定与诊断快照共用）。 */
    public static Decision resolve(
            String rawStrategy,
            int minuteOfDay,
            int dayStartMin,
            int nightStartMin,
            Boolean amapNight,
            Boolean sensorNight,
            boolean systemNight) {
        String strategy = normalizeStrategy(rawStrategy);
        if (STRATEGY_SCHEDULE.equals(strategy)) {
            return new Decision(isNightBySchedule(minuteOfDay, dayStartMin, nightStartMin), STRATEGY_SCHEDULE);
        }
        if (STRATEGY_AMAP.equals(strategy)) {
            if (amapNight != null) return new Decision(amapNight, STRATEGY_AMAP);
            if (sensorNight != null) return new Decision(sensorNight, STRATEGY_SENSOR);
            return new Decision(systemNight, STRATEGY_SYSTEM);
        }
        if (STRATEGY_SENSOR.equals(strategy)) {
            if (sensorNight != null) return new Decision(sensorNight, STRATEGY_SENSOR);
            return new Decision(systemNight, STRATEGY_SYSTEM);
        }
        return new Decision(systemNight, STRATEGY_SYSTEM);
    }
}
