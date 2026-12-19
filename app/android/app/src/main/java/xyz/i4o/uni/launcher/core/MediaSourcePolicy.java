package xyz.i4o.uni.launcher.core;

/** An explicit player never silently falls back to another application's session. */
public final class MediaSourcePolicy {
    public static final String BLUETOOTH_PACKAGE = "com.android.bluetooth";
    public static final String OEM_MEDIACENTER_PACKAGE = "ecarx.xsf.mediacenter";
    public static final String WECARFLOW_PACKAGE = "com.tencent.wecarflow";
    public static final String ECARX_MULTIMEDIA_PACKAGE = "com.ecarx.multimedia";

    public static boolean isBluetoothSource(String pkg) {
        return BLUETOOTH_PACKAGE.equals(pkg);
    }

    public static boolean isCallSession(String pkg) {
        return "com.android.server.telecom".equals(pkg);
    }

    /** True for built-in car OEM multimedia container apps (wecarflow or legacy ecarx.multimedia). */
    public static boolean isOemMultimediaPackage(String pkg) {
        return WECARFLOW_PACKAGE.equals(pkg) || ECARX_MULTIMEDIA_PACKAGE.equals(pkg);
    }

    /** True for non-online OEM/car-owned media packages that compete with Online Music. */
    public static boolean isCompetingOemPackage(String pkg) {
        return isBluetoothSource(pkg) || isOemMultimediaPackage(pkg);
    }

    /** IP753 media-center IDs for USB, FM, AM and the second USB slot. */
    public static boolean isNativeCarOnlySource(int type) {
        return type == 1 || type == 3 || type == 4 || type == 7;
    }

    /** IP753 media-center IDs for USB (1) and USB2 (7). */
    public static boolean isUsbSource(int type) {
        return type == 1 || type == 7;
    }

    /** Accepts OEM MediaCenter playback samples belonging to USB rather than BT/FM/AM/Online. */
    public static boolean isOemUsbPlayback(int sourceType, String packageName) {
        if (isUsbSource(sourceType)) return true;
        return sourceType == 0 && isOemMultimediaPackage(packageName);
    }

    /**
     * Minus-one / dock source chip for the currently selected session.
     * 爱趣听 online playback often reports container type 0; a local USB file
     * is the type-0 case that still carries a media path.
     */
    public static int uiCarSourceType(
            int clusterLock,
            boolean oemAvailable,
            int oemSourceType,
            String oemPackage,
            String oemMediaPath,
            String selectedPackage) {
        if (isNativeCarOnlySource(clusterLock) || clusterLock == 2 || clusterLock == 6) {
            return clusterLock;
        }
        if (!isOemMultimediaPackage(selectedPackage)) return clusterLock;
        if (oemAvailable) {
            if (isUsbSource(oemSourceType) || oemSourceType == 2
                    || oemSourceType == 3 || oemSourceType == 4) {
                return oemSourceType;
            }
            if (oemSourceType == 6) return 6;
            if (oemSourceType == 0) {
                boolean usbFile = oemMediaPath != null && !oemMediaPath.isEmpty();
                if (usbFile && isOemMultimediaPackage(oemPackage)) return 1;
                return 6;
            }
        }
        return 6;
    }

    /** Ordered OEM package candidates for launching native media sources when TransitionActivity is absent. */
    public static String[] nativeSourcePackages(String source) {
        if ("radio".equals(source)) {
            return new String[]{
                WECARFLOW_PACKAGE,
                "com.geely.radio",
                "com.geely.localradio",
                "com.ecarx.radio",
                ECARX_MULTIMEDIA_PACKAGE,
            };
        }
        if ("bluetooth".equals(source) || "usb".equals(source)) {
            return new String[]{WECARFLOW_PACKAGE, ECARX_MULTIMEDIA_PACKAGE};
        }
        return new String[0];
    }

    /** True when tapping Bluetooth without TransitionActivity can switch directly to the BT MediaSession. */
    public static boolean canFallbackToBluetoothSession(
            String source, boolean hasBluetoothSession, boolean oemBluetoothActive) {
        return "bluetooth".equals(source) && (hasBluetoothSession || oemBluetoothActive);
    }

