package xyz.i4o.uni.launcher.core;

import org.json.JSONObject;

/**
 * 智能自动任务规则数据模型（纯 Java，无 Android 依赖，可 JVM 单测）。
 */
public final class AutomationRule {
    // ---------------------------------------------------------------- 触发条件
    public static final String COND_BOOT = "boot";
    public static final String COND_ENTER_HOME = "enter_home";
    public static final String COND_TEMP_LT = "temp_lt";
    public static final String COND_TEMP_GT = "temp_gt";
    public static final String COND_AQI_GT = "aqi_gt";
    public static final String COND_AQI_LT = "aqi_lt";
    public static final String COND_PM25_GT = "pm25_gt";
    public static final String COND_SPEED_GT = "speed_gt";
    public static final String COND_NIGHT_ON = "night_on";
    public static final String COND_DAY_ON = "day_on";
    public static final String COND_IGNITION_OFF = "ignition_off";
    public static final String COND_LOCK_CAR = "lock_car";

    // ---------------------------------------------------------------- 执行动作
    public static final String ACTION_LAUNCH_APP = "launch_app";
    public static final String ACTION_HOTSPOT_ON = "hotspot_on";
    public static final String ACTION_HOTSPOT_OFF = "hotspot_off";
    public static final String ACTION_SEAT_HEAT_DRIVER = "seat_heat_driver";
    public static final String ACTION_SEAT_HEAT_PASSENGER = "seat_heat_passenger";
    public static final String ACTION_SEAT_VENT_DRIVER = "seat_vent_driver";
    public static final String ACTION_CIRC_INNER = "circ_inner";
    public static final String ACTION_CIRC_OUTER = "circ_outer";
    public static final String ACTION_AC_ON = "ac_on";
    public static final String ACTION_AUTO_AC_ON = "auto_ac_on";
    public static final String ACTION_AMBIENT_ON = "ambient_on";
    public static final String ACTION_AMBIENT_OFF = "ambient_off";
    public static final String ACTION_CLOSE_WINDOWS = "close_windows";
    public static final String ACTION_DRIVE_MODE = "drive_mode";

    public static final String[] ALL_CONDITIONS = {
        COND_BOOT, COND_ENTER_HOME, COND_TEMP_LT, COND_TEMP_GT,
        COND_AQI_GT, COND_AQI_LT, COND_PM25_GT, COND_SPEED_GT,
        COND_NIGHT_ON, COND_DAY_ON, COND_IGNITION_OFF, COND_LOCK_CAR
    };

    public static final String[] ALL_ACTIONS = {
        ACTION_LAUNCH_APP, ACTION_HOTSPOT_ON, ACTION_HOTSPOT_OFF,
        ACTION_SEAT_HEAT_DRIVER, ACTION_SEAT_HEAT_PASSENGER, ACTION_SEAT_VENT_DRIVER,
        ACTION_CIRC_INNER, ACTION_CIRC_OUTER, ACTION_AC_ON, ACTION_AUTO_AC_ON,
        ACTION_AMBIENT_ON, ACTION_AMBIENT_OFF, ACTION_CLOSE_WINDOWS, ACTION_DRIVE_MODE
    };

    public final String id;
    public final String name;
    public final boolean enabled;
    public final String condition;
    public final double threshold;
    public final String action;
    public final String target;
    public final int delaySeconds;
    public final int cooldownSeconds;

    public AutomationRule(
            String id,
            String name,
            boolean enabled,
            String condition,
            double threshold,
            String action,
            String target,
            int delaySeconds,
            int cooldownSeconds) {
        this.id = id == null ? "" : id.trim();
        this.name = name == null ? "" : name.trim();
        this.enabled = enabled;
        this.condition = condition == null ? "" : condition.trim();
        this.threshold = threshold;
        this.action = action == null ? "" : action.trim();
        this.target = target == null ? "" : target.trim();
        this.delaySeconds = Math.max(0, Math.min(30, delaySeconds));
        this.cooldownSeconds = Math.max(0, Math.min(3600, cooldownSeconds));
    }

    public static boolean isStartupCondition(String condition) {
        return COND_BOOT.equals(condition) || COND_ENTER_HOME.equals(condition);
    }

    public static boolean validCondition(String c) {
        if (c == null) return false;
        for (String item : ALL_CONDITIONS) if (item.equals(c)) return true;
        return false;
    }

    public static boolean validAction(String a) {
        if (a == null) return false;
        for (String item : ALL_ACTIONS) if (item.equals(a)) return true;
        return false;
    }

    public boolean isValid() {
        return !id.isEmpty() && validCondition(condition) && validAction(action);
    }

    public AutomationRule withEnabled(boolean next) {
        return new AutomationRule(id, name, next, condition, threshold, action, target, delaySeconds, cooldownSeconds);
    }

    public JSONObject toJson() {
        JSONObject j = new JSONObject();
        try {
            j.put("id", id)
                .put("name", name)
                .put("enabled", enabled)
                .put("condition", condition)
                .put("threshold", threshold)
                .put("action", action)
                .put("target", target)
                .put("delaySeconds", delaySeconds)
                .put("cooldownSeconds", cooldownSeconds);
        } catch (Exception ignored) {}
        return j;
    }

    public static AutomationRule fromJson(JSONObject j) {
        if (j == null) return null;
        AutomationRule r = new AutomationRule(
                j.optString("id", ""),
                j.optString("name", ""),
                j.optBoolean("enabled", true),
                j.optString("condition", ""),
                j.optDouble("threshold", 0),
                j.optString("action", ""),
                j.optString("target", ""),
                j.optInt("delaySeconds", 0),
                j.optInt("cooldownSeconds", 60));
        return r.isValid() ? r : null;
    }
}
