package xyz.i4o.uni.launcher;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RectF;
import android.view.View;

/** Stroke icons for the picker, drawn from the same 24-unit grid as the design. */
final class WallpaperPickerIcon extends View {
    static final String BACK = "back";
    static final String FOLDER = "folder";
    static final String IMAGE = "image";
    static final String VIDEO = "video";
    static final String PHONE = "phone";
    static final String QR = "qr";
    static final String PLAY = "play";
    static final String PAUSE = "pause";
    static final String CHECK = "check";
    static final String CLOSE = "close";
    static final String CHEVRON = "chevron";
    static final String VOLUME = "volume";
    static final String INFO = "info";
    static final String SORT = "sort";
    static final String EXPAND = "expand";

    private final Paint stroke = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint fill = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Path path = new Path();
    private final RectF rect = new RectF();
    private String kind;

    WallpaperPickerIcon(Context context, String kind, int color) {
        super(context);
        this.kind = kind;
        stroke.setStyle(Paint.Style.STROKE);
        stroke.setStrokeCap(Paint.Cap.ROUND);
        stroke.setStrokeJoin(Paint.Join.ROUND);
        stroke.setColor(color);
        fill.setStyle(Paint.Style.FILL);
        fill.setColor(color);
    }

    void setColor(int color) {
        stroke.setColor(color);
        fill.setColor(color);
        invalidate();
    }

    void setIconKind(String next) {
        if (next == null || next.equals(kind)) return;
        kind = next;
        invalidate();
    }

    @Override protected void onDraw(Canvas canvas) {
        float size = Math.min(getWidth(), getHeight());
        if (size <= 0) return;
        canvas.save();
        canvas.translate((getWidth() - size) / 2f, (getHeight() - size) / 2f);
        canvas.scale(size / 24f, size / 24f);
        stroke.setStrokeWidth(1.8f);
        path.reset();
        switch (kind) {
            case BACK:
                path.moveTo(19, 12);
                path.lineTo(5, 12);
                path.moveTo(12, 5);
                path.lineTo(5, 12);
                path.lineTo(12, 19);
                canvas.drawPath(path, stroke);
                break;
            case FOLDER:
                path.moveTo(3, 8);
                path.lineTo(3, 18);
                path.lineTo(21, 18);
                path.lineTo(21, 9);
                path.lineTo(11, 9);
                path.lineTo(9, 7);
                path.lineTo(5, 7);
                path.quadTo(3, 7, 3, 9);
                path.close();
                canvas.drawPath(path, stroke);
                break;
            case IMAGE:
                rect.set(3, 4, 21, 20);
                canvas.drawRoundRect(rect, 3, 3, stroke);
                canvas.drawCircle(8.5f, 9.5f, 1.7f, stroke);
                path.moveTo(4, 17);
                path.lineTo(9, 12.5f);
                path.lineTo(13, 16);
                path.lineTo(16, 13.5f);
                path.lineTo(20, 17);
                canvas.drawPath(path, stroke);
                break;
            case VIDEO:
                rect.set(3, 5, 16, 19);
                canvas.drawRoundRect(rect, 3, 3, stroke);
                path.moveTo(16, 10);
                path.lineTo(21, 7);
                path.lineTo(21, 17);
                path.lineTo(16, 14);
                canvas.drawPath(path, stroke);
                break;
            case PHONE:
                rect.set(6, 2.5f, 18, 21.5f);
                canvas.drawRoundRect(rect, 3, 3, stroke);
                path.moveTo(10.5f, 18.5f);
                path.lineTo(13.5f, 18.5f);
                canvas.drawPath(path, stroke);
                break;
            case QR:
                rect.set(3, 3, 10, 10);
                canvas.drawRoundRect(rect, 1.5f, 1.5f, stroke);
                rect.set(14, 3, 21, 10);
                canvas.drawRoundRect(rect, 1.5f, 1.5f, stroke);
                rect.set(3, 14, 10, 21);
                canvas.drawRoundRect(rect, 1.5f, 1.5f, stroke);
                path.moveTo(14, 14);
                path.lineTo(17, 14);
                path.lineTo(17, 17);
                path.lineTo(14, 17);
                path.close();
                path.moveTo(18, 18);
                path.lineTo(21, 18);
                path.lineTo(21, 21);
                path.lineTo(18, 21);
                path.close();
                canvas.drawPath(path, stroke);
                break;
            case PLAY:
                path.moveTo(8, 5.5f);
                path.lineTo(8, 18.5f);
                path.lineTo(19, 12);
                path.close();
                canvas.drawPath(path, fill);
                break;
            case PAUSE:
                rect.set(6, 5, 10, 19);
                canvas.drawRoundRect(rect, 1.2f, 1.2f, fill);
                rect.set(14, 5, 18, 19);
                canvas.drawRoundRect(rect, 1.2f, 1.2f, fill);
                break;
            case CHECK:
                path.moveTo(5, 12.5f);
                path.lineTo(9.5f, 17);
                path.lineTo(19, 7.5f);
                canvas.drawPath(path, stroke);
                break;
            case CLOSE:
                path.moveTo(6, 6);
                path.lineTo(18, 18);
                path.moveTo(18, 6);
                path.lineTo(6, 18);
                canvas.drawPath(path, stroke);
                break;
            case CHEVRON:
                path.moveTo(9, 5);
                path.lineTo(16, 12);
                path.lineTo(9, 19);
                canvas.drawPath(path, stroke);
                break;
            case VOLUME:
                path.moveTo(4, 9.5f);
                path.lineTo(7.5f, 9.5f);
                path.lineTo(12, 6);
                path.lineTo(12, 18);
                path.lineTo(7.5f, 14.5f);
                path.lineTo(4, 14.5f);
                path.close();
                canvas.drawPath(path, stroke);
                path.reset();
                path.moveTo(15.5f, 9);
                path.quadTo(18, 12, 15.5f, 15);
                path.moveTo(18, 6.5f);
                path.quadTo(22, 12, 18, 17.5f);
                canvas.drawPath(path, stroke);
                break;
            case INFO:
                canvas.drawCircle(12, 12, 9, stroke);
                path.moveTo(12, 11);
                path.lineTo(12, 16);
                path.moveTo(12, 8);
                path.lineTo(12, 8.5f);
                canvas.drawPath(path, stroke);
                break;
            case SORT:
                path.moveTo(4, 7);
                path.lineTo(14, 7);
                path.moveTo(4, 12);
                path.lineTo(11, 12);
                path.moveTo(4, 17);
                path.lineTo(8, 17);
                path.moveTo(18, 6);
                path.lineTo(18, 18);
                path.moveTo(14, 14);
                path.lineTo(18, 18);
                path.lineTo(22, 14);
                canvas.drawPath(path, stroke);
                break;
            case EXPAND:
                path.moveTo(9, 4);
                path.lineTo(4, 4);
                path.lineTo(4, 9);
                path.moveTo(20, 4);
                path.lineTo(15, 4);
                path.lineTo(15, 9);
                path.moveTo(9, 20);
                path.lineTo(4, 20);
                path.lineTo(4, 15);
                path.moveTo(20, 20);
                path.lineTo(15, 20);
                path.lineTo(15, 15);
                canvas.drawPath(path, stroke);
                break;
            default:
                break;
        }
        canvas.restore();
    }
}