    /** Never inject global hardware media keys when an online source or online lock is active. */
    public static boolean shouldAllowGlobalKeyRelay(String pkg, boolean onlineLocked, String ownPackage) {
        if (onlineLocked || isCallSession(pkg)) return false;
        return !isOnlineSource(pkg, ownPackage);
    }

    public static boolean canResumeOnlineAtBoot(String saved, String candidate, String ownPackage,
            boolean wasPlaying, boolean readyToPlay, boolean competingPlayback) {
        return wasPlaying && readyToPlay && !competingPlayback
                && isOnlineSource(saved, ownPackage) && saved.equals(candidate)
                && !isOemMultimediaPackage(saved);
    }

    /** True when a cold-booted online session (including NetEase IoT actions=0) can accept play. */
    public static boolean canResumeOnlinePlayerState(int playbackState, long actions, boolean adapterSupported) {
        if (playbackState != 2 /* STATE_PAUSED */
                && playbackState != 1 /* STATE_STOPPED */
                && playbackState != 0 /* STATE_NONE */) {
            return false;
        }
        return adapterSupported || (actions & ((1L << 2) /* ACTION_PLAY */ | (1L << 9) /* ACTION_PLAY_PAUSE */)) != 0;
    }

    public static boolean canResumeBluetoothAtBoot(boolean wasPlaying, int playbackState, long actions,
            boolean competingPlayback) {
        // The AVRCP session can exist before the phone has provided a playback state.
        return wasPlaying && !competingPlayback && playbackState != 0 /* STATE_NONE */
                && canResumeOnlinePlayerState(playbackState, actions, false);
    }

    /** True when cold boot should restore/auto-play the last saved online music player. */
    public static boolean shouldColdLaunchBootOnline(
            int savedSourceType,
            int onlineSourceType,
            String savedOnlinePackage,
            String ownPackage,
            boolean bootResumeAllowed,
            boolean alreadyLaunched,
            boolean competingPlayback) {
        return bootResumeAllowed
                && !alreadyLaunched
                && !competingPlayback
                && savedSourceType == onlineSourceType
                && isOnlineSource(savedOnlinePackage, ownPackage);
    }

    /** Any real online media player other than Bluetooth, OEM car proxy/container, or the launcher itself. */
    public static boolean isOnlineSource(String pkg, String ownPackage) {
        if (pkg == null || pkg.isEmpty()) return false;
        if (isBluetoothSource(pkg) || isCallSession(pkg)
                || OEM_MEDIACENTER_PACKAGE.equals(pkg)
                || isOemMultimediaPackage(pkg)) return false;
        return ownPackage == null || !ownPackage.equals(pkg);
    }

    /** True when the user explicitly locked a specific non-Bluetooth player in settings. */
    public static boolean isExplicitOnline(String preferred, String ownPackage) {
        return preferred != null && !preferred.isEmpty() && !"auto".equals(preferred)
                && isOnlineSource(preferred, ownPackage);
    }

    /** True for any player selectable under Online Music, including built-in 爱趣听 (wecarflow). */
    public static boolean isSelectableOnlineSource(String pkg, String ownPackage) {
        return isOnlineSource(pkg, ownPackage) || isOemMultimediaPackage(pkg);
    }

    /** True when the user explicitly locked a third-party or built-in OEM online player. */
    public static boolean isExplicitSelectableOnline(String preferred, String ownPackage) {
        return preferred != null && !preferred.isEmpty() && !"auto".equals(preferred)
                && isSelectableOnlineSource(preferred, ownPackage);
    }

    /**
     * True when OEM multimedia (wecarflow/ecarx.multimedia) playback should be suppressed as a
     * competing source while Online Music is locked.
     *
     * <p>USB (1/7), Radio (3/4), and legacy wecarflow container (0) are suppressed unless
     * wecarflow itself is explicitly serving Online Music (sourceType == 6). When the user
     * chooses wecarflow under Online Music—or manually plays 爱趣听 in auto mode without a
     * third-party online switch in flight—we must not pause wecarflow.
     */
    public static boolean shouldSuppressOemMultimedia(
            boolean onlineLocked,
            boolean oemOnlineSelected,
            boolean explicitThirdPartyOnline,
            boolean onlineSwitchInFlight,
            int oemSourceType) {
        if (!onlineLocked) return false;
        if (oemOnlineSelected) {
            return isNativeCarOnlySource(oemSourceType);
        }
        if (isNativeCarOnlySource(oemSourceType) || oemSourceType == 0) return true;
        return explicitThirdPartyOnline || onlineSwitchInFlight;
    }

