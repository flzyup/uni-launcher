package xyz.i4o.uni.launcher.integration;

import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import java.util.HashMap;
import java.util.Map;
import org.json.JSONObject;
import xyz.i4o.uni.launcher.GlobalDockService;
import xyz.i4o.uni.launcher.LauncherRuntime;
import xyz.i4o.uni.launcher.MainActivity;
import xyz.i4o.uni.launcher.core.KeyActionPolicy;
import xyz.i4o.uni.launcher.core.OemKeyGesture;
import xyz.i4o.uni.launcher.core.OemKeyProtocol;
import xyz.i4o.uni.launcher.log.LogTags;
import xyz.i4o.uni.launcher.log.UniLog;

/**
 * 方控按键增强运行时：维护语音键与自定义键的单/双/长按映射、手势合成与动作执行。
 *
 * <p>原则：任何未配置动作的槽位（{@link KeyActionPolicy#ACTION_NONE}）返回 {@code false}，
 * 由广播接收器放行给车机原厂语音/系统逻辑，绝不误吞广播。
 */
public final class OemKeyRuntime {
    private static final String PREF_PREFIX = "keyEnh_";
    private static final String PREF_ENABLED = "keyEnhEnabled";

    private static final Handler main = new Handler(Looper.getMainLooper());
    private static final OemKeyGesture voiceGesture = new OemKeyGesture();
    private static final OemKeyGesture customGesture = new OemKeyGesture();

    private static volatile String lastKeyText = "暂无按键记录";
    private static volatile String lastResultText = "";
    private static volatile int receivedCount;
    private static volatile int handledCount;
    private static volatile boolean dynamicRegistered;
    private static String lastEventSig = "";
    private static long lastEventAtMs = 0L;

    private static Runnable pendingVoiceTimeout;
    private static Runnable pendingCustomTimeout;

    private OemKeyRuntime() {}

    /** 在进程级动态注册方控广播，确保 Android 8/9+ 下隐式方控广播始终可收到。 */
    public static synchronized void ensureDynamicRegistered(Context context) {
        if (dynamicRegistered || context == null) return;
        try {
            context.getApplicationContext().registerReceiver(
                    new OemKeyReceiver("dynamic"), OemKeyReceiver.createIntentFilter());
            dynamicRegistered = true;
            UniLog.i(LogTags.APP, "按键增强动态广播已注册");
        } catch (Throwable e) {
            UniLog.w(LogTags.APP, "按键增强动态广播注册失败", e);
        }
    }

    public static boolean enabled(SharedPreferences prefs) {
        return prefs != null && prefs.getBoolean(PREF_ENABLED, true);
    }

    public static void setEnabled(SharedPreferences prefs, boolean on) {
        if (prefs == null) return;
        prefs.edit().putBoolean(PREF_ENABLED, on).apply();
    }

    public static String actionFor(SharedPreferences prefs, String slot) {
        if (prefs == null || !KeyActionPolicy.validSlot(slot)) return KeyActionPolicy.ACTION_NONE;
        return KeyActionPolicy.normalizeAction(prefs.getString(PREF_PREFIX + slot, KeyActionPolicy.ACTION_NONE));
    }

    public static String targetFor(SharedPreferences prefs, String slot) {
        if (prefs == null || !KeyActionPolicy.validSlot(slot)) return "";
        return prefs.getString(PREF_PREFIX + slot + "_target", "");
    }

    public static void setMapping(SharedPreferences prefs, String slot, String action, String target) {
        if (prefs == null || !KeyActionPolicy.validSlot(slot)) return;
        String normalized = KeyActionPolicy.normalizeAction(action);
        prefs.edit()
                .putString(PREF_PREFIX + slot, normalized)
                .putString(PREF_PREFIX + slot + "_target", target == null ? "" : target.trim())
                .apply();
    }

