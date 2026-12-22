package xyz.i4o.uni.launcher.integration.display;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Rect;
import android.view.View;

/** Full-bleed desktop wallpaper behind the cluster lyric and traffic-light windows. */
public final class ClusterWallpaperView extends View {
    private final Paint bitmapPaint = new Paint(Paint.FILTER_BITMAP_FLAG | Paint.ANTI_ALIAS_FLAG);
    private final Paint scrimPaint = new Paint();
    private final Rect src = new Rect();
    private final Rect dst = new Rect();
    private Bitmap bitmap;
    private int fallbackColor = 0xFF101820;
    private boolean nightDim;

    public ClusterWallpaperView(Context context) {
        super(context);
        setWillNotDraw(false);
        scrimPaint.setColor(0x66000000);
    }

    public void setFallbackColor(int color) {
        fallbackColor = color | 0xFF000000;
        invalidate();
    }

    public void setNightDim(boolean dim) {
        if (nightDim == dim) return;
        nightDim = dim;
        invalidate();
    }

    public void setBitmap(Bitmap next) {
        if (bitmap == next) return;
        Bitmap previous = bitmap;
        bitmap = next;
        if (previous != null && previous != next && !previous.isRecycled()) {
            previous.recycle();
        }
        invalidate();
    }

    public void release() {
        setBitmap(null);
    }

    @Override
    protected void onDraw(Canvas canvas) {
        int w = getWidth();
        int h = getHeight();
        if (w <= 0 || h <= 0) return;
        Bitmap bmp = bitmap;
        if (bmp == null || bmp.isRecycled()) {
            canvas.drawColor(fallbackColor);
        } else {
            cover(bmp.getWidth(), bmp.getHeight(), w, h, src);
            dst.set(0, 0, w, h);
            canvas.drawBitmap(bmp, src, dst, bitmapPaint);
        }
        if (nightDim) canvas.drawRect(0, 0, w, h, scrimPaint);
    }

    static void cover(int srcW, int srcH, int dstW, int dstH, Rect out) {
        if (srcW <= 0 || srcH <= 0 || dstW <= 0 || dstH <= 0) {
            out.set(0, 0, Math.max(0, srcW), Math.max(0, srcH));
            return;
        }
        float srcAspect = srcW / (float) srcH;
        float dstAspect = dstW / (float) dstH;
        if (srcAspect > dstAspect) {
            int cropW = Math.max(1, Math.round(srcH * dstAspect));
            int left = Math.max(0, (srcW - cropW) / 2);
            out.set(left, 0, Math.min(srcW, left + cropW), srcH);
        } else {
            int cropH = Math.max(1, Math.round(srcW / dstAspect));
            int top = Math.max(0, (srcH - cropH) / 2);
            out.set(0, top, srcW, Math.min(srcH, top + cropH));
        }
    }
}
