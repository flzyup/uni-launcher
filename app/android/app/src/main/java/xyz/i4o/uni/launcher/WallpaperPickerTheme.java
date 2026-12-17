package xyz.i4o.uni.launcher;

import android.graphics.Color;

/** Visual tokens for the wallpaper picker; each skin is a complete, closed set. */
final class WallpaperPickerTheme {
    final String style;
    final String backdrop;
    final int text;
    final int muted;
    final int dim;
    final int accent;
    final int accentInk;
    final int accentSoft;
    final int accentLine;
    final int danger;
    final int surface;
    final int surface2;
    final int surfaceStrong;
    final int line;
    final int lineStrong;
    final int scrimTop;
    final int scrimBottom;
    final int canvas;

    private WallpaperPickerTheme(String style, String backdrop, int text, int muted, int dim,
            int accent, int accentInk, int accentSoft, int accentLine, int danger, int surface, int surface2,
            int surfaceStrong, int line, int lineStrong, int scrimTop, int scrimBottom, int canvas) {
        this.style = style;
        this.backdrop = backdrop;
        this.text = text;
        this.muted = muted;
        this.dim = dim;
        this.accent = accent;
        this.accentInk = accentInk;
        this.accentSoft = accentSoft;
        this.accentLine = accentLine;
        this.danger = danger;
        this.surface = surface;
        this.surface2 = surface2;
        this.surfaceStrong = surfaceStrong;
        this.line = line;
        this.lineStrong = lineStrong;
        this.scrimTop = scrimTop;
        this.scrimBottom = scrimBottom;
        this.canvas = canvas;
    }

    static WallpaperPickerTheme resolve(String requested) {
        if ("nocturne".equals(requested)) return nocturne();
        if ("classic".equals(requested)) return classic();
        return blueGlass();
    }

    private static WallpaperPickerTheme blueGlass() {
        return new WallpaperPickerTheme("blueGlass", "wallpapers/coastal-mist.jpg",
                0xFFF1F7F8, 0xFF9DB5B8, 0xFF728E93,
                0xFF3BE2C0, 0xFF042A23, 0x293BE2C0, 0x753BE2C0, 0xFFFFA79E,
                0xBD0E222D, 0x12FFFFFF, 0xED0D1E28, 0x2BDCFFFA, 0x4DDCFFFA,
                0x85051219, 0xA8051219, 0xFF07111F);
    }

    private static WallpaperPickerTheme nocturne() {
        return new WallpaperPickerTheme("nocturne", "wallpapers/graphite-night.jpg",
                0xFFF4F7FA, 0xFFABB6C2, 0xFF7D8996,
                0xFFFFB85C, 0xFF2B1700, 0x29FFB85C, 0x75FFB85C, 0xFFFF9B8F,
                0xC7141619, 0x0DFFFFFF, 0xF20F1114, 0x1CFFFFFF, 0x38FFFFFF,
                0xBD06080A, 0xE006080A, 0xFF050607);
    }

    private static WallpaperPickerTheme classic() {
        return new WallpaperPickerTheme("classic", "wallpapers/alpine-sunlight.jpg",
                0xFFEAF2FA, 0xFF9FB5CB, 0xFF748CA4,
                0xFF63B8FF, 0xFF04213E, 0x2963B8FF, 0x7563B8FF, 0xFFFFA49A,
                0xC2192B40, 0x0FFFFFFF, 0xF2112032, 0x2BB4DCFF, 0x4DB4DCFF,
                0xA8071422, 0xD9071422, 0xFF0E1920);
    }

    static int alpha(int color, float alpha) {
        return Color.argb(Math.round(alpha * 255), Color.red(color), Color.green(color), Color.blue(color));
    }
}
