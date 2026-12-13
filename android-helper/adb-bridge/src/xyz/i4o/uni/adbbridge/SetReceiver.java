package xyz.i4o.uni.adbbridge;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

public final class SetReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(final Context context, Intent intent) {
        final boolean enabled = intent != null && intent.getBooleanExtra("enabled", true);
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
