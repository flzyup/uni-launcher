package xyz.i4o.uni.launcher;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.drawable.GradientDrawable;
import android.text.TextUtils;
import android.text.format.Formatter;
import android.view.Gravity;
import android.view.View;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;

/** One grid tile: 16:9 thumbnail with type and duration badges plus name and size. */
final class WallpaperPickerCard extends FrameLayout {
    private final WallpaperPickerTheme theme;
    private final float scale;
    private final WallpaperPickerMedia.Item item;
    private final ImageView image;
    private final TextView name;
    private final FrameLayout check;
    private final GradientDrawable background;
    private TextView duration;
    private boolean marked;

    WallpaperPickerCard(Context context, WallpaperPickerTheme theme, float scale,
            WallpaperPickerMedia.Item item, OnClickListener listener) {
        super(context);
        this.theme = theme;
        this.scale = scale;
        this.item = item;
        setClickable(true);
        setFocusable(true);
        setOnClickListener(listener);
        WallpaperPickerUi.clipRounded(this, px(18));

        background = WallpaperPickerUi.background(
                theme.surface2, theme.line, Math.max(1f, scale), px(18));
        setBackground(background);
        setPadding(px(9), px(9), px(9), px(9));

        LinearLayout column = WallpaperPickerUi.column(context);
        addView(column, new FrameLayout.LayoutParams(
                LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT));

        FrameLayout thumbBox = new FrameLayout(context);
        WallpaperPickerUi.clipRounded(thumbBox, px(12));
        thumbBox.setBackgroundColor(0xFF0A1218);
        column.addView(thumbBox, WallpaperPickerUi.lp(
                LayoutParams.MATCH_PARENT, 0, 1f));

        image = new ImageView(context);
        image.setScaleType(ImageView.ScaleType.CENTER_CROP);
        thumbBox.addView(image, new FrameLayout.LayoutParams(
                LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT));

        if (item.video) {
            LinearLayout badge = WallpaperPickerUi.row(context);
            badge.setBackground(WallpaperPickerUi.background(
                    0xAD04120F, 0, 0, px(9)));
            badge.setPadding(px(7), 0, px(9), 0);
            badge.addView(new WallpaperPickerIcon(context, WallpaperPickerIcon.PLAY, 0xFFF2FBFA),
                    WallpaperPickerUi.lp(px(13), px(13)));
            TextView badgeLabel = WallpaperPickerUi.text(context, "视频", px(14), 0xFFF2FBFA, false);
            LinearLayout.LayoutParams badgeLabelParams = WallpaperPickerUi.lp(
                    LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT);
            badgeLabelParams.setMarginStart(px(4));
            badge.addView(badgeLabel, badgeLabelParams);
            FrameLayout.LayoutParams badgeParams = new FrameLayout.LayoutParams(
                    LayoutParams.WRAP_CONTENT, px(28), Gravity.TOP | Gravity.START);
            badgeParams.setMargins(px(8), px(8), 0, 0);
            thumbBox.addView(badge, badgeParams);

            duration = WallpaperPickerUi.text(context,
                    durationLabel(item.durationMs), px(14), 0xFFEEF8F7, false);
            duration.setBackground(WallpaperPickerUi.background(0xAD04120F, 0, 0, px(8)));
            duration.setPadding(px(8), 0, px(8), 0);
            duration.setGravity(Gravity.CENTER);
            duration.setVisibility(item.durationMs > 0 ? VISIBLE : INVISIBLE);
            FrameLayout.LayoutParams durationParams = new FrameLayout.LayoutParams(
                    LayoutParams.WRAP_CONTENT, px(26), Gravity.BOTTOM | Gravity.END);
            durationParams.setMargins(0, 0, px(8), px(8));
            thumbBox.addView(duration, durationParams);
        }

        check = new FrameLayout(context);
        check.setBackground(WallpaperPickerUi.circle(theme.accent, 0, 0));
        check.addView(new WallpaperPickerIcon(context, WallpaperPickerIcon.CHECK, theme.accentInk),
                new FrameLayout.LayoutParams(px(17), px(17), Gravity.CENTER));
        check.setVisibility(INVISIBLE);
        FrameLayout.LayoutParams checkParams = new FrameLayout.LayoutParams(
                px(28), px(28), Gravity.TOP | Gravity.END);
        checkParams.setMargins(0, px(8), px(8), 0);
        thumbBox.addView(check, checkParams);

        LinearLayout meta = WallpaperPickerUi.row(context);
        meta.setPadding(px(3), 0, px(3), 0);
        column.addView(meta, WallpaperPickerUi.lp(
                LayoutParams.MATCH_PARENT, px(34)));

        name = WallpaperPickerUi.text(context, item.name, px(18), theme.text, true);
        name.setSingleLine(true);
        name.setEllipsize(TextUtils.TruncateAt.END);
        meta.addView(name, WallpaperPickerUi.lp(0, LayoutParams.WRAP_CONTENT, 1f));

        TextView size = WallpaperPickerUi.text(context,
                Formatter.formatShortFileSize(context, item.bytes), px(15), theme.dim, false);
        LinearLayout.LayoutParams sizeParams = WallpaperPickerUi.lp(
                LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT);
        sizeParams.setMarginStart(px(8));
        meta.addView(size, sizeParams);
    }

    WallpaperPickerMedia.Item item() {
        return item;
    }

    ImageView image() {
        return image;
    }

    void setThumbnail(Bitmap bitmap) {
        if (bitmap == null) return;
        image.setImageBitmap(bitmap);
    }

    /** A local video only learns its duration after metadata is read off the UI thread. */
    void setDuration(long durationMs) {
        if (duration == null) return;
        duration.setText(durationLabel(durationMs));
        duration.setVisibility(durationMs > 0 ? VISIBLE : INVISIBLE);
    }

    void mark(boolean active) {
        if (marked == active) return;
        marked = active;
        background.setColor(active ? WallpaperPickerTheme.alpha(theme.accent, 0.16f) : theme.surface2);
        background.setStroke(Math.max(1, Math.round(scale)),
                active ? theme.accentLine : theme.line);
        check.setVisibility(active ? VISIBLE : INVISIBLE);
    }

    private int px(float design) {
        return Math.max(1, Math.round(design * scale));
    }

    static String durationLabel(long durationMs) {
        long total = Math.max(0, durationMs / 1000);
        return String.format(java.util.Locale.ROOT, "%02d:%02d", total / 60, total % 60);
    }
}
