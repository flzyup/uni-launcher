package xyz.i4o.uni.launcher.overlay;

import android.content.Context;
import android.content.pm.PackageManager;
import android.os.*;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import xyz.i4o.uni.launcher.log.LogTags;
import xyz.i4o.uni.launcher.log.UniLog;

/** Bounded background reads of only the foreground package's windows and OEM CarNavigationBar.
 * No shell subprocess, full-system dump or UI-thread I/O. Poll only external apps; foreground
 * changes cancel stale results. Supports fast launch polling to track Splash Screen -> Activity
 * handoff accurately without waiting for the steady-state poll interval.
 */
public final class ImmersiveWindowMonitor implements AutoCloseable {
    public interface Listener {
        void onState(String pkg, ImmersiveWindowState state);
    }

    public interface NavBarHideListener {
        void onNavBarHidden();
    }

    private static final long FAST_POLL_MS = 120L;
    private static final long NAV_HIDE_POLL_MS = 80L;
    private static final long STEADY_POLL_MS = 750L;

    private final Context context;
    private final Listener listener;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final HandlerThread thread = new HandlerThread("uni-immersive-window");
    private final Handler worker;
    private Runnable pendingRead;
    private Runnable pendingNavHide;
    private String foreground = "";
    private String launchWatchPackage = "";
    private int epoch, misses, navHideEpoch;
    private boolean closed, reported;
    private ImmersiveWindowState lastState = ImmersiveWindowState.normal();
    private long fastUntilMs;
    private final boolean granted;

    public ImmersiveWindowMonitor(Context context, Listener listener) {
        this.context = context;
        this.listener = listener;
        granted = context.checkSelfPermission("android.permission.DUMP") == PackageManager.PERMISSION_GRANTED;
        thread.start();
        worker = new Handler(thread.getLooper());
        if (!granted) UniLog.w(LogTags.DOCK, "沉浸式窗口读取不可用：缺少 DUMP 权限");
    }

    public void clearLaunchWatch() {
        launchWatchPackage = "";
        fastUntilMs = 0L;
    }

    public void setForeground(String pkg) {
        if (closed) return;
        if (pkg == null || pkg.equals(context.getPackageName())) pkg = "";
        if (pkg.isEmpty() && !launchWatchPackage.isEmpty() && SystemClock.elapsedRealtime() < fastUntilMs) {
            return;
        }
        if (pkg.equals(foreground)) return;
        if (!pkg.equals(launchWatchPackage)) {
            launchWatchPackage = "";
            fastUntilMs = 0L;
        }
        foreground = pkg;
        int sequence = ++epoch;
        misses = 0;
        reported = false;
        lastState = ImmersiveWindowState.normal();
        cancelPendingRead();
        listener.onState(pkg, lastState);
        if (granted && !pkg.isEmpty()) readLater(pkg, sequence, 0L);
    }

    /** Poll rapidly for a freshly launched package until its real window is ready or the deadline expires. */
    public void watchLaunch(String pkg, long maxDurationMs) {
        if (closed || !granted) return;
        if (pkg == null || pkg.isEmpty() || pkg.equals(context.getPackageName())) return;
        launchWatchPackage = pkg;
        fastUntilMs = Math.max(fastUntilMs, SystemClock.elapsedRealtime() + Math.max(300L, maxDurationMs));
        if (!pkg.equals(foreground)) {
            foreground = pkg;
            misses = 0;
            reported = false;
            lastState = ImmersiveWindowState.normal();
        }
        int sequence = ++epoch;
        cancelPendingRead();
        readLater(pkg, sequence, 80L);
    }

    /** Trigger an immediate re-read for the current external foreground package. */
    public void poke() {
        if (closed || !granted || foreground.isEmpty()) return;
        int sequence = ++epoch;
        cancelPendingRead();
        readLater(foreground, sequence, 0L);
    }

    /** Poll CarNavigationBar rapidly until its exit animation finishes (shown=false) or deadline expires. */
    public void watchNavBarHide(long maxDurationMs, NavBarHideListener onHidden) {
        if (closed || !granted || onHidden == null) return;
        int seq = ++navHideEpoch;
        cancelPendingNavHide();
        long deadline = SystemClock.elapsedRealtime() + Math.max(150L, maxDurationMs);
        pollNavBarHide(seq, deadline, onHidden, 60L);
    }

    public void cancelNavBarHideWatch() {
        navHideEpoch++;
        cancelPendingNavHide();
    }

    private void cancelPendingRead() {
        if (pendingRead != null) {
            worker.removeCallbacks(pendingRead);
            pendingRead = null;
        }
    }

    private void cancelPendingNavHide() {
        if (pendingNavHide != null) {
            worker.removeCallbacks(pendingNavHide);
            pendingNavHide = null;
        }
    }

