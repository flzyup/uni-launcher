package xyz.i4o.uni.launcher.integration.display;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertTrue;

import org.junit.Test;

/**
 * Placement maths for the cast panels. Mirrored by {@code cluster_layout_test.dart}.
 */
public final class ClusterPanelGeometryTest {
    private static final int W = 1920;
    private static final int H = 720;

    @Test
    public void widthIsClampedToTheFloorAndToTheDisplay() {
        assertEquals(0.2f, ClusterPanelGeometry.widthRatio(0.01f), 1e-6);
        assertEquals(1f, ClusterPanelGeometry.widthRatio(9f), 1e-6);
        assertEquals(1805, ClusterPanelGeometry.width(1920, 0.94f));
        assertEquals(960, ClusterPanelGeometry.width(1920, 0.5f));
        assertEquals(1920, ClusterPanelGeometry.width(1920, 5f));
    }

    @Test
    public void heightGrowsWithRowsAndTextSize() {
        assertEquals(130, ClusterPanelGeometry.height(80f, 1));
        assertEquals(389, ClusterPanelGeometry.height(80f, 3));
        assertEquals(3, ClusterPanelGeometry.rows(9));
        assertEquals(1, ClusterPanelGeometry.rows(0));
    }

    @Test
    public void ratioIsTheCentreOfThePanelNotItsCorner() {
        int[] origin = ClusterPanelGeometry.origin(W, H, 960, 260, 0.5f, 0.5f);
        assertEquals(480, origin[0]);
        assertEquals(230, origin[1]);
    }

    @Test
    public void thePanelIsNeverPushedOffTheDisplay() {
        int[] left = ClusterPanelGeometry.origin(W, H, 960, 260, 0f, 0f);
        assertEquals(0, left[0]);
        assertEquals(0, left[1]);
        int[] right = ClusterPanelGeometry.origin(W, H, 960, 260, 1f, 1f);
        assertEquals(960, right[0]);
        assertEquals(460, right[1]);
    }

    @Test
    public void aFullWidthPanelSitsOnTheDisplayItWasGiven() {
        int width = ClusterPanelGeometry.width(W, ClusterPanelGeometry.DEFAULT_WIDTH_RATIO);
        int height = ClusterPanelGeometry.height(51f, 3);
        int[] origin = ClusterPanelGeometry.origin(W, H, width, height, 0.5f,
                ClusterPanelGeometry.DEFAULT_Y_RATIO);
        assertTrue(origin[0] >= 0);
        assertTrue(origin[1] >= 0);
        assertTrue(origin[0] + width <= W);
        assertTrue(origin[1] + height <= H);
        assertEquals(Math.round(H * 0.62f), origin[1] + height / 2);
    }

    @Test
    public void aBrokenRatioFallsBackInsteadOfCorruptingTheLayout() {
        float fallback = ClusterPanelGeometry.DEFAULT_X_RATIO;
        assertEquals(0f, ClusterPanelGeometry.clampRatio(-4f, fallback), 1e-6);
        assertEquals(1f, ClusterPanelGeometry.clampRatio(4f, fallback), 1e-6);
        assertEquals(0.5f, ClusterPanelGeometry.clampRatio(0.5f, fallback), 1e-6);
        assertEquals(fallback, ClusterPanelGeometry.clampRatio(Float.NaN, fallback), 1e-6);
        assertEquals(ClusterPanelGeometry.DEFAULT_WIDTH_RATIO,
                ClusterPanelGeometry.widthRatio(Float.NaN), 1e-6);
    }

    @Test
    public void theFontSliderRangeIsClampedNotTrusted() {
        assertEquals(ClusterPanelGeometry.MIN_FONT_SP, ClusterPanelGeometry.fontSp(4f), 1e-6);
        assertEquals(ClusterPanelGeometry.MAX_FONT_SP, ClusterPanelGeometry.fontSp(400f), 1e-6);
        assertEquals(26f, ClusterPanelGeometry.fontSp(26f), 1e-6);
        assertEquals(ClusterPanelGeometry.DEFAULT_FONT_SP,
                ClusterPanelGeometry.fontSp(0f), 1e-6);
        assertEquals(ClusterPanelGeometry.DEFAULT_FONT_SP,
                ClusterPanelGeometry.fontSp(Float.NaN), 1e-6);
    }

