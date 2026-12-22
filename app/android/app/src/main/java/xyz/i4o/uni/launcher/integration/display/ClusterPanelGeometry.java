package xyz.i4o.uni.launcher.integration.display;

/**
 * Pure layout math for the cluster overlay windows (top centered traffic light + bottom pure
 * lyrics card).
 *
 * <p>Two consumers must agree on exactly where each window lands: the service that adds the
 * window, and the position editor in the settings page that previews it. Keeping the maths
 * here, with no Android types, is what makes that agreement testable — mirrored 1:1 in Dart's
 * {@code ClusterLayout}.
 */
public final class ClusterPanelGeometry {
    /** Narrower than a fifth of the screen is not a lyric panel any more. */
    public static final float MIN_WIDTH_RATIO = 0.2f;
    public static final float MAX_WIDTH_RATIO = 1f;
    /** Row pitch in multiples of the text size; legacy geometry tests pin this constant. */
    public static final float ROW_SPACING = 1.62f;
    public static final int MIN_ROWS = 1;
    public static final int MAX_ROWS = 3;

    public static final float DEFAULT_X_RATIO = 0.5f;
    public static final float DEFAULT_Y_RATIO = 0.62f;
    public static final float DEFAULT_WIDTH_RATIO = 0.94f;
    public static final int DEFAULT_ROWS = 3;

    /** Safe horizontal margin on each side of the cluster (avoids OEM left/right gauges). */
    public static final float MIN_SAFE_MARGIN = 0.12f;
    public static final float MAX_SAFE_MARGIN = 0.32f;
    public static final float DEFAULT_SAFE_MARGIN = 0.25f;
    /** Previous factory defaults; migrated once so existing cars pick up the tighter layout. */
    public static final float LEGACY_SAFE_MARGIN = 0.205f;
    public static final float LEGACY_TRAFFIC_Y_RATIO = 0.095f;
    public static final float LEGACY_LYRIC_Y_RATIO = 0.885f;

    /** Vertical centres for the two independent cluster windows (fraction of display height). */
    public static final float DEFAULT_TRAFFIC_Y_RATIO = 0.205f;
    public static final float DEFAULT_LYRIC_Y_RATIO = 0.760f;

    /** Text size range, in sp. Below 18 the panel is unreadable at arm's length in a car. */
    public static final float MIN_FONT_SP = 18f;
    public static final float MAX_FONT_SP = 72f;
    public static final float DEFAULT_FONT_SP = 34f;

    /** Backdrop material style names. Legacy "pill"/"glow" migrate to "theme". */
    public static final String STYLE_THEME = "theme";
    public static final String STYLE_PLAIN = "plain";

    /** Traffic light size presets. */
    public static final String TRAFFIC_SIZE_NORMAL = "normal";
    public static final String TRAFFIC_SIZE_LARGE = "large";
    public static final String TRAFFIC_SIZE_XLARGE = "xlarge";

    /**
     * Motion modes.
     *
     * <p>{@link #MOTION_NONE} repaints only on line boundaries; {@link #MOTION_FLOW} runs the
     * unified desktop {@code LyricsView._miniWindow} wave scroll + soft karaoke sweep.
     */
    public static final int MOTION_NONE = 0;
    public static final int MOTION_FLOW = 1;
    public static final String MOTION_NAME_NONE = "none";
    public static final String MOTION_NAME_FLOW = "words";

    /** Lyric visual hierarchy ratios (active = 1.00, prev/next = 0.44 -> ~2.27x contrast). */
    public static final float LYRIC_IDLE_SCALE = 0.44f;
    public static final float LYRIC_WRAP_LINE_HEIGHT = 1.34f;
    public static final float LYRIC_FADE_EDGE_MAX = 0.20f;

    private ClusterPanelGeometry() {
    }

    /** Text size clamped into the usable range; NaN and non-positive values take the default. */
    public static float fontSp(float value) {
        if (Float.isNaN(value) || Float.isInfinite(value) || value <= 0f) return DEFAULT_FONT_SP;
        return Math.max(MIN_FONT_SP, Math.min(MAX_FONT_SP, value));
    }

    /** Left/right gauge safe margin clamped to 12%..32%. */
    public static float safeMargin(float value) {
        if (Float.isNaN(value) || Float.isInfinite(value)) return DEFAULT_SAFE_MARGIN;
        return Math.max(MIN_SAFE_MARGIN, Math.min(MAX_SAFE_MARGIN, value));
    }

    public static boolean nearly(float value, float target) {
        return !Float.isNaN(value) && Math.abs(value - target) < 0.0025f;
    }

    /** Panel style normalized; legacy "pill"/"glow" migrate cleanly to "theme". */
    public static String styleName(Object value) {
        String s = value == null ? "" : String.valueOf(value);
        if (STYLE_PLAIN.equals(s)) return STYLE_PLAIN;
        return STYLE_THEME;
    }

