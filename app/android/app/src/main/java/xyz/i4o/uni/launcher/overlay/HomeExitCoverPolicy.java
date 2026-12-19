package xyz.i4o.uni.launcher.overlay;

/**
 * Pure decision rules for returning from an external app to the UNI desktop.
 *
 * <p>On Android 9 the OEM {@code CarNavigationBar} keeps sliding out for ~300ms after the UNI
 * desktop regains focus. The global dock window sits above it, so any frame where the dock is
 * transparent (desktop in front, {@code hostCoversDock=true}) or the top bridge is gone lets the
 * transparent OEM bar show through. These rules keep the dock opaque and the bridge in place
 * until {@code CarNavigationBar} is confirmed hidden.
 */
public final class HomeExitCoverPolicy {
    private HomeExitCoverPolicy() {}

    /**
     * Whether a desktop return must arm the home-exit cover.
     *
     * @param coverAlreadyActive      a previous home-exit cover is still running
     * @param oemNavBarVisible        the last window read saw CarNavigationBar shown
     * @param swipeCoverActive        an immersive-app swipe-up cover is still running
     * @param transientDockVisible    the dock is temporarily revealed over an immersive app
     * @param bridgeVisible           the OEM top-strip bridge is currently on screen
     * @param externalForeground      an external (non-UNI) app was last reported in front
     * @param immersive               that external app hides the navigation bar itself
     * @param hostVisible             the UNI desktop is already resumed
     */
    public static boolean shouldArmHomeExitCover(
            boolean coverAlreadyActive,
            boolean oemNavBarVisible,
            boolean swipeCoverActive,
            boolean transientDockVisible,
            boolean bridgeVisible,
            boolean externalForeground,
            boolean immersive,
            boolean hostVisible) {
        if (coverAlreadyActive || oemNavBarVisible || swipeCoverActive
                || transientDockVisible || bridgeVisible) {
            return true;
        }
        // Window reads are polled; a quick open -> Home may beat the first read. A non-immersive
        // external app always shows CarNavigationBar, so assume it is visible.
        if (externalForeground && !immersive) return true;
        return !hostVisible && !immersive;
    }

    /**
     * Whether the global dock may go transparent and let the desktop show through.
     * Never while the home-exit cover runs: CarNavigationBar would show through the dock.
     */
    public static boolean hostCoversDock(
            boolean hostVisible,
            boolean hostNavigationIntruding,
            int hostContentHeightPx,
            int dockBottomPx,
            boolean homeExitCoverActive) {
        if (!hostVisible || hostNavigationIntruding || homeExitCoverActive) return false;
        return hostContentHeightPx <= 0 || hostContentHeightPx >= dockBottomPx;
    }
}