    /** 处理来自广播接收器的按键事件；返回 true 表示本桌面已消费（接收器可 abortBroadcast）。 */
    public static boolean dispatch(Context context, OemKeyProtocol.OemKeyEvent event, String path) {
        if (context == null || event == null) return false;
        long now = SystemClock.uptimeMillis();
        String sig = event.sourceAction + "|" + event.keyCode + "|" + event.press.name();
        synchronized (OemKeyRuntime.class) {
            if (sig.equals(lastEventSig) && now - lastEventAtMs < 40L) {
                return false;
            }
            lastEventSig = sig;
            lastEventAtMs = now;
        }
        Context app = context.getApplicationContext();
        SharedPreferences prefs = app.getSharedPreferences("launcher", Context.MODE_PRIVATE);
        receivedCount++;
        lastKeyText = OemKeyProtocol.describe(event) + " [" + path + "]";
        UniLog.i(LogTags.APP, "收到方控按键广播",
                "action", event.sourceAction, "keyCode", event.keyCode,
                "press", event.press.name(), "path", path);

        if (!enabled(prefs)) return false;

        final boolean isVoice = OemKeyProtocol.isVoiceKey(event.keyCode)
                || OemKeyProtocol.ACTION_VOICE.equals(event.sourceAction);
        final boolean isCustom = !isVoice && OemKeyProtocol.isCustomKeyAction(event.sourceAction);
        if (!isVoice && !isCustom) return false;

        final String clickSlot = isVoice ? KeyActionPolicy.SLOT_VOICE_CLICK : KeyActionPolicy.SLOT_CUSTOM_CLICK;
        final String doubleSlot = isVoice ? KeyActionPolicy.SLOT_VOICE_DOUBLE : KeyActionPolicy.SLOT_CUSTOM_DOUBLE;
        final String longSlot = isVoice ? KeyActionPolicy.SLOT_VOICE_LONG : KeyActionPolicy.SLOT_CUSTOM_LONG;

        String clickAct = actionFor(prefs, clickSlot);
        String doubleAct = actionFor(prefs, doubleSlot);
        String longAct = actionFor(prefs, longSlot);

        // 长按：未配动作直接放行原厂
        if (event.press == OemKeyProtocol.Press.LONG) {
            if (KeyActionPolicy.ACTION_NONE.equals(longAct)) {
                lastResultText = "未配置长按动作（放行原厂）";
                return false;
            }
            (isVoice ? voiceGesture : customGesture).reset();
            cancelPendingTimeout(isVoice);
            executeSlot(app, prefs, longSlot, longAct, targetFor(prefs, longSlot), "long");
            return true;
        }

        // 单击：单击与双击都没配时直接放行原厂
        boolean hasDouble = !KeyActionPolicy.ACTION_NONE.equals(doubleAct);
        boolean hasClick = !KeyActionPolicy.ACTION_NONE.equals(clickAct);
        if (!hasClick && !hasDouble) {
            lastResultText = "未配置动作（放行原厂）";
            return false;
        }

        OemKeyGesture gesture = isVoice ? voiceGesture : customGesture;
        OemKeyGesture.Outcome outcome = gesture.onEvent(event.press, now, hasDouble);
        if (outcome == OemKeyGesture.Outcome.FIRE_CLICK) {
            executeSlot(app, prefs, clickSlot, clickAct, targetFor(prefs, clickSlot), "click");
            return true;
        }
        if (outcome == OemKeyGesture.Outcome.FIRE_DOUBLE) {
            cancelPendingTimeout(isVoice);
            executeSlot(app, prefs, doubleSlot, doubleAct, targetFor(prefs, doubleSlot), "double");
            return true;
        }
        if (outcome == OemKeyGesture.Outcome.WAIT_DOUBLE) {
            cancelPendingTimeout(isVoice);
            Runnable timeoutRun = () -> {
                if (gesture.onDoubleTimeout(SystemClock.uptimeMillis())) {
                    if (hasClick) {
                        executeSlot(app, prefs, clickSlot, clickAct, targetFor(prefs, clickSlot), "click-settled");
                    } else if (isVoice) {
                        // 仅配了双击、未配单击：超时后放行唤起原车语音助手
                        launchOemVoiceAssistant(app);
                        lastResultText = "超时结算 → 唤起车机语音";
                    }
                }
            };
            if (isVoice) pendingVoiceTimeout = timeoutRun; else pendingCustomTimeout = timeoutRun;
            main.postDelayed(timeoutRun, OemKeyGesture.DOUBLE_WINDOW_MS + 10L);
            return true;
        }
        return false;
    }

