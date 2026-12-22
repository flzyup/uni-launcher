package xyz.i4o.uni.launcher;

import android.content.Context;
import android.graphics.Outline;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.ViewOutlineProvider;
import android.widget.LinearLayout;
import android.widget.TextView;

import xyz.i4o.uni.launcher.UniCopy;

/**
 * Small view factory helpers shared by the picker screens.
 *
 * <p>Sizes arrive in design pixels of the 1920 x 1080 board. The activity derives one
 * scale factor from the real display width, so the same layout keeps its proportions
 * on a 1280 x 720 head unit.
 */
final class WallpaperPickerUi {
    private WallpaperPickerUi() {}

    static TextView text(Context context, CharSequence value, float sizePx, int color, boolean medium) {
        TextView view = new TextView(context);
        view.setText(value instanceof String ? UniCopy.t(context, (String) value) : value);
        view.setTextColor(color);
        view.setTextSize(TypedValue.COMPLEX_UNIT_PX, sizePx);
        view.setTypeface(Typeface.create(medium ? "sans-serif-medium" : "sans-serif", Typeface.NORMAL));
        view.setIncludeFontPadding(false);
        return view;
    }

    static GradientDrawable background(int fill, int stroke, float strokeWidthPx, float radiusPx) {
        GradientDrawable drawable = new GradientDrawable();
        drawable.setShape(GradientDrawable.RECTANGLE);
        drawable.setColor(fill);
        drawable.setCornerRadius(radiusPx);
        if (strokeWidthPx > 0) drawable.setStroke(Math.max(1, Math.round(strokeWidthPx)), stroke);
        return drawable;
    }

    static GradientDrawable circle(int fill, int stroke, float strokeWidthPx) {
        GradientDrawable drawable = new GradientDrawable();
        drawable.setShape(GradientDrawable.OVAL);
        drawable.setColor(fill);
        if (strokeWidthPx > 0) drawable.setStroke(Math.max(1, Math.round(strokeWidthPx)), stroke);
        return drawable;
    }

    static LinearLayout row(Context context) {
        LinearLayout row = new LinearLayout(context);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER_VERTICAL);
        return row;
    }

    static LinearLayout column(Context context) {
        LinearLayout column = new LinearLayout(context);
        column.setOrientation(LinearLayout.VERTICAL);
        return column;
    }

    static LinearLayout.LayoutParams lp(int width, int height) {
        return new LinearLayout.LayoutParams(width, height);
    }

    static LinearLayout.LayoutParams lp(int width, int height, float weight) {
        return new LinearLayout.LayoutParams(width, height, weight);
    }

    static void margins(View view, int left, int top, int right, int bottom) {
        if (view.getLayoutParams() instanceof LinearLayout.LayoutParams params) {
            params.setMargins(left, top, right, bottom);
            view.setLayoutParams(params);
        }
    }

    static void clipRounded(View view, final float radiusPx) {
        view.setClipToOutline(true);
        view.setOutlineProvider(new ViewOutlineProvider() {
            @Override public void getOutline(View target, Outline outline) {
                outline.setRoundRect(0, 0, target.getWidth(), target.getHeight(), radiusPx);
            }
        });
    }
}
