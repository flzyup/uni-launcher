package xyz.i4o.uni.launcher.integration;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.view.KeyEvent;
import xyz.i4o.uni.launcher.core.OemKeyProtocol;
import xyz.i4o.uni.launcher.log.LogTags;
import xyz.i4o.uni.launcher.log.UniLog;

/**
 * 全局方控按键广播接收器（静态 Manifest + 进程级动态注册双通道）：
 * 桌面不在前台时也可截获方向盘语音键/自定义键，兼顾 Android 8/9+ 隐式广播限制。
 *
 * <p>上一曲/下一曲等标准媒体键一律不拦，放行给媒体会话与方控桥。
 */
public final class OemKeyReceiver extends BroadcastReceiver {
    private final String path;

    public OemKeyReceiver() {
        this("manifest");
    }

    public OemKeyReceiver(String path) {
        this.path = path == null || path.isEmpty() ? "manifest" : path;
    }

    public static IntentFilter createIntentFilter() {
        IntentFilter filter = new IntentFilter();
        filter.setPriority(IntentFilter.SYSTEM_HIGH_PRIORITY);
        filter.addAction(OemKeyProtocol.ACTION_MEDIA_BUTTON);
        filter.addAction(OemKeyProtocol.ACTION_VOICE);
        filter.addAction(OemKeyProtocol.ACTION_CUSTOM);
        filter.addAction(OemKeyProtocol.ACTION_SRC);
        filter.addAction(OemKeyProtocol.ACTION_CALL);
        filter.addAction(OemKeyProtocol.ACTION_MULTI);
        return filter;
    }

    @Override
    public void onReceive(Context context, Intent intent) {
        if (context == null || intent == null) return;
        String action = intent.getAction();
        if (action == null) return;

        OemKeyProtocol.OemKeyEvent event = parse(intent, action);
        if (event == null) return;

        boolean handled = OemKeyRuntime.dispatch(context, event, path);
        if (!handled) return;

        try {
            if (isOrderedBroadcast()) abortBroadcast();
        } catch (Throwable ignored) {}
        UniLog.i(LogTags.APP, "方控广播已由按键增强处理",
                "action", action, "path", path, "keyCode", event.keyCode, "press", event.press.name());
    }

    private static OemKeyProtocol.OemKeyEvent parse(Intent intent, String action) {
        if (OemKeyProtocol.ACTION_MEDIA_BUTTON.equals(action)) {
            KeyEvent keyEvent = intent.getParcelableExtra(OemKeyProtocol.EXTRA_KEY_EVENT);
            if (keyEvent == null) return null;
            if (!OemKeyProtocol.isVoiceKey(keyEvent.getKeyCode())) return null;
            if (keyEvent.getAction() != KeyEvent.ACTION_UP) return null;
            return new OemKeyProtocol.OemKeyEvent(
                    keyEvent.getKeyCode(), OemKeyProtocol.Press.CLICK, action);
        }
        if (!OemKeyProtocol.isOemAction(action)) return null;
        int keyCode = intent.getIntExtra(OemKeyProtocol.EXTRA_KEY_TYPE, 0);
        int actionType = intent.getIntExtra(OemKeyProtocol.EXTRA_KEY_ACTION, 0);
        return OemKeyProtocol.parse(action, keyCode, actionType);
    }
}
