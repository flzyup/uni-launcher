package xyz.i4o.uni.launcher.overlay;

import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** Bounded window-state snapshot for an external foreground package and OEM CarNavigationBar.
 *
 * <p>With uninstall-safe navigation policy (no {@code Settings.Global.policy_control}), Android 9
 * {@code PhoneWindowManager} hides {@code CarNavigationBar} only when the focused window sets
 * {@link android.view.View#SYSTEM_UI_FLAG_HIDE_NAVIGATION} ({@code 0x2}). Apps such as NetEase
 * Cloud Music 6.2.81 request {@code 0x1500} ({@code LAYOUT_STABLE | LAYOUT_FULLSCREEN |
 * IMMERSIVE_STICKY}, without {@code HIDE_NAVIGATION}), which leaves {@code CarNavigationBar}
 * showing; treating those flags as immersive hides UNI Global Dock and exposes the OEM bar.
 */
public final class ImmersiveWindowState {
    private static final Pattern WINDOW = Pattern.compile("(?m)^  Window #\\d+ Window\\{([^ }]+)([^\\n]*)");
    private static final Pattern FLAGS = Pattern.compile("mSystemUiVisibility=0x([0-9a-fA-F]+)");
    private static final Pattern DISPLAY = Pattern.compile("mDisplayId=(\\d+)");
    private static final Pattern FOCUS = Pattern.compile("mCurrentFocus=Window\\{([^ }]+)");
    private static final Pattern FRAME = Pattern.compile("mFrame=\\[(-?\\d+),(-?\\d+)\\]\\[(-?\\d+),(-?\\d+)\\]");
    private static final long HIDE_NAVIGATION = 0x2L;

    public final boolean known;
    public final boolean immersive;
    public final boolean appReady;
    public final boolean splashActive;
    public final boolean navBarVisible;
    public final int navBarTop;

    private ImmersiveWindowState(
            boolean known,
            boolean immersive,
            boolean appReady,
            boolean splashActive,
            boolean navBarVisible,
            int navBarTop) {
        this.known = known;
        this.immersive = immersive;
        this.appReady = appReady;
        this.splashActive = splashActive;
        this.navBarVisible = navBarVisible;
        this.navBarTop = navBarTop;
    }

    public static ImmersiveWindowState unknown() {
        return new ImmersiveWindowState(false, false, false, false, false, -1);
    }

    public static ImmersiveWindowState normal() {
        return new ImmersiveWindowState(true, false, false, false, false, -1);
    }

    public static ImmersiveWindowState parse(String dump, String pkg) {
        return parse(dump, null, pkg);
    }

    public static ImmersiveWindowState parse(String appDump, String navBarDump, String pkg) {
        boolean navVisible = false;
        int navTop = -1;
        String navSource = navBarDump != null && !navBarDump.isEmpty() ? navBarDump : appDump;
        if (navSource != null && !navSource.isEmpty()) {
            Matcher navWindows = WINDOW.matcher(navSource);
            while (navWindows.find()) {
                String header = navWindows.group(2);
                int begin = navWindows.end();
                Matcher next = WINDOW.matcher(navSource);
                boolean foundNext = next.find(begin);
                String block = navSource.substring(begin, foundNext ? next.start() : navSource.length());
                if (!header.contains("CarNavigationBar") && !block.contains("ty=NAVIGATION_BAR ")) {
                    continue;
                }
                Matcher display = DISPLAY.matcher(block);
                if (display.find() && !"0".equals(display.group(1))) continue;
                Matcher frame = FRAME.matcher(block);
                if (frame.find()) {
                    try {
                        navTop = Integer.parseInt(frame.group(2));
                    } catch (NumberFormatException ignored) {
                    }
                }
                boolean shown = block.contains("isOnScreen=true")
                        || block.contains("Surface: shown=true")
                        || (block.contains("isVisible=true") && !block.contains("Surface: shown=false"));
                if (shown) navVisible = true;
                break;
            }
        }

        if (appDump == null || pkg == null || pkg.isEmpty()) {
            return navTop >= 0 || navVisible
                    ? new ImmersiveWindowState(false, false, false, false, navVisible, navTop)
                    : unknown();
        }

        Matcher focus = FOCUS.matcher(appDump);
        String focused = focus.find() ? focus.group(1) : "";
        Matcher windows = WINDOW.matcher(appDump);
        Boolean firstHide = null;
        Boolean focusedHide = null;
        boolean appReady = false;
        boolean splashActive = false;

        while (windows.find()) {
            String id = windows.group(1);
            String header = windows.group(2);
            int begin = windows.end();
            Matcher next = WINDOW.matcher(appDump);
            boolean foundNext = next.find(begin);
            String block = appDump.substring(begin, foundNext ? next.start() : appDump.length());
            if (!block.contains("package=" + pkg + " ") && !block.contains("package=" + pkg + "\n")) continue;
            Matcher display = DISPLAY.matcher(block);
            if (!display.find() || !"0".equals(display.group(1))) continue;

            boolean isStarting = header.contains("Splash Screen ") || block.contains("ty=APPLICATION_STARTING");
            boolean onScreen = block.contains("isOnScreen=true");
            boolean visible = block.contains("mViewVisibility=0x0 ");
            boolean ready = block.contains("isReadyForDisplay()=true");

            if (isStarting) {
                if (onScreen || visible) splashActive = true;
                continue;
            }
            if (!visible || !onScreen) continue;
            if (ready || !block.contains("isReadyForDisplay()=")) {
                appReady = true;
            }

            Matcher flags = FLAGS.matcher(block);
            if (!flags.find()) continue;
            boolean hide = (Long.parseLong(flags.group(1), 16) & HIDE_NAVIGATION) != 0L;
            if (id.equals(focused)) {
                focusedHide = hide;
            } else if (firstHide == null) {
                firstHide = hide;
            }
        }

        Boolean resolvedHide = focusedHide != null ? focusedHide : firstHide;
        if (resolvedHide == null) {
            return new ImmersiveWindowState(false, false, appReady, splashActive, navVisible, navTop);
        }
        // Keep immersive strictly tied to HIDE_NAVIGATION (0x2): transient CarNavigationBar
        // reveals on bottom-bezel swipe-up must not flip an immersive app like Jimu Music
        // out of immersive mode, while navBarVisible still lets GlobalDockService cover the
        // transient OEM bar beneath the transient UNI dock.
        return new ImmersiveWindowState(true, resolvedHide, appReady, splashActive, navVisible, navTop);
    }
}