    /** Traffic light preset name normalized; default is enlarged "large". */
    public static String trafficScaleName(Object value) {
        String s = value == null ? "" : String.valueOf(value);
        if (TRAFFIC_SIZE_NORMAL.equals(s) || TRAFFIC_SIZE_XLARGE.equals(s)) return s;
        return TRAFFIC_SIZE_LARGE;
    }

    /** Multiplier applied to traffic light arrow badge & countdown numerals. */
    public static float trafficScaleFactor(Object value) {
        String s = trafficScaleName(value);
        if (TRAFFIC_SIZE_NORMAL.equals(s)) return 0.80f;
        if (TRAFFIC_SIZE_XLARGE.equals(s)) return 1.22f;
        return 1.00f;
    }

    /** Stored motion name to the view's constant; anything unrecognised is the cheap default. */
    public static int motionOf(Object value) {
        return MOTION_NAME_FLOW.equals(value == null ? "" : String.valueOf(value))
                ? MOTION_FLOW
                : MOTION_NONE;
    }

    /** The value to persist for a motion name, so a typo cannot silently turn effects on. */
    public static String motionName(Object value) {
        return MOTION_NAME_FLOW.equals(value == null ? "" : String.valueOf(value))
                ? MOTION_NAME_FLOW
                : MOTION_NAME_NONE;
    }

    public static float clampRatio(float value, float fallback) {
        if (Float.isNaN(value) || Float.isInfinite(value)) return fallback;
        return Math.max(0f, Math.min(1f, value));
    }

    public static float widthRatio(float value) {
        float ratio = clampRatio(value, DEFAULT_WIDTH_RATIO);
        if (Float.isNaN(value) || Float.isInfinite(value)) return DEFAULT_WIDTH_RATIO;
        return Math.max(MIN_WIDTH_RATIO, Math.min(MAX_WIDTH_RATIO, ratio));
    }

    public static int rows(int value) {
        return Math.max(MIN_ROWS, Math.min(MAX_ROWS, value));
    }

    public static int clamp(int value, int min, int max) {
        if (max < min) return min;
        return Math.max(min, Math.min(max, value));
    }

    /** Panel width in pixels for a display of {@code displayWidth}. */
    public static int width(int displayWidth, float widthRatio) {
        int available = Math.max(1, displayWidth);
        int width = Math.round(available * widthRatio(widthRatio));
        return clamp(width, 1, available);
    }

    /** Width of the pure-lyrics card leaving {@code safeMargin} free on both left & right sides. */
    public static int lyricPanelWidth(int displayWidth, float safeMargin) {
        int available = Math.max(1, displayWidth);
        float m = safeMargin(safeMargin);
        int w = Math.round(available * (1f - 2f * m));
        return clamp(w, Math.min(available, Math.round(available * MIN_WIDTH_RATIO)), available);
    }

    /**
     * Sleek height for the pure-lyrics wave stage (no song info header).
     *
     * <p>Matches the refined cluster mockup: compact vertical footprint (~90px on a 720p cluster,
     * thinner when Amap navigation is active) with enough room for a 2-line wrapped active lyric
     * plus softly masked prev/next rows.
     */
    public static int lyricPanelHeight(int displayHeight, boolean navCompact) {
        int h = Math.max(1, displayHeight);
        float frac = navCompact ? 0.102f : 0.132f;
        int minPx = navCompact ? 56 : 74;
        int maxPx = navCompact ? 112 : 148;
        return clamp(Math.round(h * frac), Math.min(minPx, h), Math.min(maxPx, h));
    }

    /** Panel height in pixels: {@code rows} rows of {@code ROW_SPACING × textSizePx}. */
    public static int height(float textSizePx, int rows) {
        float size = Math.max(8f, textSizePx);
        return Math.max(1, Math.round(size * ROW_SPACING * rows(rows)));
    }

    /**
     * Top-left origin of the panel.
     *
     * <p>{@code xRatio}/{@code yRatio} are the <em>centre</em> of the panel expressed as a
     * fraction of the display. The result is clamped so a panel can never be pushed off screen.
     *
     * @return {@code {x, y}} in display pixels
     */
    public static int[] origin(int displayWidth, int displayHeight, int panelWidth, int panelHeight,
                               float xRatio, float yRatio) {
        int screenW = Math.max(1, displayWidth);
        int screenH = Math.max(1, displayHeight);
        int w = clamp(panelWidth, 1, screenW);
        int h = clamp(panelHeight, 1, screenH);
        int centreX = Math.round(screenW * clampRatio(xRatio, DEFAULT_X_RATIO));
        int centreY = Math.round(screenH * clampRatio(yRatio, DEFAULT_Y_RATIO));
        int x = clamp(centreX - w / 2, 0, screenW - w);
        int y = clamp(centreY - h / 2, 0, screenH - h);
        return new int[]{x, y};
    }
}
