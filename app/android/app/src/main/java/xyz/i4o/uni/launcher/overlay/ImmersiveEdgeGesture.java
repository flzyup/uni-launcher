package xyz.i4o.uni.launcher.overlay;

import android.content.Context;
import android.content.pm.PackageManager;
import android.graphics.Color;
import android.graphics.PixelFormat;
import android.os.Build;
import android.util.DisplayMetrics;
import android.view.*;

/** A thin non-focusable edge only while an external app hides navigation.
 * The app keeps the rest of the screen and the full-screen task bounds.
 */
public final class ImmersiveEdgeGesture implements AutoCloseable {
    private static final int TYPE_NAVIGATION_BAR_PANEL = 2024;
    private final WindowManager windows;
    private final View edge;
    private final WindowManager.LayoutParams bounds;
    private boolean attached, fired;
    private float startX,startY;
    private final float threshold;

    /** Prefer TYPE_NAVIGATION_BAR_PANEL when system navigation panel permission exists so the dock stays above OEM bars. */
    public static int preferredOverlayWindowType(Context context, boolean internalWindow) {
        if (internalWindow || context.checkSelfPermission("android.permission.STATUS_BAR_SERVICE") == PackageManager.PERMISSION_GRANTED) {
            return TYPE_NAVIGATION_BAR_PANEL;
        }
        return fallbackOverlayWindowType();
    }

    private static int fallbackOverlayWindowType() {
        return Build.VERSION.SDK_INT >= 26
            ? WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
            : WindowManager.LayoutParams.TYPE_PHONE;
    }

    /** Attach a dock/edge overlay view, falling back cleanly if TYPE_NAVIGATION_BAR_PANEL is rejected on an unsigned build. */
    public static void attachOverlayWindow(WindowManager windows, View view, WindowManager.LayoutParams bounds) {
        try {
            windows.addView(view, bounds);
        } catch (WindowManager.BadTokenException | SecurityException e) {
            if (bounds.type != TYPE_NAVIGATION_BAR_PANEL) throw e;
            bounds.type = fallbackOverlayWindowType();
            windows.addView(view, bounds);
        }
    }

    public ImmersiveEdgeGesture(Context context,boolean internalWindow,Runnable reveal) {
        windows=(WindowManager)context.getSystemService(Context.WINDOW_SERVICE);
        threshold=8*context.getResources().getDisplayMetrics().density;
        edge=new View(context);edge.setBackgroundColor(Color.TRANSPARENT);
        edge.setOnApplyWindowInsetsListener((v,i)->i.consumeSystemWindowInsets().consumeStableInsets());
        bounds=new WindowManager.LayoutParams();
        bounds.type=preferredOverlayWindowType(context,internalWindow);
        bounds.format=PixelFormat.TRANSLUCENT;bounds.gravity=Gravity.TOP|Gravity.LEFT;
        bounds.setTitle("UNI Immersive Edge");
        bounds.flags=WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE|WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL
            |WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN|WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS;
        edge.setOnTouchListener((v,e)->{
            int action=e.getActionMasked();
            if(action==MotionEvent.ACTION_DOWN){startX=e.getRawX();startY=e.getRawY();fired=false;return true;}
            if((action==MotionEvent.ACTION_MOVE||action==MotionEvent.ACTION_UP)&&!fired){
                float up=startY-e.getRawY(),horizontal=Math.abs(startX-e.getRawX());
                if(up>threshold&&up>horizontal*1.15f){fired=true;reveal.run();}
            }
            return true;
        });
    }
    public void show(boolean show) {
        if(!show){if(attached){windows.removeViewImmediate(edge);attached=false;}return;}
        DisplayMetrics real=new DisplayMetrics();windows.getDefaultDisplay().getRealMetrics(real);
        int height=Math.max(28,Math.round(real.widthPixels*32f/1920f));
        boolean changed=bounds.width!=real.widthPixels||bounds.height!=height||bounds.y!=real.heightPixels-height;
        bounds.width=real.widthPixels;bounds.height=height;bounds.x=0;bounds.y=real.heightPixels-height;
        if(!attached){attachOverlayWindow(windows,edge,bounds);attached=true;}
        else if(changed)windows.updateViewLayout(edge,bounds);
    }
    @Override public void close(){show(false);}
}
