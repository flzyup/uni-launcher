package xyz.i4o.uni.launcher.integration;

import android.app.Activity;
import android.content.SharedPreferences;
import android.os.Looper;
import android.view.View;
import java.lang.ref.WeakReference;
import xyz.i4o.uni.launcher.GlobalDockService;
import xyz.i4o.uni.launcher.overlay.SystemNavigationPolicy;

/**
 * Per-window immersive navigation controller for UNI's host Activity.
 *
 * <p>Uses only window-scoped {@link View#setSystemUiVisibility(int)} flags (plus {@code STATUS_BAR}
 * transient-reveal disable bits when granted) so no OS-wide {@code Settings.Global.policy_control}
 * rule ever survives service death or package uninstall.
 */
public final class NavigationChrome {
    private static final long INTRUSION_RECHECK_MS=450L;
    private static final int MAX_INTRUSION_RECHECKS=10;
    private static volatile WeakReference<NavigationChrome> activeHost=new WeakReference<>(null);

    private final Activity activity;
    private final SharedPreferences prefs;
    private Boolean statusBarGrantedCache;
    private boolean listenerInstalled;
    private volatile boolean lastIntruding;
    private int intrusionRechecks;
    private final Runnable recheckIntrusion=this::pollIntrusionUntilCleared;

    public NavigationChrome(Activity activity, SharedPreferences prefs) {
        this.activity=activity;
        this.prefs=prefs;
        activeHost=new WeakReference<>(this);
    }

    /** Re-align the active host window's SystemUI flags when navigation preferences or dock state change. */
    public static void refreshActiveHost() {
        NavigationChrome host=activeHost.get();
        if (host==null || host.activity.isFinishing() || host.activity.isDestroyed()) return;
        host.activity.runOnUiThread(() -> {
            if (!host.activity.isFinishing() && !host.activity.isDestroyed()) host.apply();
        });
    }

    /**
     * True while OEM {@code CarNavigationBar} is transiently or forcibly visible above the active
     * host window (e.g. carryover transient reveal from a 3rd-party app or IME {@code mForcingShowNavBar}),
     * so {@link GlobalDockService} paints an opaque dock backdrop instead of letting the OEM bar bleed through.
     */
    public static boolean isHostNavigationIntruding() {
        NavigationChrome host=activeHost.get();
        if (host==null || host.activity.isFinishing() || host.activity.isDestroyed()) return false;
        android.view.Window window=host.activity.getWindow();
        View decor=window!=null ? window.getDecorView() : null;
        if (decor==null) return false;
        boolean expectHidden=host.currentExpectHidden();
        boolean intruding=SystemNavigationPolicy.isSystemNavigationIntruding(
            decor.getWindowSystemUiVisibility(), expectHidden);
        if (Looper.myLooper()==Looper.getMainLooper()) {
            if (intruding) {
                host.lastIntruding=true;
                host.scheduleIntrusionRecheck(decor);
            } else if (host.lastIntruding) {
                host.lastIntruding=false;
                host.intrusionRechecks=0;
                decor.removeCallbacks(host.recheckIntrusion);
            }
        }
        return intruding;
    }

    private boolean statusBarGranted() {
        if (statusBarGrantedCache==null) {
            statusBarGrantedCache=SystemNavigationPolicy.statusBarGranted(activity);
        }
        return statusBarGrantedCache;
    }

    private boolean currentExpectHidden() {
        return prefs.getBoolean("hideNavigation", false)
            || SystemNavigationPolicy.isEffectivelyHidden(activity, prefs);
    }

    private int computeDesiredFlags(boolean systemNavHidden, boolean hide) {
        // UNI's own host Activity always renders navigation/settings controls (either via
        // GlobalDockService or its inline fallback BottomDock) and its window flags only apply
        // while MainActivity itself holds focus, so suppress OEM edge reveal whenever hiding is on.
        boolean suppressTransient=SystemNavigationPolicy.shouldSuppressTransientNavigation(
            systemNavHidden,
            statusBarGranted(),
            true);
        return SystemNavigationPolicy.desiredWindowSystemUiVisibility(hide, suppressTransient);
    }

