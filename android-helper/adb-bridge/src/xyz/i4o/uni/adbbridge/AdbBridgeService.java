package xyz.i4o.uni.adbbridge;

import android.app.Service;
import android.content.Intent;
import android.os.IBinder;

/**
 * Foreground-app started service: the launcher brings this process up, then
 * wireless ADB is enabled in-process the same way unified-adb does.
 */
public final class AdbBridgeService extends Service {
    static final String EXTRA_ENABLED = "enabled";

    @Override
    public int onStartCommand(final Intent intent, int flags, final int startId) {
        final boolean enabled = intent == null || intent.getBooleanExtra(EXTRA_ENABLED, true);
        BridgeController.heartbeat(this, enabled ? "插件已启动" : "插件正在关闭无线 ADB");
        new Thread(new Runnable() {
            @Override public void run() {
                try {
                    BridgeController.setSavedEnabled(AdbBridgeService.this, enabled);
                    BridgeController.apply(AdbBridgeService.this, enabled);
                } finally {
                    stopSelf(startId);
                }
            }
        }, "uni-adb-service").start();
        return START_NOT_STICKY;
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }
}
