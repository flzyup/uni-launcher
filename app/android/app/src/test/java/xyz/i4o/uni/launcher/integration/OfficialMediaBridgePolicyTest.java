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
        assertFalse(MediaSourcePolicy.isOnlineSource("com.tencent.wecarflow", "xyz.i4o.uni.launcher"));
        assertFalse(MediaSourcePolicy.isOnlineSource("com.ecarx.multimedia", "xyz.i4o.uni.launcher"));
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
        // Online paused/switching tracks + background BT tick -> keep online lock when an online session exists
        assertFalse(MediaSourcePolicy.shouldReleaseOnlineLock(true, false, true, false, true, false));

        // Bluetooth lock releases when an online player is actively playing and BT is idle
        assertTrue(MediaSourcePolicy.shouldReleaseBluetoothLock(true, false, true, false, false));
        assertFalse(MediaSourcePolicy.shouldReleaseBluetoothLock(true, true, true, false, false));
        assertFalse(MediaSourcePolicy.shouldReleaseBluetoothLock(true, false, true, true, false));
        assertFalse(MediaSourcePolicy.shouldReleaseBluetoothLock(true, false, true, false, true));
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

    @Test
    public void coldBootClaimsInitialPausedSourceAndPublishesBluetoothUnlessOemOwnsIt() {
        // Cold boot: wecarflow is not running (focusOwner is empty / oemSource == 0) -> do not yield BT.
        assertFalse(OfficialMediaBridge.shouldYieldBluetooth(false, "", 0));
        assertFalse(OfficialMediaBridge.shouldYieldBluetooth(false, "xyz.i4o.uni.launcher", 2));
        // If user opened OEM BT or wecarflow holds focus -> yield cleanly.
        assertTrue(OfficialMediaBridge.shouldYieldBluetooth(true, "", 0));
        assertTrue(OfficialMediaBridge.shouldYieldBluetooth(false, "com.tencent.wecarflow", 2));

        // Cold boot initial registration while paused must claim focus when no OEM client owns MediaCenter.
        assertTrue(OfficialMediaBridge.shouldClaimOnPublish(false, true, "", "xyz.i4o.uni.launcher", 0));
        assertTrue(OfficialMediaBridge.shouldClaimOnPublish(false, true, "null", "xyz.i4o.uni.launcher", -1));
        assertFalse(OfficialMediaBridge.shouldClaimOnPublish(false, true, "com.tencent.wecarflow", "xyz.i4o.uni.launcher", 2));
        assertFalse(OfficialMediaBridge.shouldClaimOnPublish(false, false, "", "xyz.i4o.uni.launcher", 0));
        assertTrue(OfficialMediaBridge.shouldClaimOnPublish(true, false, "com.tencent.wecarflow", "xyz.i4o.uni.launcher", 2));
    }

    @Test
    public void usbSourcePolicyRecognizesUsbAndBlocksGlobalRelayDuringOnlineLock() {
        assertTrue(MediaSourcePolicy.isUsbSource(1));
        assertTrue(MediaSourcePolicy.isUsbSource(7));
        assertFalse(MediaSourcePolicy.isUsbSource(2));
        assertFalse(MediaSourcePolicy.isUsbSource(6));

        assertTrue(MediaSourcePolicy.isOemUsbPlayback(1, "com.tencent.wecarflow"));
        assertTrue(MediaSourcePolicy.isOemUsbPlayback(7, ""));
        assertTrue(MediaSourcePolicy.isOemUsbPlayback(0, "com.tencent.wecarflow"));
        assertFalse(MediaSourcePolicy.isOemUsbPlayback(2, "com.tencent.wecarflow"));
        assertFalse(MediaSourcePolicy.isOemUsbPlayback(3, "com.tencent.wecarflow"));
        assertFalse(MediaSourcePolicy.isOemUsbPlayback(6, "com.tencent.wecarflow"));

        assertFalse(MediaSourcePolicy.shouldAllowGlobalKeyRelay("com.netease.cloudmusic.iot", false, "xyz.i4o.uni.launcher"));
        assertFalse(MediaSourcePolicy.shouldAllowGlobalKeyRelay("com.android.bluetooth", true, "xyz.i4o.uni.launcher"));
        assertFalse(MediaSourcePolicy.shouldAllowGlobalKeyRelay("", true, "xyz.i4o.uni.launcher"));
        assertTrue(MediaSourcePolicy.shouldAllowGlobalKeyRelay("com.android.bluetooth", false, "xyz.i4o.uni.launcher"));
    }

    @Test
    public void onlineSwitchFromUsbPausesOemAndRejectsNativeEchoPreemption() {
        // Switching to online from USB (1/7), Radio (3/4), native BT (2), or active OEM playback must trigger OEM pause.
        assertTrue(MediaSourcePolicy.shouldPauseOemSourceOnOnlineSwitch(1, false, false, false));
        assertTrue(MediaSourcePolicy.shouldPauseOemSourceOnOnlineSwitch(7, false, false, false));
        assertTrue(MediaSourcePolicy.shouldPauseOemSourceOnOnlineSwitch(3, false, false, false));
        assertTrue(MediaSourcePolicy.shouldPauseOemSourceOnOnlineSwitch(4, false, false, false));
        assertTrue(MediaSourcePolicy.shouldPauseOemSourceOnOnlineSwitch(2, true, false, false));
        assertTrue(MediaSourcePolicy.shouldPauseOemSourceOnOnlineSwitch(-1, false, true, false));
        assertTrue(MediaSourcePolicy.shouldPauseOemSourceOnOnlineSwitch(-1, false, false, true));
        assertFalse(MediaSourcePolicy.shouldPauseOemSourceOnOnlineSwitch(6, false, false, false));
        assertFalse(MediaSourcePolicy.shouldPauseOemSourceOnOnlineSwitch(-1, false, false, false));

        // USB/Radio and the wecarflow container stay ignored for the whole online lock.
        // Bluetooth is only ignored inside the short echo window.
        assertTrue(MediaSourcePolicy.shouldIgnoreNativeSourceOnOnlineSwitch(1, true, true));
        assertTrue(MediaSourcePolicy.shouldIgnoreNativeSourceOnOnlineSwitch(7, true, true));
        assertTrue(MediaSourcePolicy.shouldIgnoreNativeSourceOnOnlineSwitch(0, true, false));
        assertTrue(MediaSourcePolicy.shouldIgnoreNativeSourceOnOnlineSwitch(2, true, true));
        assertTrue(MediaSourcePolicy.shouldIgnoreNativeSourceOnOnlineSwitch(3, true, true));
        assertTrue(MediaSourcePolicy.shouldIgnoreNativeSourceOnOnlineSwitch(4, true, true));
        assertTrue(MediaSourcePolicy.shouldIgnoreNativeSourceOnOnlineSwitch(1, true, false));
        assertFalse(MediaSourcePolicy.shouldIgnoreNativeSourceOnOnlineSwitch(2, true, false));
        assertFalse(MediaSourcePolicy.shouldIgnoreNativeSourceOnOnlineSwitch(6, true, true));
        assertFalse(MediaSourcePolicy.shouldIgnoreNativeSourceOnOnlineSwitch(1, false, true));
        assertFalse(MediaSourcePolicy.shouldIgnoreNativeSourceOnOnlineSwitch(0, false, true));

        // Active OEM USB/Radio playback during the entire online lock must be preempted back,
        // while Bluetooth is only defended inside the switch grace window.
        assertTrue(MediaSourcePolicy.shouldDefendOnlineAgainstOemPlayback(
                true, true, true, true, 1, "com.tencent.wecarflow"));
        assertTrue(MediaSourcePolicy.shouldDefendOnlineAgainstOemPlayback(
                true, true, true, true, 0, "com.tencent.wecarflow"));
        assertTrue(MediaSourcePolicy.shouldDefendOnlineAgainstOemPlayback(
                true, true, true, true, 3, "com.tencent.wecarflow"));
        assertTrue(MediaSourcePolicy.shouldDefendOnlineAgainstOemPlayback(
                true, false, true, true, 1, "com.tencent.wecarflow"));
        assertTrue(MediaSourcePolicy.shouldDefendOnlineAgainstOemPlayback(
                true, false, true, true, 0, "com.tencent.wecarflow"));
        assertTrue(MediaSourcePolicy.shouldDefendOnlineAgainstOemPlayback(
                true, true, true, true, 2, "com.android.bluetooth"));
        assertFalse(MediaSourcePolicy.shouldDefendOnlineAgainstOemPlayback(
                true, false, true, true, 2, "com.android.bluetooth"));
        assertFalse(MediaSourcePolicy.shouldDefendOnlineAgainstOemPlayback(
                true, true, true, false, 1, "com.tencent.wecarflow"));
        assertFalse(MediaSourcePolicy.shouldDefendOnlineAgainstOemPlayback(
                false, true, true, true, 1, "com.tencent.wecarflow"));

        assertTrue(MediaSourcePolicy.isCompetingOemPackage("com.tencent.wecarflow"));
        assertTrue(MediaSourcePolicy.isCompetingOemPackage("com.ecarx.multimedia"));
        assertTrue(MediaSourcePolicy.isCompetingOemPackage("com.android.bluetooth"));
        assertFalse(MediaSourcePolicy.isCompetingOemPackage("com.netease.cloudmusic.iot"));

        assertTrue(MediaSourcePolicy.isOemUsbPlayback(0, "com.ecarx.multimedia"));
        assertTrue(OfficialMediaBridge.isOemMediaClient("com.ecarx.multimedia"));
        assertTrue(MediaSourcePolicy.canFallbackToBluetoothSession("bluetooth", true, false));
        assertTrue(MediaSourcePolicy.canFallbackToBluetoothSession("bluetooth", false, true));
        assertFalse(MediaSourcePolicy.canFallbackToBluetoothSession("bluetooth", false, false));
        assertFalse(MediaSourcePolicy.canFallbackToBluetoothSession("usb", true, true));
        assertEquals(MediaSourcePolicy.ECARX_MULTIMEDIA_PACKAGE,
                MediaSourcePolicy.nativeSourcePackages("bluetooth")[1]);
        assertEquals(MediaSourcePolicy.ECARX_MULTIMEDIA_PACKAGE,
                MediaSourcePolicy.nativeSourcePackages("usb")[1]);
        assertTrue(java.util.Arrays.asList(MediaSourcePolicy.nativeSourcePackages("radio"))
                .contains(MediaSourcePolicy.ECARX_MULTIMEDIA_PACKAGE));

        // AudioFocus preemption only fires when Online is locked, not playing, and OEM/BT audio is active.
        assertTrue(MediaSourcePolicy.shouldPreemptOemAudioFocus(true, false, false, true));
        assertFalse(MediaSourcePolicy.shouldPreemptOemAudioFocus(true, false, true, true));
        assertFalse(MediaSourcePolicy.shouldPreemptOemAudioFocus(true, true, false, true));
        assertFalse(MediaSourcePolicy.shouldPreemptOemAudioFocus(false, false, false, true));
        assertFalse(MediaSourcePolicy.shouldPreemptOemAudioFocus(true, false, false, false));
    }

    @Test
    public void internalPauseAllowsUnknownFocusOwnerForOemTakeoverButSkipsSelfOnlineClient() {
        assertTrue(OfficialMediaBridge.shouldSendInternalPause(
                false, OfficialMediaBridge.ONLINE, "", false, -1, "", "xyz.i4o.uni.launcher", false));
        // Registered on ONLINE while AllPlaybackInfo still points to OEM USB -> pause OEM.
        assertTrue(OfficialMediaBridge.shouldSendInternalPause(
                true, OfficialMediaBridge.ONLINE, "", true, 1, "com.tencent.wecarflow",
                "xyz.i4o.uni.launcher", true));
        // Registered on ONLINE and AllPlaybackInfo already switched to ONLINE (ours) -> skip so we don't pause ourselves.
        assertFalse(OfficialMediaBridge.shouldSendInternalPause(
                true, OfficialMediaBridge.ONLINE, "", true, 6, "",
                "xyz.i4o.uni.launcher", true));
        // Registered on BLUETOOTH on IP753 where focusOwner is unknown ("") -> allow explicit takeover pause.
        assertTrue(OfficialMediaBridge.shouldSendInternalPause(
                true, OfficialMediaBridge.BLUETOOTH, "", false, -1, "",
                "xyz.i4o.uni.launcher", true));
        assertFalse(OfficialMediaBridge.shouldSendInternalPause(
                true, OfficialMediaBridge.BLUETOOTH, "", false, -1, "",
                "xyz.i4o.uni.launcher", false));
    }

    @Test
    public void coldBootOnlineResumeSupportsNeteaseAndRejectsCompetingOrNonOnline() {
        // NetEase IoT 6.2.81 publishes actions=0 while paused/stopped/idle; adapterSupported allows resume.
        assertTrue(MediaSourcePolicy.canResumeOnlinePlayerState(2, 0L, true));
        assertTrue(MediaSourcePolicy.canResumeOnlinePlayerState(1, 0L, true));
        assertTrue(MediaSourcePolicy.canResumeOnlinePlayerState(0, 0L, true));
        // Standard players declare ACTION_PLAY or ACTION_PLAY_PAUSE.
        assertTrue(MediaSourcePolicy.canResumeOnlinePlayerState(2, 1L << 2, false));
        assertTrue(MediaSourcePolicy.canResumeOnlinePlayerState(2, 1L << 9, false));
        assertFalse(MediaSourcePolicy.canResumeOnlinePlayerState(2, 0L, false));
        assertFalse(MediaSourcePolicy.canResumeOnlinePlayerState(3, 1L << 2, true));

        // Cold launch on boot only fires when Online was saved, autoPlay enabled, not yet launched, and idle.
        assertTrue(MediaSourcePolicy.shouldColdLaunchBootOnline(
                DimMediaBridge.SOURCE_ONLINE, DimMediaBridge.SOURCE_ONLINE,
                "com.netease.cloudmusic.iot", "xyz.i4o.uni.launcher", true, false, false));
        assertFalse(MediaSourcePolicy.shouldColdLaunchBootOnline(
                DimMediaBridge.SOURCE_BLUETOOTH, DimMediaBridge.SOURCE_ONLINE,
                "com.netease.cloudmusic.iot", "xyz.i4o.uni.launcher", true, false, false));
        assertFalse(MediaSourcePolicy.shouldColdLaunchBootOnline(
                DimMediaBridge.SOURCE_ONLINE, DimMediaBridge.SOURCE_ONLINE,
                "com.netease.cloudmusic.iot", "xyz.i4o.uni.launcher", false, false, false));
        assertFalse(MediaSourcePolicy.shouldColdLaunchBootOnline(
                DimMediaBridge.SOURCE_ONLINE, DimMediaBridge.SOURCE_ONLINE,
                "com.netease.cloudmusic.iot", "xyz.i4o.uni.launcher", true, true, false));
        assertFalse(MediaSourcePolicy.shouldColdLaunchBootOnline(
                DimMediaBridge.SOURCE_ONLINE, DimMediaBridge.SOURCE_ONLINE,
                "com.netease.cloudmusic.iot", "xyz.i4o.uni.launcher", true, false, true));
    }
}