    /** 设置页手动自测：模拟一次指定槽位的按键动作。 */
    public static boolean simulate(Context context, String slot) {
        if (context == null || !KeyActionPolicy.validSlot(slot)) return false;
        Context app = context.getApplicationContext();
        SharedPreferences prefs = app.getSharedPreferences("launcher", Context.MODE_PRIVATE);
        String action = actionFor(prefs, slot);
        String target = targetFor(prefs, slot);
        lastKeyText = "自测 · " + slot;
        if (KeyActionPolicy.ACTION_NONE.equals(action)) {
            lastResultText = "未配置动作（放行原厂）";
            return true;
        }
        executeSlot(app, prefs, slot, action, target, "self-test");
        return true;
    }

    private static void cancelPendingTimeout(boolean isVoice) {
        Runnable old = isVoice ? pendingVoiceTimeout : pendingCustomTimeout;
        if (old != null) main.removeCallbacks(old);
        if (isVoice) pendingVoiceTimeout = null; else pendingCustomTimeout = null;
    }

    private static void executeSlot(
            Context app,
            SharedPreferences prefs,
            String slot,
            String action,
            String target,
            String via) {
        handledCount++;
        lastResultText = KeyActionPolicy.labelOf(action) + "（" + via + "）";
        UniLog.event(LogTags.APP, "按键增强触发", "slot", slot, "action", action, "target", target, "via", via);
        main.post(() -> performAction(app, action, target));
    }

    private static void performAction(Context app, String action, String target) {
        try {
            LauncherRuntime rt = LauncherRuntime.get(app);
            switch (action) {
                case KeyActionPolicy.ACTION_HOME:
                    MainActivity.requestHomeFirst("key-enh");
                    break;
                case KeyActionPolicy.ACTION_RECENTS:
                    MainActivity.requestRecents("key-enh");
                    break;
                case KeyActionPolicy.ACTION_CAMERA_360:
                    rt.handle(new JSONObject().put("action", "open-official").put("value", "camera"));
                    break;
                case KeyActionPolicy.ACTION_VOICE_ASSIST:
                    launchOemVoiceAssistant(app);
                    break;
                case KeyActionPolicy.ACTION_CLOSE_WINDOWS:
                    rt.handle(new JSONObject().put("action", "window-close-all"));
                    break;
                case KeyActionPolicy.ACTION_OPEN_WINDOWS:
                    rt.handle(new JSONObject().put("action", "window-vent-all"));
                    break;
                case KeyActionPolicy.ACTION_TOGGLE_HOTSPOT:
                    rt.handle(new JSONObject().put("action", "hotspot-toggle"));
                    break;
                case KeyActionPolicy.ACTION_DRIVE_MODE:
                    String mode = (target == null || target.isEmpty()) ? "COMFORT" : target;
                    rt.handle(new JSONObject().put("action", "drive-mode").put("value", mode));
                    break;
                case KeyActionPolicy.ACTION_AMBIENT_TOGGLE:
                    rt.handle(new JSONObject().put("action", "ambient-toggle"));
                    break;
                case KeyActionPolicy.ACTION_LAUNCH_APP:
                    if (target != null && !target.isEmpty()) {
                        rt.handle(new JSONObject().put("action", "launch-app").put("value", target));
                    }
                    break;
                default:
                    break;
            }
            rt.publish();
        } catch (Throwable e) {
            UniLog.w(LogTags.APP, "按键增强执行失败", e, "action", action);
        }
    }

    private static void launchOemVoiceAssistant(Context app) {
        try {
            Intent voice = new Intent(OemKeyProtocol.ACTION_VOICE_LAUNCH);
            app.sendOrderedBroadcast(voice, OemKeyProtocol.PERMISSION_VOICE_LAUNCH);
        } catch (Throwable e) {
            UniLog.w(LogTags.APP, "唤起车机语音助手失败", e);
        }
    }

    public static JSONObject snapshot(SharedPreferences prefs) {
        JSONObject out = new JSONObject();
        try {
            JSONObject slots = new JSONObject();
            JSONObject targets = new JSONObject();
            for (String slot : KeyActionPolicy.ALL_SLOTS) {
                slots.put(slot, actionFor(prefs, slot));
                targets.put(slot, targetFor(prefs, slot));
            }
            out.put("enabled", enabled(prefs))
                .put("slots", slots)
                .put("targets", targets)
                .put("lastKey", lastKeyText)
                .put("lastResult", lastResultText)
                .put("received", receivedCount)
                .put("handled", handledCount);
        } catch (Exception ignored) {}
        return out;
    }
}