    /** Session-level selection: never merge two tokens merely because their package matches. */
    public static int selectSessions(String preferred, String last, String[] packages,
            boolean[] playing, boolean[] hasMetadata, boolean[] current) {
        return selectSessions(preferred, last, packages, playing, hasMetadata, current, false);
    }

    /**
     * Session-level selection with optional Bluetooth exclusion when the instrument cluster
     * or user explicitly locked Online Music (non-Bluetooth).
     */
    public static int selectSessions(String preferred, String last, String[] packages,
            boolean[] playing, boolean[] hasMetadata, boolean[] current, boolean excludeBluetooth) {
        int n=packages.length;
        if(playing.length!=n||hasMetadata.length!=n||current.length!=n)return -1;
        boolean locked=preferred!=null&&!preferred.isEmpty()&&!"auto".equals(preferred)&&!isCallSession(preferred);
        if(locked){
            if(excludeBluetooth&&BLUETOOTH_PACKAGE.equals(preferred))return -1;
            for(int i=0;i<n;i++)if(preferred.equals(packages[i])&&playing[i])return i;
            for(int i=0;i<n;i++)if(preferred.equals(packages[i])&&hasMetadata[i]&&current[i])return i;
            for(int i=0;i<n;i++)if(preferred.equals(packages[i])&&hasMetadata[i])return i;
            for(int i=0;i<n;i++)if(preferred.equals(packages[i]))return i;
            return -1;
        }
        for(int i=0;i<n;i++)if(allowed(packages[i],excludeBluetooth)&&playing[i]&&!OEM_MEDIACENTER_PACKAGE.equals(packages[i]))return i;
        for(int i=0;i<n;i++)if(allowed(packages[i],excludeBluetooth)&&current[i]&&hasMetadata[i])return i;
        for(int i=0;i<n;i++)if(allowed(packages[i],excludeBluetooth)&&current[i]&&!OEM_MEDIACENTER_PACKAGE.equals(packages[i]))return i;
        if(last!=null&&!last.isEmpty()&&allowed(last,excludeBluetooth))
            for(int i=0;i<n;i++)if(last.equals(packages[i])&&hasMetadata[i])return i;
        for(int i=0;i<n;i++)if(allowed(packages[i],excludeBluetooth)&&playing[i])return i;
        for(int i=0;i<n;i++)if(allowed(packages[i],excludeBluetooth)&&hasMetadata[i]&&!OEM_MEDIACENTER_PACKAGE.equals(packages[i]))return i;
        for(int i=0;i<n;i++)if(allowed(packages[i],excludeBluetooth)&&current[i])return i;
        if(last!=null&&!last.isEmpty()&&!OEM_MEDIACENTER_PACKAGE.equals(last)&&allowed(last,excludeBluetooth)){
            boolean onlyEmptyProxy=n>0;
            for(int i=0;i<n;i++){
                if(!allowed(packages[i],excludeBluetooth))continue;
                if(!OEM_MEDIACENTER_PACKAGE.equals(packages[i])||playing[i]||hasMetadata[i])onlyEmptyProxy=false;
            }
            if(onlyEmptyProxy)return -1;
        }
        for(int i=0;i<n;i++)if(allowed(packages[i],excludeBluetooth)&&!OEM_MEDIACENTER_PACKAGE.equals(packages[i]))return i;
        for(int i=0;i<n;i++)if(allowed(packages[i],excludeBluetooth)&&(playing[i]||hasMetadata[i]))return i;
        return -1;
    }

    /**
     * Decide whether an automatic cluster ONLINE lock should be released so an active
     * Bluetooth session is not trapped behind an empty OEM proxy.
     */
    public static boolean shouldReleaseOnlineLock(
            boolean clusterLockedOnline,
            boolean explicitOnlinePreferred,
            boolean onlineSessionExists,
            boolean onlineActivelyPlaying,
            boolean bluetoothActivelyPlaying,
            boolean withinOnlineSwitchGrace) {
        if (!clusterLockedOnline || explicitOnlinePreferred) return false;
        if (withinOnlineSwitchGrace || onlineActivelyPlaying) return false;
        return !onlineSessionExists;
    }

