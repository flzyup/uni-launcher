package xyz.i4o.uni.adbbridge;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

/**
 * BOOT_COMPLETED is allowed to run work here. Android 9 blocks background
 * {@code startService}, so boot still applies unified-adb's enable path
 * directly instead of hopping through the service.
 */
public final class BootReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(final Context context, Intent intent) {
        if (intent == null || !Intent.ACTION_BOOT_COMPLETED.equals(intent.getAction())) return;
        if (!BridgeController.isSavedEnabled(context)) return;
        final PendingResult result = goAsync();
        new Thread(new Runnable() {
            @Override public void run() {
                try {
                    BridgeController.heartbeat(context, "开机正在开启无线 ADB");
                    BridgeController.apply(context, true);
                } finally {
                    result.finish();
                }
            }
        }, "uni-adb-boot").start();
    }
}
