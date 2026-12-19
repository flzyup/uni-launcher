package xyz.i4o.uni.launcher.overlay;

import android.content.Context;
import android.graphics.PixelFormat;
import android.os.Build;
import android.os.Handler;
import android.os.SystemClock;
import android.view.Gravity;
import android.view.View;
import android.view.WindowManager;
import xyz.i4o.uni.launcher.log.LogTags;
import xyz.i4o.uni.launcher.log.UniLog;

/**
 * Pre-attached 1x1 transparent focusable-on-demand immersive window used during short transitions
 * or VirtualDisplay touch forwarding so PhoneWindowManager never observes an intermediate
 * non-immersive window and flashes CarNavigationBar.
 */
public final class TransitionFocusGuard {
    private static final long MIN_ARM_MS = 250L;
    private static final long MAX_ARM_MS = 3000L;

    private final Context context;
    private final WindowManager windows;
    private final Handler main;
    private final String title;
    private final Object focusLock = new Object();
    private final Runnable beforeDisarm;
    private final Runnable disarmTask = this::disarm;

    private View view;
    private WindowManager.LayoutParams bounds;
    private volatile boolean armed;
    private volatile boolean windowFocused;
    private long armedUntilMs;

    public TransitionFocusGuard(Context context, WindowManager windows, Handler main, String title) {
        this(context, windows, main, title, null);
    }

    public TransitionFocusGuard(
            Context context, WindowManager windows, Handler main, String title, Runnable beforeDisarm) {
        this.context = context;
        this.windows = windows;
        this.main = main;
        this.title = title;
        this.beforeDisarm = beforeDisarm;
    }

    public boolean isArmed() {
        return armed;
    }

    public void sync(boolean enabled, int desiredSystemUiVisibility) {
        if (windows == null) return;
        if (!enabled) {
            detach();
            return;
        }
        ensureView();
        if (view.getSystemUiVisibility() != desiredSystemUiVisibility) {
            view.setSystemUiVisibility(desiredSystemUiVisibility);
        }
        int nextFlags = bounds.flags;
        if (armed) nextFlags &= ~WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE;
        else nextFlags |= WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE;
        boolean flagsChanged = bounds.flags != nextFlags;
        bounds.flags = nextFlags;
        if (view.getParent() == null) {
            try {
                ImmersiveEdgeGesture.attachOverlayWindow(windows, view, bounds);
            } catch (RuntimeException e) {
                UniLog.w(LogTags.DOCK, "Transition guard attach failed", e, "title", title);
                armed = false;
            }
        } else if (flagsChanged) {
            try {
                windows.updateViewLayout(view, bounds);
            } catch (RuntimeException e) {
                UniLog.w(LogTags.DOCK, "Transition guard layout failed", e, "title", title);
            }
        }
    }

    public boolean arm(long durationMs, int desiredSystemUiVisibility) {
        if (windows == null) return false;
        boolean wasArmed = armed;
        armed = true;
        sync(true, desiredSystemUiVisibility);
        if (!armed) return false;
        long now = SystemClock.uptimeMillis();
        long clamped = Math.max(MIN_ARM_MS, Math.min(MAX_ARM_MS, durationMs));
        long targetUntil = now + clamped;
        if (wasArmed && armedUntilMs > targetUntil) {
            targetUntil = armedUntilMs;
        }
        armedUntilMs = targetUntil;
        main.removeCallbacks(disarmTask);
        main.postDelayed(disarmTask, Math.max(1L, armedUntilMs - now));
        return true;
    }

    public boolean awaitFocus(long timeoutMs) {
        if (!armed || view == null || view.getParent() == null) return false;
        if (windowFocused) return true;
        long deadline = SystemClock.uptimeMillis() + Math.max(1L, timeoutMs);
        synchronized (focusLock) {
            while (!windowFocused && armed) {
                long left = deadline - SystemClock.uptimeMillis();
                if (left <= 0L) break;
                try {
                    focusLock.wait(left);
                } catch (InterruptedException e) {
                    Thread.currentThread().interrupt();
                    break;
                }
            }
            return windowFocused;
        }
    }

    public void disarm() {
        main.removeCallbacks(disarmTask);
        armedUntilMs = 0L;
        if (beforeDisarm != null && armed) {
            beforeDisarm.run();
        }
        windowFocused = false;
        synchronized (focusLock) {
            focusLock.notifyAll();
        }
        if (!armed && (view == null || view.getParent() == null)) return;
        armed = false;
        if (view != null && view.getParent() != null && windows != null && bounds != null) {
            if ((bounds.flags & WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE) == 0) {
                bounds.flags |= WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE;
                try {
                    windows.updateViewLayout(view, bounds);
                } catch (RuntimeException ignored) {
                }
            }
        }
    }

    public void detach() {
        main.removeCallbacks(disarmTask);
        armedUntilMs = 0L;
        armed = false;
        windowFocused = false;
        synchronized (focusLock) {
            focusLock.notifyAll();
        }
        if (view != null && view.getParent() != null && windows != null) {
            try {
                windows.removeViewImmediate(view);
            } catch (Throwable ignored) {
                try {
                    windows.removeView(view);
                } catch (Throwable ignored2) {
                }
            }
        }
    }

    private void ensureView() {
        if (view == null) {
            view = new View(context) {
                @Override
                public void onWindowFocusChanged(boolean hasWindowFocus) {
                    super.onWindowFocusChanged(hasWindowFocus);
                    windowFocused = hasWindowFocus;
                    if (hasWindowFocus) {
                        synchronized (focusLock) {
                            focusLock.notifyAll();
                        }
                    }
                }
            };
            view.setAlpha(0f);
            view.setWillNotDraw(true);
        }
        if (bounds == null) {
            bounds = new WindowManager.LayoutParams();
            // Must stay at or below layer 2022 (TYPE_APPLICATION_OVERLAY is layer 12); higher
            // overlay layers such as TYPE_NAVIGATION_BAR_PANEL have HIDE_NAVIGATION stripped
            // by PhoneWindowManager.updateSystemBarsLw().
            bounds.type = Build.VERSION.SDK_INT >= 26
                    ? WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
                    : WindowManager.LayoutParams.TYPE_SYSTEM_ALERT;
            bounds.format = PixelFormat.TRANSLUCENT;
            bounds.gravity = Gravity.TOP | Gravity.LEFT;
            bounds.x = 0;
            bounds.y = 0;
            bounds.width = 1;
            bounds.height = 1;
            bounds.setTitle(title);
            bounds.flags = WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
                    | WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE
                    | WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL
                    | WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN
                    | WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS
                    | WindowManager.LayoutParams.FLAG_FULLSCREEN;
            bounds.softInputMode = WindowManager.LayoutParams.SOFT_INPUT_ADJUST_NOTHING;
        }
    }
}
