package xyz.i4o.uni.launcher.integration.display;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.RadialGradient;
import android.graphics.RectF;
import android.graphics.Shader;

import org.json.JSONObject;

/**
 * Shared desktop-matched visual tokens & translucent glass card painter for cluster overlays.
 *
 * <p>Reads the launcher's persisted {@code savedDesign} preference so the instrument cluster's
 * top traffic-light pill and bottom pure-lyric card share the exact same skin translucency,
 * hairline rim, corner radius and accent colour as the desktop cards — without running a second
 * Flutter engine.
 *
 * <p>Note on Android 9 overlays: a third-party {@code TYPE_APPLICATION_OVERLAY} window cannot
 * sample pixels from another process's Surface (such as Amap's cluster map) to apply a real
 * cross-process Gaussian blur. Matching the desktop's translucent low-alpha gradients, crisp
 * 1px specular borders, top inner sheen and subtle bottom hue glow preserves the airy,
 * non-opaque glass identity on top of the live map.
 */
public final class ClusterThemePalette {
    public static final String SKIN_NOCTURNE = "nocturne";
    public static final String SKIN_BLUE_GLASS = "blueGlass";
    public static final String SKIN_CLASSIC = "classic";
    public static final String SKIN_ZERO_EDGE = "zeroEdge";

    public static final int DEFAULT_ACCENT = 0xFF19F0CB;
    public static final float DEFAULT_RADIUS = 25f;

    /** Snapshot of the launcher's current desktop theme settings. */
    public static final class Theme {
        public final String skin;
        public final int accent;
        /** Corner radius in logical dp (0 for zeroEdge). */
        public final float radiusDp;
        public final int bgStart;
        public final int bgMid;
        public final int bgEnd;
        public final boolean diagonal;
        public final int edgeColor;
        public final int sheenColor;
        public final float glowAlpha;

        public Theme(String skin, int accent, float radiusDp,
                     int bgStart, int bgMid, int bgEnd, boolean diagonal,
                     int edgeColor, int sheenColor, float glowAlpha) {
            this.skin = skin;
            this.accent = accent;
            this.radiusDp = radiusDp;
            this.bgStart = bgStart;
            this.bgMid = bgMid;
            this.bgEnd = bgEnd;
            this.diagonal = diagonal;
            this.edgeColor = edgeColor;
            this.sheenColor = sheenColor;
            this.glowAlpha = glowAlpha;
        }

        public float radiusPx(float density) {
            if (SKIN_ZERO_EDGE.equals(skin) || radiusDp <= 0f) return 0f;
            float d = density > 0f ? density : 1f;
            // Convert 1600-unit canvas radius gently onto cluster display pixels.
            return Math.max(0f, radiusDp * d * 0.85f);
        }
    }

    private ClusterThemePalette() {
    }

    /** Load active desktop theme from {@code launcher/savedDesign} SharedPreferences. */
    public static Theme fromContext(Context context) {
        try {
            String raw = context.getSharedPreferences("launcher", Context.MODE_PRIVATE)
                    .getString("savedDesign", null);
            return fromSavedDesignJson(raw);
        } catch (Exception ignored) {
            return resolve(SKIN_NOCTURNE, "mint", "", DEFAULT_RADIUS);
        }
    }

    /** Pure JSON parser so JVM unit tests can pin skin/radius/accent mapping directly. */
    public static Theme fromSavedDesignJson(String raw) {
        if (raw == null || raw.isEmpty()) {
            return resolve(SKIN_NOCTURNE, "mint", "", DEFAULT_RADIUS);
        }
        try {
            JSONObject root = new JSONObject(raw);
            JSONObject prefs = root.optJSONObject("preferences");
            if (prefs == null) prefs = root;
            String skin = prefs.optString("themeStyle", SKIN_BLUE_GLASS);
            String palette = prefs.optString("palette", "mint");
            String custom = prefs.optString("custom", "");
            float radius = (float) prefs.optDouble("radius", DEFAULT_RADIUS);
            return resolve(skin, palette, custom, radius);
        } catch (Exception ignored) {
            return resolve(SKIN_NOCTURNE, "mint", "", DEFAULT_RADIUS);
        }
    }

    /** Pure token resolver matching {@code launcher_theme.dart}, {@code glass_surface.dart} & {@code LIQUID_GLASS.md}. */
    public static Theme resolve(String rawSkin, String palette, String customHex, float rawRadius) {
        String skin = normalizeSkin(rawSkin);
        int accent = accentFor(palette, customHex);
        float radius = Float.isNaN(rawRadius) || Float.isInfinite(rawRadius)
                ? DEFAULT_RADIUS
                : Math.max(0f, Math.min(48f, rawRadius));
        if (SKIN_ZERO_EDGE.equals(skin)) {
            return new Theme(
                    SKIN_ZERO_EDGE, accent, 0f,
                    0x61141820, 0x6B11151C, 0x700E1218, false,
                    0x21FFFFFF, 0x0FFFFFFF, 0.12f
            );
        }
        if (SKIN_BLUE_GLASS.equals(skin)) {
            // Airy liquid glass: very light translucent tint + crisp luminous rim.
            return new Theme(
                    SKIN_BLUE_GLASS, accent, radius,
                    0x14FFFFFF, 0x1D203042, 0x24101C2A, true,
                    0x57E4F2FF, 0x5CFFFFFF, 0.22f
            );
        }
        if (SKIN_CLASSIC.equals(skin)) {
            // Diagonal dark glass gradient from glass_surface.dart.
            return new Theme(
                    SKIN_CLASSIC, accent, radius,
                    0x6B16212E, 0x60101925, 0x570C131D, true,
                    0x2EFFFFFF, 0x24FFFFFF, 0.18f
            );
        }
        // Nocturne (Eclipse): translucent smoked glass so live map roads stay visible underneath.
        return new Theme(
                SKIN_NOCTURNE, accent, radius,
                0x7014181A, 0x7A0D1012, 0x850A0C0E, false,
                0x24FFFFFF, 0x29FFFFFF, 0.24f
        );
    }