    @Test
    public void effectsAreOffUnlessTheStoredNameSaysWords() {
        assertEquals(ClusterPanelGeometry.MOTION_NONE, ClusterPanelGeometry.motionOf(null));
        assertEquals(ClusterPanelGeometry.MOTION_NONE, ClusterPanelGeometry.motionOf(""));
        assertEquals(ClusterPanelGeometry.MOTION_NONE,
                ClusterPanelGeometry.motionOf("words+fx"));
        assertEquals(ClusterPanelGeometry.MOTION_NONE, ClusterPanelGeometry.motionOf("true"));
        assertEquals(ClusterPanelGeometry.MOTION_FLOW, ClusterPanelGeometry.motionOf("words"));
        assertEquals(ClusterPanelGeometry.MOTION_NAME_NONE, ClusterPanelGeometry.motionName("nope"));
        assertEquals(ClusterPanelGeometry.MOTION_NAME_FLOW, ClusterPanelGeometry.motionName("words"));
    }

    @Test
    public void aBiggerFontGrowsThePanelProportionally() {
        int small = ClusterPanelGeometry.height(24f, 3);
        int large = ClusterPanelGeometry.height(48f, 3);
        assertTrue(Math.abs(small * 2 - large) <= 1);
        assertEquals(Math.round(24f * ClusterPanelGeometry.ROW_SPACING * 3), small);
    }

    @Test
    public void safeMarginAndDualWindowHelpersStayConsistent() {
        assertEquals(ClusterPanelGeometry.MIN_SAFE_MARGIN,
                ClusterPanelGeometry.safeMargin(0.01f), 1e-6);
        assertEquals(ClusterPanelGeometry.MAX_SAFE_MARGIN,
                ClusterPanelGeometry.safeMargin(0.45f), 1e-6);
        assertEquals(ClusterPanelGeometry.DEFAULT_SAFE_MARGIN,
                ClusterPanelGeometry.safeMargin(Float.NaN), 1e-6);
        assertEquals(1152, ClusterPanelGeometry.lyricPanelWidth(1920, 0.20f));
        assertEquals(960, ClusterPanelGeometry.lyricPanelWidth(1920,
                ClusterPanelGeometry.DEFAULT_SAFE_MARGIN));
        assertTrue(ClusterPanelGeometry.DEFAULT_LYRIC_Y_RATIO < 0.82f);
        assertTrue(ClusterPanelGeometry.DEFAULT_TRAFFIC_Y_RATIO > 0.16f);
        int normalH = ClusterPanelGeometry.lyricPanelHeight(720, false);
        int compactH = ClusterPanelGeometry.lyricPanelHeight(720, true);
        assertEquals(95, normalH);
        assertEquals(73, compactH);
        assertTrue(compactH < normalH);
    }

    @Test
    public void legacyStylesMigrateCleanlyAndTrafficScalesNormalize() {
        assertEquals(ClusterPanelGeometry.STYLE_PLAIN, ClusterPanelGeometry.styleName("plain"));
        assertEquals(ClusterPanelGeometry.STYLE_THEME, ClusterPanelGeometry.styleName("pill"));
        assertEquals(ClusterPanelGeometry.STYLE_THEME, ClusterPanelGeometry.styleName("glow"));
        assertEquals(ClusterPanelGeometry.STYLE_THEME, ClusterPanelGeometry.styleName("theme"));
        assertEquals(ClusterPanelGeometry.STYLE_THEME, ClusterPanelGeometry.styleName(null));

        assertEquals(ClusterPanelGeometry.TRAFFIC_SIZE_NORMAL,
                ClusterPanelGeometry.trafficScaleName("normal"));
        assertEquals(ClusterPanelGeometry.TRAFFIC_SIZE_XLARGE,
                ClusterPanelGeometry.trafficScaleName("xlarge"));
        assertEquals(ClusterPanelGeometry.TRAFFIC_SIZE_LARGE,
                ClusterPanelGeometry.trafficScaleName("unknown"));
        assertEquals(0.80f, ClusterPanelGeometry.trafficScaleFactor("normal"), 1e-6);
        assertEquals(1.00f, ClusterPanelGeometry.trafficScaleFactor("large"), 1e-6);
        assertEquals(1.22f, ClusterPanelGeometry.trafficScaleFactor("xlarge"), 1e-6);
    }
}