    private void pollNavBarHide(int seq, long deadline, NavBarHideListener onHidden, long delay) {
        cancelPendingNavHide();
        Runnable task = () -> {
            if (closed || seq != navHideEpoch) return;
            boolean stillVisible = readNavBarVisible();
            main.post(() -> {
                if (closed || seq != navHideEpoch) return;
                if (!stillVisible || SystemClock.elapsedRealtime() >= deadline) {
                    navHideEpoch++;
                    pendingNavHide = null;
                    onHidden.onNavBarHidden();
                } else {
                    pollNavBarHide(seq, deadline, onHidden, NAV_HIDE_POLL_MS);
                }
            });
        };
        pendingNavHide = task;
        worker.postDelayed(task, delay);
    }

    private boolean readNavBarVisible() {
        try {
            IBinder window = (IBinder) Class.forName("android.os.ServiceManager")
                    .getMethod("getService", String.class)
                    .invoke(null, "window");
            if (window == null) return false;
            String navDump = dumpWindowArgs(window, new String[]{"-a", "CarNavigationBar"});
            if (navDump == null) return false;
            return ImmersiveWindowState.parse(null, navDump, null).navBarVisible;
        } catch (Exception e) {
            return false;
        }
    }

    private boolean stateChanged(ImmersiveWindowState a, ImmersiveWindowState b) {
        return a.known != b.known
                || a.immersive != b.immersive
                || a.appReady != b.appReady
                || a.splashActive != b.splashActive
                || a.navBarVisible != b.navBarVisible
                || a.navBarTop != b.navBarTop;
    }

    private void readLater(String pkg, int sequence, long delay) {
        cancelPendingRead();
        Runnable task = () -> {
            ImmersiveWindowState state = read(pkg);
            main.post(() -> {
                if (closed || sequence != epoch) return;
                boolean watchingFast = SystemClock.elapsedRealtime() < fastUntilMs;
                if (state.known) {
                    misses = 0;
                    if (!reported || stateChanged(lastState, state) || watchingFast) {
                        reported = true;
                        lastState = state;
                        listener.onState(pkg, state);
                    }
                    if (watchingFast && state.appReady && !state.splashActive) {
                        clearLaunchWatch();
                    }
                } else {
                    if (watchingFast && (state.splashActive || state.navBarVisible != lastState.navBarVisible || state.navBarTop != lastState.navBarTop)) {
                        lastState = state;
                        listener.onState(pkg, state);
                    } else if (++misses >= 3 && (lastState.immersive || lastState.navBarVisible != state.navBarVisible)) {
                        lastState = state;
                        listener.onState(pkg, state);
                    }
                }
                long nextDelay = SystemClock.elapsedRealtime() < fastUntilMs ? FAST_POLL_MS : STEADY_POLL_MS;
                readLater(pkg, sequence, nextDelay);
            });
        };
        pendingRead = task;
        worker.postDelayed(task, delay);
    }

    private ImmersiveWindowState read(String pkg) {
        try {
            IBinder window = (IBinder) Class.forName("android.os.ServiceManager")
                    .getMethod("getService", String.class)
                    .invoke(null, "window");
            if (window == null) return ImmersiveWindowState.unknown();
            String appDump = dumpWindowArgs(window, new String[]{"-a", pkg});
            String navDump = dumpWindowArgs(window, new String[]{"-a", "CarNavigationBar"});
            if (appDump == null && navDump == null) return ImmersiveWindowState.unknown();
            return ImmersiveWindowState.parse(appDump, navDump, pkg);
        } catch (Exception e) {
            return ImmersiveWindowState.unknown();
        }
    }

    private String dumpWindowArgs(IBinder window, String[] args) {
        ParcelFileDescriptor[] pipe = null;
        Runnable timeout = null;
        try {
            pipe = ParcelFileDescriptor.createPipe();
            final ParcelFileDescriptor[] current = pipe;
            timeout = () -> {
                try { current[0].close(); } catch (Exception ignored) {}
                try { current[1].close(); } catch (Exception ignored) {}
            };
            main.postDelayed(timeout, 1000L);
            window.dumpAsync(pipe[1].getFileDescriptor(), args);
            pipe[1].close();
            try (InputStream in = new ParcelFileDescriptor.AutoCloseInputStream(pipe[0]);
                 ByteArrayOutputStream out = new ByteArrayOutputStream()) {
                byte[] buffer = new byte[4096];
                int n;
                while ((n = in.read(buffer)) != -1) {
                    if (out.size() + n > 262144) return null;
                    out.write(buffer, 0, n);
                }
                return new String(out.toByteArray(), StandardCharsets.UTF_8);
            }
        } catch (Exception e) {
            return null;
        } finally {
            if (timeout != null) main.removeCallbacks(timeout);
            if (pipe != null) {
                for (ParcelFileDescriptor fd : pipe) {
                    try { fd.close(); } catch (Exception ignored) {}
                }
            }
        }
    }

    @Override
    public void close() {
        closed = true;
        epoch++;
        navHideEpoch++;
        fastUntilMs = 0L;
        worker.removeCallbacksAndMessages(null);
        thread.quitSafely();
    }
}
