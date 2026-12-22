package xyz.i4o.uni.adbbridge;

import android.app.Activity;
import android.content.Intent;
import android.os.Bundle;

/**
 * Transparent trampoline used when {@code startService} cannot wake a
 * never-launched plugin. Starting this activity is the same class of wake-up
 * as opening unified-adb, then the service does the actual port switch.
 */
public final class EnableActivity extends Activity {
    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        final boolean enabled = getIntent() == null
                || getIntent().getBooleanExtra(AdbBridgeService.EXTRA_ENABLED, true);
        BridgeController.heartbeat(this, enabled ? "插件已启动" : "插件正在关闭无线 ADB");
        try {
            Intent service = new Intent(this, AdbBridgeService.class);
            service.putExtra(AdbBridgeService.EXTRA_ENABLED, enabled);
            startService(service);
            finish();
        } catch (RuntimeException startFailed) {
            new Thread(new Runnable() {
                @Override public void run() {
                    try {
                        BridgeController.setSavedEnabled(EnableActivity.this, enabled);
                        BridgeController.apply(EnableActivity.this, enabled);
                    } finally {
                        runOnUiThread(new Runnable() {
                            @Override public void run() { finish(); }
                        });
                    }
                }
            }, "uni-adb-activity").start();
        }
    }
}
