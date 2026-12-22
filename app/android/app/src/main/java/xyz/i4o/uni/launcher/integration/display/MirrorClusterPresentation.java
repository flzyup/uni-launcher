package xyz.i4o.uni.launcher.integration.display;

import android.app.Presentation;
import android.content.Context;
import android.os.Bundle;
import android.view.Display;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import android.view.WindowManager;

/** Paints the desktop-mirror virtual display onto the HDMI cluster panel. */
final class MirrorClusterPresentation extends Presentation {
    private SurfaceView view;

    MirrorClusterPresentation(Context outer, Display display) {
        super(outer, display);
    }

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        if (getWindow() != null) {
            getWindow().addFlags(WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
                    | WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL
                    | WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED);
            WindowManager.LayoutParams attrs = getWindow().getAttributes();
            attrs.width = WindowManager.LayoutParams.MATCH_PARENT;
            attrs.height = WindowManager.LayoutParams.MATCH_PARENT;
            getWindow().setAttributes(attrs);
        }
        view = new SurfaceView(getContext());
        view.getHolder().addCallback(new SurfaceHolder.Callback() {
            @Override
            public void surfaceCreated(SurfaceHolder holder) {
                UniVirtualDisplayService.bindMirrorSurface(holder.getSurface());
            }

            @Override
            public void surfaceChanged(SurfaceHolder holder, int format, int width, int height) {
                UniVirtualDisplayService.bindMirrorSurface(holder.getSurface());
            }

            @Override
            public void surfaceDestroyed(SurfaceHolder holder) {
                UniVirtualDisplayService.bindMirrorSurface(null);
            }
        });
        setContentView(view);
    }

    @Override
    protected void onStop() {
        UniVirtualDisplayService.bindMirrorSurface(null);
        super.onStop();
    }
}