    public static String normalizeSkin(String raw) {
        if (SKIN_BLUE_GLASS.equals(raw)) return SKIN_BLUE_GLASS;
        if (SKIN_CLASSIC.equals(raw)) return SKIN_CLASSIC;
        if (SKIN_ZERO_EDGE.equals(raw)) return SKIN_ZERO_EDGE;
        return SKIN_NOCTURNE;
    }

    /** Matches {@code Appearance.accentPresets} dark vibrant accents. */
    public static int accentFor(String palette, String customHex) {
        if ("blue".equals(palette)) return 0xFF4DA3FF;
        if ("violet".equals(palette)) return 0xFFA970FF;
        if ("amber".equals(palette)) return 0xFFFF9E3D;
        if ("rose".equals(palette)) return 0xFFFF66A3;
        if ("custom".equals(palette) && customHex != null && customHex.matches("^#[0-9a-fA-F]{6}$")) {
            return 0xFF000000 | Integer.parseInt(customHex.substring(1), 16);
        }
        return DEFAULT_ACCENT;
    }

    /** Human-readable Chinese label for settings header/notes. */
    public static String skinLabel(String skin) {
        if (SKIN_BLUE_GLASS.equals(skin)) return "液态玻璃";
        if (SKIN_CLASSIC.equals(skin)) return "经典";
        if (SKIN_ZERO_EDGE.equals(skin)) return "零界";
        return "暗夜";
    }

    /**
     * Draw a unified desktop-matched translucent glass card with crisp 1px rim, top inner sheen
     * and optional subtle bottom hue glow.
     */
    public static void drawGlassCard(Canvas canvas, RectF rect, float radiusPx,
                                     Theme theme, int glowColor, boolean nightDim,
                                     Paint fillPaint, Paint strokePaint) {
        if (rect.width() <= 1f || rect.height() <= 1f) return;
        float r = Math.min(radiusPx, Math.min(rect.width(), rect.height()) * 0.5f);

        // 1. Multi-stop translucent gradient body
        Shader bg = theme.diagonal
                ? new LinearGradient(rect.left, rect.top, rect.right, rect.bottom,
                        new int[]{theme.bgStart, theme.bgMid, theme.bgEnd},
                        new float[]{0f, 0.55f, 1f}, Shader.TileMode.CLAMP)
                : new LinearGradient(rect.left, rect.top, rect.left, rect.bottom,
                        new int[]{theme.bgStart, theme.bgMid, theme.bgEnd},
                        new float[]{0f, 0.55f, 1f}, Shader.TileMode.CLAMP);
        fillPaint.setShader(bg);
        fillPaint.setStyle(Paint.Style.FILL);
        fillPaint.setAlpha(nightDim ? 232 : 255);
        canvas.drawRoundRect(rect, r, r, fillPaint);

        // 2. Subtle bottom hue glow (clipped cleanly inside the rounded card)
        float glowStrength = theme.glowAlpha * (nightDim ? 0.65f : 1f);
        if (glowStrength > 0.01f && (glowColor & 0x00FFFFFF) != 0) {
            int gRgb = glowColor & 0x00FFFFFF;
            int gAlpha = Math.max(0, Math.min(255, Math.round(255f * glowStrength)));
            float cx = rect.centerX();
            float cy = rect.bottom + rect.height() * 0.08f;
            float rx = Math.max(24f, rect.width() * 0.42f);
            fillPaint.setShader(new RadialGradient(
                    cx, cy, rx,
                    (gAlpha << 24) | gRgb, gRgb,
                    Shader.TileMode.CLAMP));
            fillPaint.setAlpha(255);
            canvas.save();
            canvas.clipRect(rect.left, rect.bottom - rect.height() * 0.55f, rect.right, rect.bottom);
            canvas.drawRoundRect(rect, r, r, fillPaint);
            canvas.restore();
        }
        fillPaint.setShader(null);

        // 3. Top inner specular sheen line (soft horizontal fade)
        float inset = Math.max(1f, r * 0.45f);
        if (rect.width() > inset * 2.5f && (theme.sheenColor >>> 24) > 0) {
            int sRgb = theme.sheenColor & 0x00FFFFFF;
            strokePaint.setStyle(Paint.Style.STROKE);
            strokePaint.setStrokeWidth(1.2f);
            strokePaint.setShader(new LinearGradient(
                    rect.left + inset, rect.top, rect.right - inset, rect.top,
                    new int[]{sRgb, theme.sheenColor, sRgb},
                    new float[]{0f, 0.5f, 1f}, Shader.TileMode.CLAMP));
            float y = rect.top + 1f;
            canvas.drawLine(rect.left + inset, y, rect.right - inset, y, strokePaint);
            strokePaint.setShader(null);
        }

        // 4. Crisp 1px hairline border matching GlassSurface / SkinMaterial
        strokePaint.setShader(null);
        strokePaint.setStyle(Paint.Style.STROKE);
        strokePaint.setStrokeWidth(1f);
        strokePaint.setColor(theme.edgeColor);
        RectF rim = new RectF(rect.left + 0.5f, rect.top + 0.5f, rect.right - 0.5f, rect.bottom - 0.5f);
        canvas.drawRoundRect(rim, Math.max(0f, r - 0.5f), Math.max(0f, r - 0.5f), strokePaint);
    }
}
