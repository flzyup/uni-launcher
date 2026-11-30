package xyz.i4o.uni.launcher.core;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * 智能自动任务条件引擎（纯 Java，无 Android 依赖，可 JVM 单测）。
 *
 * <p>核心语义：
 * <ul>
 *   <li>边沿触发：仅当条件从 {@code false -> true} 跃迁时触发，避免持续满足反复执行；</li>
 *   <li>缺失保护：传感器不可用（字段为 {@code null}）时返回 {@code null}，不改写上一状态、不误触；</li>
 *   <li>冷却防抖：同一规则在 {@code cooldownSeconds} 内最多触发一次；</li>
 *   <li>熄火方向校验：仅向下掉电方向触发，绝不在解锁上电向上跳变时误触。</li>
 * </ul>
 */
public final class AutomationEngine {
    public static final int IGNITION_UNKNOWN = -1;
    public static final int IGNITION_ABANDON = 0;      // 离车/锁车
    public static final int IGNITION_INACTIVE = 1;     // 已熄火
    public static final int IGNITION_CONVENIENCE = 2;  // 便捷通电
    public static final int IGNITION_ACTIVE = 3;       // 已通电
    public static final int IGNITION_DRIVING = 4;      // 行驶中

    public static final class Snapshot {
        public final Double tempC;
        public final Integer aqiIndoor;
        public final Integer pm25Indoor;
        public final Integer speedKmh;
        public final Boolean isNight;
        public final Integer ignitionState;

        public Snapshot(
                Double tempC,
                Integer aqiIndoor,
                Integer pm25Indoor,
                Integer speedKmh,
                Boolean isNight,
                Integer ignitionState) {
            this.tempC = tempC;
            this.aqiIndoor = aqiIndoor;
            this.pm25Indoor = pm25Indoor;
            this.speedKmh = speedKmh;
            this.isNight = isNight;
            this.ignitionState = ignitionState;
        }
    }

    private final Map<String, Boolean> lastMatched = new HashMap<>();
    private final Map<String, Long> lastFiredAtMs = new HashMap<>();
    private Integer lastIgnitionState;

    private static boolean isPowered(int state) {
        return state == IGNITION_ACTIVE || state == IGNITION_DRIVING;
    }

    private static boolean isOffTarget(int state) {
        return state == IGNITION_CONVENIENCE || state == IGNITION_INACTIVE || state == IGNITION_ABANDON;
    }

    private static boolean isIgnitionOffTransition(int prev, int curr) {
        return (isPowered(prev) && isOffTarget(curr))
                || (prev == IGNITION_CONVENIENCE && curr == IGNITION_INACTIVE);
    }

    public Boolean matches(AutomationRule rule, Snapshot s) {
        if (rule == null || s == null) return null;
        switch (rule.condition) {
            case AutomationRule.COND_TEMP_LT:
                return s.tempC == null ? null : (s.tempC <= rule.threshold);
            case AutomationRule.COND_TEMP_GT:
                return s.tempC == null ? null : (s.tempC >= rule.threshold);
            case AutomationRule.COND_AQI_GT:
                return s.aqiIndoor == null ? null : (s.aqiIndoor >= rule.threshold);
            case AutomationRule.COND_AQI_LT:
                return s.aqiIndoor == null ? null : (s.aqiIndoor <= rule.threshold);
            case AutomationRule.COND_PM25_GT:
                return s.pm25Indoor == null ? null : (s.pm25Indoor >= rule.threshold);
            case AutomationRule.COND_SPEED_GT:
                return s.speedKmh == null ? null : (s.speedKmh >= rule.threshold);
            case AutomationRule.COND_NIGHT_ON:
                return s.isNight;
            case AutomationRule.COND_DAY_ON:
                return s.isNight == null ? null : !s.isNight;
            case AutomationRule.COND_IGNITION_OFF:
                if (s.ignitionState == null || s.ignitionState == IGNITION_UNKNOWN) return null;
                return lastIgnitionState != null && isIgnitionOffTransition(lastIgnitionState, s.ignitionState);
            case AutomationRule.COND_LOCK_CAR:
                if (s.ignitionState == null || s.ignitionState == IGNITION_UNKNOWN) return null;
                return lastIgnitionState != null
                        && lastIgnitionState != IGNITION_ABANDON
                        && s.ignitionState == IGNITION_ABANDON;
            default:
                return null;
        }
    }

    public synchronized List<AutomationRule> evaluate(List<AutomationRule> rules, Snapshot snapshot, long nowMs) {
        List<AutomationRule> triggered = new ArrayList<>();
        if (rules != null && snapshot != null) {
            for (AutomationRule rule : rules) {
                if (rule == null || !rule.enabled || AutomationRule.isStartupCondition(rule.condition)) continue;
                Boolean matched = matches(rule, snapshot);
                if (matched == null) continue;
                Boolean prev = lastMatched.get(rule.id);
                boolean wasMatched = prev != null && prev;
                lastMatched.put(rule.id, matched);
                if (matched && !wasMatched) {
                    Long lastAt = lastFiredAtMs.get(rule.id);
                    long cooldownMs = Math.max(0L, rule.cooldownSeconds) * 1000L;
                    if (lastAt == null || (nowMs - lastAt) >= cooldownMs) {
                        lastFiredAtMs.put(rule.id, nowMs);
                        triggered.add(rule);
                    }
                }
            }
            if (snapshot.ignitionState != null && snapshot.ignitionState != IGNITION_UNKNOWN) {
                lastIgnitionState = snapshot.ignitionState;
            }
        }
        return triggered;
    }

    public synchronized void reset() {
        lastMatched.clear();
        lastFiredAtMs.clear();
        lastIgnitionState = null;
    }
}
