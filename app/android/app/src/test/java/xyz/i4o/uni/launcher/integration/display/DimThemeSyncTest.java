package xyz.i4o.uni.launcher.integration.display;

import static org.junit.Assert.assertEquals;

import org.junit.Test;

public class DimThemeSyncTest {
    @Test
    public void constantsMatchVerifiedIp753AdapterApi() {
        assertEquals(0x22040100, DimThemeSync.DM_FUNC_DIM_THEME_SYNC_DRIVEMODE);
        assertEquals(0x22040200, DimThemeSync.DM_FUNC_DIM_THEME_SET);
        assertEquals(0x00000000, DimThemeSync.DIM_THEME_SET_OFF);
        assertEquals(0x22040201, DimThemeSync.DIM_THEME_SET_RED);
        assertEquals(0x22040202, DimThemeSync.DIM_THEME_SET_GOLD);
        assertEquals(0x22040203, DimThemeSync.DIM_THEME_SET_BLUE);
    }

    @Test
    public void normalizesModesAndThemesWithTwinDialDefault() {
        assertEquals(DimThemeSync.MODE_TWIN_DIAL, DimThemeSync.normalizeMode(null));
        assertEquals(DimThemeSync.MODE_TWIN_DIAL, DimThemeSync.normalizeMode("unknown"));
        assertEquals(DimThemeSync.MODE_MEGA_DIAL, DimThemeSync.normalizeMode("megaDial"));
        assertEquals(DimThemeSync.MODE_SCREENSAVER, DimThemeSync.normalizeMode("screensaver"));

        assertEquals(DimThemeSync.DIM_THEME_SET_GOLD, DimThemeSync.dimThemeValue("gold"));
        assertEquals(DimThemeSync.DIM_THEME_SET_BLUE, DimThemeSync.dimThemeValue("blue"));
        assertEquals(DimThemeSync.DIM_THEME_SET_RED, DimThemeSync.dimThemeValue("red"));
        assertEquals(DimThemeSync.DIM_THEME_SET_OFF, DimThemeSync.dimThemeValue("driveMode"));
    }

    @Test
    public void clampsOffsetsScalesAndRightSlotsPerMode() {
        assertEquals(-0.12f, DimThemeSync.clampOffset(-1f), 1e-6f);
        assertEquals(0.12f, DimThemeSync.clampOffset(1f), 1e-6f);
        assertEquals(0f, DimThemeSync.clampOffset(Float.NaN), 1e-6f);

        assertEquals(0.80f, DimThemeSync.clampScale(0.2f), 1e-6f);
        assertEquals(1.15f, DimThemeSync.clampScale(2.0f), 1e-6f);
        assertEquals(1.00f, DimThemeSync.clampScale(Float.NaN), 1e-6f);

        assertEquals("trip", DimThemeSync.normalizeRightSlot("gmeter", DimThemeSync.MODE_TWIN_DIAL));
        assertEquals("telemetry", DimThemeSync.normalizeRightSlot("trip", DimThemeSync.MODE_MEGA_DIAL));
        assertEquals("gmeter", DimThemeSync.normalizeRightSlot("gmeter", DimThemeSync.MODE_MEGA_DIAL));
        assertEquals("lyrics", DimThemeSync.normalizeRightSlot("lyrics", DimThemeSync.MODE_MEGA_DIAL));
        assertEquals("tpms", DimThemeSync.normalizeRightSlot("tpms", DimThemeSync.MODE_TWIN_DIAL));
        assertEquals("green", DimThemeSync.normalizeTheme("green"));
        assertEquals("carbon", DimThemeSync.normalizeWallpaper(null));
        assertEquals("desktop", DimThemeSync.normalizeWallpaper("desktop"));
        assertEquals("radial", DimThemeSync.normalizeSpectrumStyle(null));
        assertEquals("horizon", DimThemeSync.normalizeSpectrumStyle("horizon"));

        assertEquals(DimThemeSync.NAV_HUD, DimThemeSync.normalizeNavFusionMode(null));
        assertEquals(DimThemeSync.NAV_HUD, DimThemeSync.normalizeNavFusionMode("invalid"));
        assertEquals(DimThemeSync.NAV_INSET, DimThemeSync.normalizeNavFusionMode("inset"));
        assertEquals(DimThemeSync.NAV_BACKDROP, DimThemeSync.normalizeNavFusionMode("backdrop"));
        assertEquals(DimThemeSync.NAV_OFF, DimThemeSync.normalizeNavFusionMode("off"));
    }
}
