package xyz.i4o.uni.adbbridge;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

/** Compatibility entry: wake the service instead of doing the long work here. */
public final class SetReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(final Context context, Intent intent) {
        final boolean enabled = intent != null && intent.getBooleanExtra("enabled", true);
        BridgeController.heartbeat(context, enabled ? "插件已启动" : "插件正在关闭无线 ADB");
        try {
            Intent service = new Intent(context, AdbBridgeService.class);
            service.putExtra(AdbBridgeService.EXTRA_ENABLED, enabled);
            context.startService(service);
            return;
        } catch (RuntimeException ignored) {
        }
        final PendingResult result = goAsync();
        new Thread(new Runnable() {
            @Override public void run() {
                try {
                    BridgeController.setSavedEnabled(context, enabled);
                    BridgeController.apply(context, enabled);
                } finally {
                    result.finish();
                }
            }
        }, "uni-adb-set").start();
    }
}
