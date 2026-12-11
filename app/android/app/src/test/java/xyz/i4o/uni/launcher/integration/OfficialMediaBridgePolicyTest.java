package xyz.i4o.uni.launcher.integration;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNotEquals;
import static org.junit.Assert.assertTrue;

import org.junit.Test;
import xyz.i4o.uni.launcher.core.MediaSourcePolicy;

/**
 * Verifies playlist/playback push invalidation rules and Bluetooth vs Online
 * cluster source isolation on {@link OfficialMediaBridge} and {@link MediaSourcePolicy}.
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

    @Test
    public void onlineSourceIncludesAllThirdPartyPlayersExceptBluetoothAndProxy() {
        assertTrue(MediaSourcePolicy.isOnlineSource("com.netease.cloudmusic", "xyz.i4o.uni.launcher"));
        assertTrue(MediaSourcePolicy.isOnlineSource("com.kugou.android.auto", "xyz.i4o.uni.launcher"));
        assertTrue(MediaSourcePolicy.isOnlineSource("cn.toside.music.mobile", "xyz.i4o.uni.launcher"));
        assertFalse(MediaSourcePolicy.isOnlineSource("com.android.bluetooth", "xyz.i4o.uni.launcher"));
        assertFalse(MediaSourcePolicy.isOnlineSource("ecarx.xsf.mediacenter", "xyz.i4o.uni.launcher"));
        assertFalse(MediaSourcePolicy.isOnlineSource("xyz.i4o.uni.launcher", "xyz.i4o.uni.launcher"));
        assertTrue(MediaSourcePolicy.isExplicitOnline("com.kugou.android.auto", "xyz.i4o.uni.launcher"));
        assertFalse(MediaSourcePolicy.isExplicitOnline("auto", "xyz.i4o.uni.launcher"));
        assertFalse(MediaSourcePolicy.isExplicitOnline("com.android.bluetooth", "xyz.i4o.uni.launcher"));
    }

    @Test
    public void excludeBluetoothPreventsRandomBtHijackWhenOnlineLocked() {
        String[] pkgs = {"com.android.bluetooth", "com.kugou.android.auto"};
        boolean[] playing = {true, false};
        boolean[] hasMeta = {true, true};
        boolean[] current = {false, true};

        // Without online lock, actively playing BT wins in auto mode.
        assertEquals(0, MediaSourcePolicy.selectSessions("auto", "com.kugou.android.auto",
                pkgs, playing, hasMeta, current, false));
        // With online lock (cluster selected ONLINE), BT is strictly ignored and online player stays selected.
        assertEquals(1, MediaSourcePolicy.selectSessions("auto", "com.kugou.android.auto",
                pkgs, playing, hasMeta, current, true));

        // Even if only BT exists while online is locked, do not select BT.
        assertEquals(-1, MediaSourcePolicy.selectSessions("auto", "",
                new String[]{"com.android.bluetooth"},
                new boolean[]{true}, new boolean[]{true}, new boolean[]{false}, true));

        // Empty ecarx.xsf.mediacenter proxy must NEVER be selected over nothing when BT is excluded.
        assertEquals(-1, MediaSourcePolicy.selectSessions("auto", "",
                new String[]{"com.android.bluetooth", "ecarx.xsf.mediacenter"},
                new boolean[]{true, false}, new boolean[]{true, false}, new boolean[]{false, false}, true));
    }

    @Test
    public void onlineLockReleasesWhenNoOnlineSessionOrUserSwitchesToBluetooth() {
        // Online actively playing -> keep lock even if BT ticks playing
        assertFalse(MediaSourcePolicy.shouldReleaseOnlineLock(true, false, true, true, true, false));
        // Inside 4s online switch grace window -> keep lock while BT finishes pausing
        assertFalse(MediaSourcePolicy.shouldReleaseOnlineLock(true, false, true, false, true, true));
        // Online paused + BT paused metadata tick -> keep lock
        assertFalse(MediaSourcePolicy.shouldReleaseOnlineLock(true, false, true, false, false, false));
        // Explicit online player locked in settings -> never auto-release
        assertFalse(MediaSourcePolicy.shouldReleaseOnlineLock(true, true, false, false, true, false));
        // Auto mode + no online session exists -> release immediately so BT isn't trapped
        assertTrue(MediaSourcePolicy.shouldReleaseOnlineLock(true, false, false, false, false, false));
        // Auto mode + online paused + BT actively playing outside grace -> release lock
        assertTrue(MediaSourcePolicy.shouldReleaseOnlineLock(true, false, true, false, true, false));
    }

    @Test
    public void internalMediaCenterControlMapsVerifiedTransactionCodes() {
        assertEquals(OfficialMediaBridge.INTERNAL_TX_PLAY, OfficialMediaBridge.internalTransactionFor("play"));
        assertEquals(OfficialMediaBridge.INTERNAL_TX_PAUSE, OfficialMediaBridge.internalTransactionFor("pause"));
        assertEquals(OfficialMediaBridge.INTERNAL_TX_NEXT, OfficialMediaBridge.internalTransactionFor("next"));
        assertEquals(OfficialMediaBridge.INTERNAL_TX_PREVIOUS, OfficialMediaBridge.internalTransactionFor("previous"));
        assertEquals(-1, OfficialMediaBridge.internalTransactionFor("seek"));
    }

    @Test
    public void bridgeRejectsBluetoothSampleAndDefendsOnlineFocus() {
        assertTrue(OfficialMediaBridge.shouldRejectSample(true, OfficialMediaBridge.BLUETOOTH));
        assertFalse(OfficialMediaBridge.shouldRejectSample(true, OfficialMediaBridge.ONLINE));
        assertFalse(OfficialMediaBridge.shouldRejectSample(false, OfficialMediaBridge.BLUETOOTH));

        assertTrue(OfficialMediaBridge.shouldDefendOnline(true, OfficialMediaBridge.ONLINE, true, false));
        assertTrue(OfficialMediaBridge.shouldDefendOnline(false, OfficialMediaBridge.ONLINE, true, true));
        assertFalse(OfficialMediaBridge.shouldDefendOnline(false, OfficialMediaBridge.BLUETOOTH, true, true));

        // Even if focusOwner still mentions our package, if OEM source type drifted to BT (2), reclaim!
        assertTrue(OfficialMediaBridge.shouldReclaimOnline(
                true, OfficialMediaBridge.ONLINE, "xyz.i4o.uni.launcher", "xyz.i4o.uni.launcher",
                OfficialMediaBridge.BLUETOOTH));
        assertFalse(OfficialMediaBridge.shouldReclaimOnline(
                true, OfficialMediaBridge.ONLINE, "xyz.i4o.uni.launcher", "xyz.i4o.uni.launcher",
                OfficialMediaBridge.ONLINE));
        assertTrue(OfficialMediaBridge.shouldReclaimOnline(
                true, OfficialMediaBridge.ONLINE, "com.android.bluetooth", "xyz.i4o.uni.launcher",
                OfficialMediaBridge.ONLINE));
    }
}