    /**
     * Decide whether an automatic cluster BLUETOOTH lock should be released when
     * an online player starts actively playing while Bluetooth is idle.
     */
    public static boolean shouldReleaseBluetoothLock(
            boolean clusterLockedBluetooth,
            boolean explicitBluetoothPreferred,
            boolean onlineActivelyPlaying,
            boolean bluetoothActivelyPlaying,
            boolean withinBluetoothSwitchGrace) {
        if (!clusterLockedBluetooth || explicitBluetoothPreferred) return false;
        if (withinBluetoothSwitchGrace || bluetoothActivelyPlaying) return false;
        return onlineActivelyPlaying;
    }

    /**
     * True when switching to Online Music must trigger the OEM internal pause
     * channel so car-owned USB/Radio/Bluetooth playback stops cleanly.
     */
    public static boolean shouldPauseOemSourceOnOnlineSwitch(
            int clusterSourceLock,
            boolean nativeBluetoothOwned,
            boolean oemBtActive,
            boolean oemPlaying) {
        return isNativeCarOnlySource(clusterSourceLock)
                || nativeBluetoothOwned
                || oemBtActive
                || oemPlaying;
    }

    /**
     * Ignore OEM source-selection callbacks while Online Music stays locked.
     * USB (1/7), the wecarflow container (source type 0) and FM/AM keep coming
     * back after the short settle window; following them hands the cluster to USB.
     * Bluetooth is only ignored inside that window, so a later cluster BT tap
     * still counts as the user's choice.
     */
    public static boolean shouldIgnoreNativeSourceOnOnlineSwitch(
            int sourceType,
            boolean onlineLocked,
            boolean withinOnlineSwitchEchoGuard) {
        if (!onlineLocked) return false;
        if (sourceType == 2) return withinOnlineSwitchEchoGuard;
        return sourceType == 0 || isNativeCarOnlySource(sourceType);
    }

    /**
     * True if OEM USB/Radio playback stays active or bounces back during Online lock, or
     * if Bluetooth bounces back during the short online switch grace window.
     */
    public static boolean shouldDefendOnlineAgainstOemPlayback(
            boolean onlineLocked,
            boolean withinOnlineGrace,
            boolean oemAvailable,
            boolean oemPlaying,
            int oemSourceType,
            String oemPackage) {
        if (!onlineLocked || !oemAvailable || !oemPlaying) return false;
        if (isNativeCarOnlySource(oemSourceType) || isOemUsbPlayback(oemSourceType, oemPackage)) {
            return true;
        }
        return withinOnlineGrace && oemSourceType == 2;
    }

    /**
     * True when Online Music is locked without an actively playing online player and competing
     * OEM/BT audio is active, so temporarily requesting AUDIOFOCUS_GAIN stops the OEM stream.
     */
    public static boolean shouldPreemptOemAudioFocus(
            boolean onlineLocked,
            boolean nativeOemOwned,
            boolean onlineActivelyPlaying,
            boolean competingAudioActive) {
        return onlineLocked && !nativeOemOwned && !onlineActivelyPlaying && competingAudioActive;
    }

    private static boolean allowed(String pkg, boolean excludeBluetooth) {
        return !isCallSession(pkg) && (!excludeBluetooth || !isBluetoothSource(pkg));
    }
    public static int select(String preferred,String[] packages,boolean[] playing){
        return select(preferred, "", packages, playing);
    }
    public static int select(String preferred,String last,String[] packages,boolean[] playing){
        if(packages.length!=playing.length)return -1;
        if(preferred!=null&&!preferred.isEmpty()&&!"auto".equals(preferred)){
            int first=-1;for(int i=0;i<packages.length;i++)if(preferred.equals(packages[i])){if(playing[i])return i;if(first<0)first=i;}
            return first;
        }
        for(int i=0;i<packages.length;i++)if(playing[i]&&!"ecarx.xsf.mediacenter".equals(packages[i]))return i;
        if(last!=null&&!last.isEmpty())for(int i=0;i<packages.length;i++)if(last.equals(packages[i]))return i;
        for(int i=0;i<packages.length;i++)if(playing[i])return i;
        for(int i=0;i<packages.length;i++)if("ecarx.xsf.mediacenter".equals(packages[i]))return i;
        return packages.length==0?-1:0;
    }
}
