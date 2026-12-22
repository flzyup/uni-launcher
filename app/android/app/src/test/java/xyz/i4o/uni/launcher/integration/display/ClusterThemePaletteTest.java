package xyz.i4o.uni.launcher.integration.display;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertTrue;

import org.junit.Test;

public final class ClusterThemePaletteTest {
    @Test
    public void resolvesAllFourDesktopSkinsAndSyncsRadius() {
        ClusterThemePalette.Theme nocturne =
                ClusterThemePalette.resolve("nocturne", "mint", "", 25f);
        assertEquals("nocturne", nocturne.skin);
        assertEquals(25f, nocturne.radiusDp, 1e-6);
        assertEquals(0xFF19F0CB, nocturne.accent);

        ClusterThemePalette.Theme glass =
                ClusterThemePalette.resolve("blueGlass", "blue", "", 24f);
        assertEquals("blueGlass", glass.skin);
        assertEquals(0xFF4DA3FF, glass.accent);
        assertTrue((glass.bgStart >>> 24) < 0x30); // Liquid glass stays very translucent.

        ClusterThemePalette.Theme classic =
                ClusterThemePalette.resolve("classic", "amber", "", 20f);
        assertEquals("classic", classic.skin);
        assertEquals(0xFFFF9E3D, classic.accent);
        assertTrue(classic.diagonal);

        ClusterThemePalette.Theme zero =
                ClusterThemePalette.resolve("zeroEdge", "rose", "", 28f);
        assertEquals("zeroEdge", zero.skin);
        assertEquals(0f, zero.radiusDp, 1e-6);
        assertEquals(0f, zero.radiusPx(2f), 1e-6);
    }

    @Test
    public void parsesSavedDesignJsonAndCustomHex() {
        String json = "{\"preferences\":{\"themeStyle\":\"blueGlass\",\"palette\":\"custom\",\"custom\":\"#33AAFF\",\"radius\":18}}";
        ClusterThemePalette.Theme theme = ClusterThemePalette.fromSavedDesignJson(json);
        assertEquals("blueGlass", theme.skin);
        assertEquals(0xFF33AAFF, theme.accent);
        assertEquals(18f, theme.radiusDp, 1e-6);
    }
}
