package xyz.i4o.uni.launcher.core;

/**
 * 按键增强动作定义与校验（纯 Java，无 Android 依赖，可 JVM 单测）。
 */
public final class KeyActionPolicy {
    public static final String ACTION_NONE = "none";
    public static final String ACTION_HOME = "home";
    public static final String ACTION_RECENTS = "recents";
    public static final String ACTION_CAMERA_360 = "camera360";
    public static final String ACTION_VOICE_ASSIST = "voice";
    public static final String ACTION_CLOSE_WINDOWS = "close_windows";
    public static final String ACTION_OPEN_WINDOWS = "open_windows";
    public static final String ACTION_TOGGLE_HOTSPOT = "toggle_hotspot";
    public static final String ACTION_DRIVE_MODE = "drive_mode";
    public static final String ACTION_AMBIENT_TOGGLE = "ambient_toggle";
    public static final String ACTION_LAUNCH_APP = "launch_app";

    public static final String SLOT_VOICE_CLICK = "voiceClick";
    public static final String SLOT_VOICE_DOUBLE = "voiceDouble";
    public static final String SLOT_VOICE_LONG = "voiceLong";
    public static final String SLOT_CUSTOM_CLICK = "customClick";
    public static final String SLOT_CUSTOM_DOUBLE = "customDouble";
    public static final String SLOT_CUSTOM_LONG = "customLong";

    public static final String[] ALL_ACTIONS = {
        ACTION_NONE, ACTION_HOME, ACTION_RECENTS, ACTION_CAMERA_360, ACTION_VOICE_ASSIST,
        ACTION_CLOSE_WINDOWS, ACTION_OPEN_WINDOWS, ACTION_TOGGLE_HOTSPOT,
        ACTION_DRIVE_MODE, ACTION_AMBIENT_TOGGLE, ACTION_LAUNCH_APP
    };

    public static final String[] ALL_SLOTS = {
        SLOT_VOICE_CLICK, SLOT_VOICE_DOUBLE, SLOT_VOICE_LONG,
        SLOT_CUSTOM_CLICK, SLOT_CUSTOM_DOUBLE, SLOT_CUSTOM_LONG
    };

    private KeyActionPolicy() {}

    public static boolean validAction(String action) {
        if (action == null) return false;
        for (String a : ALL_ACTIONS) {
            if (a.equals(action)) return true;
        }
        return false;
    }

    public static boolean validSlot(String slot) {
        if (slot == null) return false;
        for (String s : ALL_SLOTS) {
            if (s.equals(slot)) return true;
        }
        return false;
    }

    public static String normalizeAction(String raw) {
        return validAction(raw) ? raw : ACTION_NONE;
    }

    public static String labelOf(String action) {
        if (action == null) return "放行原厂";
        switch (action) {
            case ACTION_HOME: return "返回桌面";
            case ACTION_RECENTS: return "打开最近任务";
            case ACTION_CAMERA_360: return "打开 360 环影";
            case ACTION_VOICE_ASSIST: return "唤起车机语音";
            case ACTION_CLOSE_WINDOWS: return "一键关窗";
            case ACTION_OPEN_WINDOWS: return "一键通风";
            case ACTION_TOGGLE_HOTSPOT: return "开关车机热点";
            case ACTION_DRIVE_MODE: return "切换驾驶模式";
            case ACTION_AMBIENT_TOGGLE: return "开关氛围灯";
            case ACTION_LAUNCH_APP: return "打开指定应用";
            default: return "放行原厂";
        }
    }
}
