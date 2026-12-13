package xyz.i4o.uni.launcher.core;

/** An explicit player never silently falls back to another application's session. */
public final class MediaSourcePolicy {
    public static final String BLUETOOTH_PACKAGE = "com.android.bluetooth";
    public static final String OEM_MEDIACENTER_PACKAGE = "ecarx.xsf.mediacenter";

    public static boolean isBluetoothSource(String pkg) {
        return BLUETOOTH_PACKAGE.equals(pkg);
    }

    /** IP753 media-center IDs for USB, FM, AM and the second USB slot. */
    public static boolean isNativeCarOnlySource(int type) {
        return type == 1 || type == 3 || type == 4 || type == 7;
    }

    public static boolean canResumeOnlineAtBoot(String saved, String candidate, String ownPackage,
            boolean wasPlaying, boolean readyToPlay, boolean competingPlayback) {
        return wasPlaying && readyToPlay && !competingPlayback
                && isOnlineSource(saved, ownPackage) && saved.equals(candidate)
                && !"com.tencent.wecarflow".equals(saved);
    }

    /** Any real media player other than Bluetooth, the OEM mediacenter proxy, or the launcher itself. */
    public static boolean isOnlineSource(String pkg, String ownPackage) {
        if (pkg == null || pkg.isEmpty()) return false;
        if (BLUETOOTH_PACKAGE.equals(pkg) || OEM_MEDIACENTER_PACKAGE.equals(pkg)) return false;
        return ownPackage == null || !ownPackage.equals(pkg);
    }

    /** True when the user explicitly locked a specific non-Bluetooth player in settings. */
    public static boolean isExplicitOnline(String preferred, String ownPackage) {
        return preferred != null && !preferred.isEmpty() && !"auto".equals(preferred)
                && isOnlineSource(preferred, ownPackage);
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
        boolean locked=preferred!=null&&!preferred.isEmpty()&&!"auto".equals(preferred);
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
        if (!onlineSessionExists) return true;
        return bluetoothActivelyPlaying;
    }

    private static boolean allowed(String pkg, boolean excludeBluetooth) {
        return !excludeBluetooth || !BLUETOOTH_PACKAGE.equals(pkg);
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
