package xyz.i4o.uni.launcher.core;

/**
 * 领克车机方控按键广播协议（纯 Java，无 Android 依赖，可 JVM 单测）。
 *
 * <p>实车方向盘语音/自定义键通过有序广播派发（不走前台 KeyEvent），
 * 因此桌面在后台也能通过静态广播接收器捕获并根据用户配置决定执行动作或放行原厂逻辑。
 */
public final class OemKeyProtocol {
    public static final String ACTION_MEDIA_BUTTON = "android.intent.action.MEDIA_BUTTON";
    public static final String ACTION_VOICE = "ecarx.intent.action.ECARX_KEY_RVOICEASSIST_EVENT";
    public static final String ACTION_CUSTOM = "ecarx.intent.action.ECARX_KEY_CUSTOM_EVENT";
    public static final String ACTION_SRC = "ecarx.intent.action.ECARX_KEY_RSRC_EVENT";
    public static final String ACTION_CALL = "ecarx.intent.action.ECARX_KEY_RCALL_EVENT";
    public static final String ACTION_MULTI = "ecarx.intent.action.ECARX_KEY_RMULTIFUNCTION_EVENT";

    /** 唤起车机原厂语音助手的有序广播。 */
    public static final String ACTION_VOICE_LAUNCH = "ecarx.intent.action.ECARX_KEY_EVENT_RVOICE_EVENT";
    public static final String PERMISSION_VOICE_LAUNCH = "com.android.systemui.permission.PLUGIN";

    public static final String EXTRA_KEY_EVENT = "android.intent.extra.KEY_EVENT";
    public static final String EXTRA_KEY_TYPE = "ecarx.extra.ECARX_KEY_EVENT_TYPE";
    public static final String EXTRA_KEY_ACTION = "ecarx.extra.ECARX_KEY_ACTION_TYPE";

    public static final int ACTION_TYPE_CLICK = 0;
    public static final int ACTION_TYPE_LONG = 1;

    public static final int KEY_R_VOICE_ASSIST = 200231;
    public static final int KEY_R_VOICE_FRONT = 400001;
    public static final int KEY_ASSIST = 219;
    public static final int KEY_VOICE_ASSIST = 231;
    public static final int KEY_SEARCH = 84;
    public static final int KEY_VOICE_COMMAND = 112;
    public static final int KEY_VOICE_LEGACY = 108;
    public static final int KEY_ASSIST_ALT = 204;

    public static final int KEY_MEDIA_PREV = 88;
    public static final int KEY_R_MEDIA_PREV = 200088;
    public static final int KEY_MEDIA_NEXT = 87;
    public static final int KEY_R_MEDIA_NEXT = 200087;

    private static final int[] VOICE_CODES = {
        KEY_R_VOICE_ASSIST, KEY_VOICE_ASSIST, KEY_ASSIST, KEY_SEARCH,
        KEY_VOICE_LEGACY, KEY_ASSIST_ALT, KEY_VOICE_COMMAND, KEY_R_VOICE_FRONT
    };

    private static final String[] OEM_ACTIONS = {
        ACTION_VOICE, ACTION_CUSTOM, ACTION_SRC, ACTION_CALL, ACTION_MULTI
    };

    public enum Press { CLICK, LONG }

    public static final class OemKeyEvent {
        public final int keyCode;
        public final Press press;
        public final String sourceAction;

        public OemKeyEvent(int keyCode, Press press, String sourceAction) {
            this.keyCode = keyCode;
            this.press = press;
            this.sourceAction = sourceAction == null ? "" : sourceAction;
        }
    }

    private OemKeyProtocol() {}

    public static boolean isOemAction(String action) {
        if (action == null) return false;
        for (String candidate : OEM_ACTIONS) {
            if (candidate.equals(action)) return true;
        }
        return false;
    }

    public static boolean isVoiceKey(int keyCode) {
        for (int code : VOICE_CODES) {
            if (code == keyCode) return true;
        }
        return false;
    }

    public static boolean isCustomKeyAction(String action) {
        return ACTION_CUSTOM.equals(action) || ACTION_MULTI.equals(action);
    }

    public static boolean isMediaPrev(int keyCode) {
        return keyCode == KEY_MEDIA_PREV || keyCode == KEY_R_MEDIA_PREV;
    }

    public static boolean isMediaNext(int keyCode) {
        return keyCode == KEY_MEDIA_NEXT || keyCode == KEY_R_MEDIA_NEXT;
    }

    public static OemKeyEvent parse(String sourceAction, int keyCode, int actionType) {
        if (!isOemAction(sourceAction) || keyCode <= 0) return null;
        Press press = actionType == ACTION_TYPE_LONG ? Press.LONG : Press.CLICK;
        return new OemKeyEvent(keyCode, press, sourceAction);
    }

    public static String keyName(int keyCode) {
        switch (keyCode) {
            case KEY_R_VOICE_ASSIST: return "语音键(200231)";
            case KEY_R_VOICE_FRONT: return "语音键(400001)";
            case KEY_ASSIST: return "ASSIST(219)";
            case KEY_VOICE_ASSIST: return "VOICE_ASSIST(231)";
            case KEY_SEARCH: return "SEARCH(84)";
            case KEY_VOICE_LEGACY: return "VOICE(108)";
            case KEY_VOICE_COMMAND: return "VOICE_CMD(112)";
            case KEY_R_MEDIA_PREV: return "上一曲(200088)";
            case KEY_MEDIA_PREV: return "上一曲(88)";
            case KEY_R_MEDIA_NEXT: return "下一曲(200087)";
            case KEY_MEDIA_NEXT: return "下一曲(87)";
            default: return "键码(" + keyCode + ")";
        }
    }

    public static String describe(OemKeyEvent event) {
        if (event == null) return "";
        return (event.press == Press.LONG ? "长按" : "单击") + " · " + keyName(event.keyCode);
    }
}
