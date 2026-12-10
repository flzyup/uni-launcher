package xyz.i4o.uni.launcher.integration;

import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNotEquals;
import static org.junit.Assert.assertTrue;

import org.junit.Test;

/**
 * Verifies playlist/playback push invalidation rules on {@link OfficialMediaBridge}
 * so delayed album artwork updates push to both OEM playlist and playback state.
 */
public final class OfficialMediaBridgePolicyTest {
    @Test
    public void delayedArtworkPushesBothPlaylistAndPlayback() {
        assertTrue(OfficialMediaBridge.shouldPushPlaylist(false, true, false));
        assertTrue(OfficialMediaBridge.shouldPushPlayback(false, false, false, true));
    }

    @Test
    public void focusAcquirePushesBothPlaylistAndPlayback() {
        assertTrue(OfficialMediaBridge.shouldPushPlaylist(false, false, true));
        assertTrue(OfficialMediaBridge.shouldPushPlayback(false, false, true, false));
    }

    @Test
    public void steadyTickDoesNotRepushPlaylistOrPlayback() {
        assertFalse(OfficialMediaBridge.shouldPushPlaylist(false, false, false));
        assertFalse(OfficialMediaBridge.shouldPushPlayback(false, false, false, false));
        assertTrue(OfficialMediaBridge.shouldPushPlayback(true, false, false, false));
    }

    @Test
    public void artworkVersionProducesDistinctCacheFileName() {
        String initial = OfficialMediaBridge.artworkFileName("Song\u0000Artist\u00001", 1);
        String arrived = OfficialMediaBridge.artworkFileName("Song\u0000Artist\u00001", 2);
        assertNotEquals(initial, arrived);
    }
}
