package xyz.i4o.uni.launcher.core;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;

import org.junit.Test;

import xyz.i4o.uni.launcher.integration.lyrics.LyricCatalog;

/**
 * Verifies {@link OemMediaMetadata} title/lyric separation for built-in OEM multimedia
 * containers (e.g. {@code com.tencent.wecarflow} / 爱趣听) and QQ catalogue mapping.
 */
public final class OemMediaMetadataTest {
    private static final String WECARFLOW = MediaSourcePolicy.WECARFLOW_PACKAGE;
    private static final String NETEASE = "com.netease.cloudmusic.iot";

    @Test
    public void wecarflowPrefersDisplayTitleAndExtractsInlineLyricFromRawTitle() {
        String rawTitle = "长大了由不得";
        String displayTitle = "如果累了就回故乡 (烟嗓男版)";

        assertEquals(displayTitle, OemMediaMetadata.resolveTitle(WECARFLOW, rawTitle, displayTitle));
        assertEquals(rawTitle, OemMediaMetadata.resolveInlineLyric(WECARFLOW, rawTitle, displayTitle));

        // When DISPLAY_TITLE is missing, fall back to raw TITLE without treating it as a lyric.
        assertEquals("稻香", OemMediaMetadata.resolveTitle(WECARFLOW, "稻香", ""));
        assertEquals("", OemMediaMetadata.resolveInlineLyric(WECARFLOW, "稻香", ""));

        // When raw TITLE equals DISPLAY_TITLE (e.g. intro / instrumental), inline lyric stays empty.
        assertEquals("稻香", OemMediaMetadata.resolveTitle(WECARFLOW, "稻香", "稻香"));
        assertEquals("", OemMediaMetadata.resolveInlineLyric(WECARFLOW, "稻香", "稻香"));
    }

    @Test
    public void thirdPartyPlayersPreferRawTitleAndNeverExtractInlineLyric() {
        assertEquals("演员", OemMediaMetadata.resolveTitle(NETEASE, "演员", "Display Override"));
        assertEquals("Fallback", OemMediaMetadata.resolveTitle(NETEASE, "", "Fallback"));
        assertEquals("", OemMediaMetadata.resolveInlineLyric(NETEASE, "演员", "Display Override"));
    }

    @Test
    public void sameTrackMatchesNormalizedTitleAndCompatibleArtist() {
        assertTrue(OemMediaMetadata.sameTrack(
                "如果累了就回故乡 (烟嗓男版)", "江川Kael",
                " 如果累了就回故乡 (烟嗓男版) ", "江川kael"));
        assertTrue(OemMediaMetadata.sameTrack("稻香", "周杰伦", "稻香", ""));
        assertFalse(OemMediaMetadata.sameTrack("稻香", "周杰伦", "青花瓷", "周杰伦"));
        assertFalse(OemMediaMetadata.sameTrack("稻香", "周杰伦", "稻香", "薛之谦"));
        assertFalse(OemMediaMetadata.sameTrack("", "周杰伦", "", "周杰伦"));
    }

    @Test
    public void wecarflowMapsToQqLyricCatalogProvider() {
        assertEquals(LyricCatalog.QQ, LyricCatalog.providerForPackage(WECARFLOW));
        assertEquals(LyricCatalog.QQ, LyricCatalog.providerForPackage("COM.TENCENT.WECARFLOW"));
    }
}