    private void installVisibilityListener(View decor) {
        if (listenerInstalled) return;
        listenerInstalled=true;
        decor.setOnSystemUiVisibilityChangeListener(visibility -> {
            if (activity.isFinishing() || activity.isDestroyed()) return;
            boolean systemNavHidden=SystemNavigationPolicy.isEffectivelyHidden(activity, prefs);
            boolean hide=prefs.getBoolean("hideNavigation", false) || systemNavHidden;
            int want=computeDesiredFlags(systemNavHidden, hide);
            if (decor.getSystemUiVisibility()!=want) {
                decor.setSystemUiVisibility(want);
            }
            syncIntrusionState(decor, hide);
        });
        decor.getViewTreeObserver().addOnWindowFocusChangeListener(hasFocus -> {
            if (activity.isFinishing() || activity.isDestroyed()) {
                SystemNavigationPolicy.syncStatusBarService(activity, prefs, false);
                return;
            }
            SystemNavigationPolicy.syncStatusBarService(
                activity,
                prefs,
                hasFocus || xyz.i4o.uni.launcher.GlobalDockService.isTransitionShieldArmed());
        });
        decor.addOnAttachStateChangeListener(new View.OnAttachStateChangeListener() {
            @Override public void onViewAttachedToWindow(View v) {}
            @Override public void onViewDetachedFromWindow(View v) {
                SystemNavigationPolicy.syncStatusBarService(activity, prefs, false);
            }
        });
    }

    private void syncIntrusionState(View decor, boolean expectHidden) {
        boolean intruding=SystemNavigationPolicy.isSystemNavigationIntruding(
            decor.getWindowSystemUiVisibility(), expectHidden);
        if (intruding!=lastIntruding) {
            lastIntruding=intruding;
            GlobalDockService.onHostVisibilityChanged();
        }
        if (intruding) {
            scheduleIntrusionRecheck(decor);
        } else {
            intrusionRechecks=0;
            decor.removeCallbacks(recheckIntrusion);
        }
    }

    private void scheduleIntrusionRecheck(View decor) {
        if (intrusionRechecks>=MAX_INTRUSION_RECHECKS) return;
        decor.removeCallbacks(recheckIntrusion);
        decor.postDelayed(recheckIntrusion, INTRUSION_RECHECK_MS);
    }

    private void pollIntrusionUntilCleared() {
        if (activity.isFinishing() || activity.isDestroyed()) return;
        android.view.Window window=activity.getWindow();
        View decor=window!=null ? window.getDecorView() : null;
        if (decor==null) return;
        intrusionRechecks++;
        boolean expectHidden=currentExpectHidden();
        boolean intruding=SystemNavigationPolicy.isSystemNavigationIntruding(
            decor.getWindowSystemUiVisibility(), expectHidden);
        if (!intruding) {
            intrusionRechecks=0;
            if (lastIntruding) {
                lastIntruding=false;
                GlobalDockService.onHostVisibilityChanged();
            }
            return;
        }
        if (intrusionRechecks<MAX_INTRUSION_RECHECKS) {
            decor.postDelayed(recheckIntrusion, INTRUSION_RECHECK_MS);
        }
    }

    /**
     * 把窗口的沉浸状态对齐到偏好。
     *
     * <p>这个方法在一次「从第三方应用返回桌面」里会被调用三次（onStart、onResume、
     * onWindowFocusChanged）。只在系统 UI 标志真的变了时才调用 {@code setSystemUiVisibility}，
     * 值没变时这条路径零副作用；同时不再向 {@code Settings.Global.policy_control} 写入任何
     * 全局沉浸规则，仅清理旧版本遗留字段，确保服务退出或卸载后原车底栏自动恢复。
     */
    public void apply() {
        if (activity.isFinishing() || activity.isDestroyed()) return;
        activeHost=new WeakReference<>(this);
        boolean systemNavHidden = SystemNavigationPolicy.isEffectivelyHidden(activity, prefs);
        boolean hide = prefs.getBoolean("hideNavigation", false) || systemNavHidden;
        View decor = activity.getWindow().getDecorView();
        installVisibilityListener(decor);
        int want = computeDesiredFlags(systemNavHidden, hide);
        if (decor.getSystemUiVisibility() != want
                || (hide && SystemNavigationPolicy.isSystemNavigationIntruding(
                        decor.getWindowSystemUiVisibility(), true))) {
            decor.setSystemUiVisibility(want);
            decor.requestApplyInsets();
        }
        SystemNavigationPolicy.syncStatusBarService(activity, prefs, activity.hasWindowFocus());
        syncIntrusionState(decor, hide);
    }
}
