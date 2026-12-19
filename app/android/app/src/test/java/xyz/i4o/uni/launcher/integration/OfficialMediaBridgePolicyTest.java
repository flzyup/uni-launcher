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

        assertEquals(6, MediaSourcePolicy.uiCarSourceType(-1, true, 6, "com.tencent.wecarflow", "", "com.tencent.wecarflow"));
        assertEquals(6, MediaSourcePolicy.uiCarSourceType(-1, true, 0, "com.tencent.wecarflow", "", "com.tencent.wecarflow"));
        assertEquals(1, MediaSourcePolicy.uiCarSourceType(-1, true, 0, "com.tencent.wecarflow", "/storage/usb/song.mp3", "com.tencent.wecarflow"));
        assertEquals(1, MediaSourcePolicy.uiCarSourceType(1, true, 6, "com.tencent.wecarflow", "", "com.tencent.wecarflow"));
        assertEquals(6, MediaSourcePolicy.uiCarSourceType(-1, false, -1, "", "", "com.tencent.wecarflow"));
        assertEquals(-1, MediaSourcePolicy.uiCarSourceType(-1, true, 6, "com.tencent.wecarflow", "", "com.netease.cloudmusic.iot"));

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

    @Test
    public void coldBootBluetoothWaitsForPlayableStateAndDoesNotInterruptAnotherSource() {
        long play = android.media.session.PlaybackState.ACTION_PLAY;
        long toggle = android.media.session.PlaybackState.ACTION_PLAY_PAUSE;
        int paused = android.media.session.PlaybackState.STATE_PAUSED;
        assertTrue(MediaSourcePolicy.canResumeBluetoothAtBoot(true, paused, play, false));
        assertTrue(MediaSourcePolicy.canResumeBluetoothAtBoot(true,
                android.media.session.PlaybackState.STATE_STOPPED, toggle, false));
        assertFalse(MediaSourcePolicy.canResumeBluetoothAtBoot(false, paused, play, false));
        assertFalse(MediaSourcePolicy.canResumeBluetoothAtBoot(true, paused, play, true));
        assertFalse(MediaSourcePolicy.canResumeBluetoothAtBoot(true, paused, 0L, false));
        assertFalse(MediaSourcePolicy.canResumeBluetoothAtBoot(true,
                android.media.session.PlaybackState.STATE_NONE, play, false));
        assertFalse(MediaSourcePolicy.canResumeBluetoothAtBoot(true,
                android.media.session.PlaybackState.STATE_CONNECTING, play, false));
    }

    @Test
    public void telecomIsExcludedEvenIfMarkedAsPlayingOrPreviouslySelected() {
        String telecom = "com.android.server.telecom";
        String own = "xyz.i4o.uni.launcher";
        assertFalse(MediaSourcePolicy.isOnlineSource(telecom, own));
        assertFalse(MediaSourcePolicy.shouldAllowGlobalKeyRelay(telecom, false, own));
        assertFalse(MediaSourcePolicy.shouldColdLaunchBootOnline(
                DimMediaBridge.SOURCE_ONLINE, DimMediaBridge.SOURCE_ONLINE, telecom, own, true, false, false));
        assertEquals(1, MediaSourcePolicy.selectSessions(telecom, telecom,
                new String[]{telecom, "com.netease.cloudmusic.iot"},
                new boolean[]{true, false}, new boolean[]{true, true}, new boolean[]{true, false}));
        assertEquals(-1, MediaSourcePolicy.selectSessions("auto", telecom,
                new String[]{telecom}, new boolean[]{true}, new boolean[]{true}, new boolean[]{true}));
    }

    @Test
    public void yieldsWhenCurrentOnlinePlayerOrThirdPartyBridgeAlreadyOwnsMediaCenter() {
        String own = "xyz.i4o.uni.launcher";
        String jimu = "com.uestcit.jimu.music";
        String lx = "cn.toside.music.mobile";

        // Same online player natively registered in ecarx.xsf.mediacenter (e.g. 积木音乐)
        assertTrue(OfficialMediaBridge.isExternalOnlineClientActive(
                OfficialMediaBridge.ONLINE, jimu, "演员", "薛之谦",
                "", own, true, OfficialMediaBridge.ONLINE, false, jimu, "演员", "薛之谦", false));
        assertTrue(OfficialMediaBridge.isExternalOnlineClientActive(
                OfficialMediaBridge.ONLINE, jimu, "演员", "薛之谦",
                "", own, true, OfficialMediaBridge.ONLINE, true, jimu, "演员", "薛之谦", true));

        // Third-party MediaCenter bridge (MusicBridge / HY) holding ONLINE focus
        assertTrue(OfficialMediaBridge.isExternalOnlineClientActive(
                OfficialMediaBridge.ONLINE, lx, "稻香", "周杰伦",
                "", own, true, OfficialMediaBridge.ONLINE, true, "com.ecarx.musicbridge", "稻香", "周杰伦", false));
        assertTrue(OfficialMediaBridge.isExternalOnlineClientActive(
                OfficialMediaBridge.ONLINE, lx, "稻香", "周杰伦",
                "com.hyphp.hywebview", own, false, -1, false, "", "", "", false));

        // Unknown external client mirroring the exact same track on ONLINE
        assertTrue(OfficialMediaBridge.isExternalOnlineClientActive(
                OfficialMediaBridge.ONLINE, lx, "稻香", "周杰伦",
                "", own, true, OfficialMediaBridge.ONLINE, false, "com.custom.bridge", "稻香", "周杰伦", false));

        // Anonymous bridge (empty pkg) actively playing the SAME track on ONLINE before UNI has claimed
        assertTrue(OfficialMediaBridge.isExternalOnlineClientActive(
                OfficialMediaBridge.ONLINE, lx, "稻香", "周杰伦",
                "", own, true, OfficialMediaBridge.ONLINE, true, "", "稻香", "周杰伦", false));
        // Stale empty-pkg cache from a previous UNI process with a DIFFERENT track must NOT block UNI from claiming
        assertFalse(OfficialMediaBridge.isExternalOnlineClientActive(
                OfficialMediaBridge.ONLINE, lx, "稻香", "周杰伦",
                "", own, true, OfficialMediaBridge.ONLINE, true, "", "灿之", "陈鸿宇", false));
        // Stale empty-pkg cache from a previous UNI process even on the SAME track is recognized by UNI's artwork URI
        assertFalse(OfficialMediaBridge.isExternalOnlineClientActive(
                OfficialMediaBridge.ONLINE, lx, "稻香", "周杰伦",
                "", own, true, OfficialMediaBridge.ONLINE, true, "", "稻香", "周杰伦",
                "content://xyz.i4o.uni.launcher.artwork/cover_12345.png", false));
        // Once UNI itself already claimed ONLINE and pkg is empty, do NOT mistake UNI's own state for an external client
        assertFalse(OfficialMediaBridge.isExternalOnlineClientActive(
                OfficialMediaBridge.ONLINE, lx, "稻香", "周杰伦",
                "", own, true, OfficialMediaBridge.ONLINE, true, "", "稻香", "周杰伦", true));

        // Switching from a paused native client (jimu) to a different unregistered player (lx) -> take over
        assertFalse(OfficialMediaBridge.isExternalOnlineClientActive(
                OfficialMediaBridge.ONLINE, lx, "稻香", "周杰伦",
                "", own, true, OfficialMediaBridge.ONLINE, false, jimu, "演员", "薛之谦", false));

        // OEM Bluetooth / USB / FM or wecarflow is NEVER treated as an external online client
        assertFalse(OfficialMediaBridge.isExternalOnlineClientActive(
                OfficialMediaBridge.ONLINE, jimu, "演员", "薛之谦",
                "", own, true, OfficialMediaBridge.BLUETOOTH, true, "com.android.bluetooth", "演员", "薛之谦", false));
        assertFalse(OfficialMediaBridge.isExternalOnlineClientActive(
                OfficialMediaBridge.ONLINE, jimu, "演员", "薛之谦",
                "", own, true, OfficialMediaBridge.ONLINE, true, "com.tencent.wecarflow", "演员", "薛之谦", false));

        // On IP753 (focusOwner==""), once UNI has claimed ONLINE and AllPlaybackInfo confirms ONLINE,
        // keepalive must NOT spam requestPlay every 10s; if source drifted to BT/USB, it still reclaims.
        assertFalse(OfficialMediaBridge.shouldReclaimOnline(
                true, OfficialMediaBridge.ONLINE, "", own, OfficialMediaBridge.ONLINE, true));
        assertTrue(OfficialMediaBridge.shouldReclaimOnline(
                true, OfficialMediaBridge.ONLINE, "", own, OfficialMediaBridge.BLUETOOTH, true));
        assertTrue(OfficialMediaBridge.shouldReclaimOnline(
                true, OfficialMediaBridge.ONLINE, "", own, OfficialMediaBridge.ONLINE, false));
    }

    @Test
    public void wecarflowAsSelectedOnlineSourceYieldsMediaCenterAndIsNotSuppressed() {
        String own = "xyz.i4o.uni.launcher";
        String wecarflow = MediaSourcePolicy.WECARFLOW_PACKAGE;
        String netease = "com.netease.cloudmusic.iot";

        // When wecarflow itself is the selected sampleSource, UNI must yield MediaCenter so
        // requestPlay() does not cause ecarx.xsf.mediacenter to send onPause() back to wecarflow.
        assertTrue(OfficialMediaBridge.isExternalOnlineClientActive(
                OfficialMediaBridge.ONLINE, wecarflow, "如果累了就回故乡", "江川Kael",
                "", own, false, -1, false, "", "", "", false));
        assertTrue(OfficialMediaBridge.isExternalOnlineClientActive(
                OfficialMediaBridge.ONLINE, wecarflow, "如果累了就回故乡", "江川Kael",
                "", own, true, OfficialMediaBridge.ONLINE, true, wecarflow, "如果累了就回故乡", "江川Kael", false));

        // Selectable online sources include built-in OEM multimedia without altering isOnlineSource().
        assertFalse(MediaSourcePolicy.isOnlineSource(wecarflow, own));
        assertTrue(MediaSourcePolicy.isSelectableOnlineSource(wecarflow, own));
        assertTrue(MediaSourcePolicy.isSelectableOnlineSource(netease, own));
        assertFalse(MediaSourcePolicy.isSelectableOnlineSource("com.android.bluetooth", own));
        assertTrue(MediaSourcePolicy.isExplicitSelectableOnline(wecarflow, own));
        assertFalse(MediaSourcePolicy.isExplicitSelectableOnline("auto", own));

        // Suppression policy:
        // 1. wecarflow selected for Online Music -> never suppress 爱趣听 (sourceType=6), still suppress USB/Radio.
        assertFalse(MediaSourcePolicy.shouldSuppressOemMultimedia(true, true, false, false, 6));
        assertTrue(MediaSourcePolicy.shouldSuppressOemMultimedia(true, true, false, false, 1));
        assertTrue(MediaSourcePolicy.shouldSuppressOemMultimedia(true, true, false, false, 3));
        // 2. Explicit third-party online locked (NetEase) -> suppress wecarflow online/USB/container.
        assertTrue(MediaSourcePolicy.shouldSuppressOemMultimedia(true, false, true, false, 6));
        assertTrue(MediaSourcePolicy.shouldSuppressOemMultimedia(true, false, true, false, 1));
        assertTrue(MediaSourcePolicy.shouldSuppressOemMultimedia(true, false, true, false, 0));
        // 3. Auto mode with third-party switch in flight -> suppress wecarflow.
        assertTrue(MediaSourcePolicy.shouldSuppressOemMultimedia(true, false, false, true, 6));
        // 4. Auto mode, no third-party switch in flight -> manual 爱趣听 (6) allowed; USB (1/0) still suppressed.
        assertFalse(MediaSourcePolicy.shouldSuppressOemMultimedia(true, false, false, false, 6));
        assertTrue(MediaSourcePolicy.shouldSuppressOemMultimedia(true, false, false, false, 1));
        assertTrue(MediaSourcePolicy.shouldSuppressOemMultimedia(true, false, false, false, 0));
        // 5. Not online-locked -> never suppress.
        assertFalse(MediaSourcePolicy.shouldSuppressOemMultimedia(false, false, true, true, 1));
    }
}
