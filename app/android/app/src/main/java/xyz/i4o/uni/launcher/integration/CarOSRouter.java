package xyz.i4o.uni.launcher.integration;

import android.content.Context;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import xyz.i4o.uni.launcher.log.LogTags;
import xyz.i4o.uni.launcher.log.UniLog;

/**
 * Chooses exactly one vehicle operating-system channel at runtime.
 *
 * <p>On the 23-01-OSN-1.5 build {@code com.geely.os.car.GlyCar} is bundled in
 * each OEM APK dex and is not guaranteed to exist in
 * {@code /system/framework}. {@code Class.forName} therefore decides the route
 * per device instead of assuming the OneOS wrapper is on the boot classpath.</p>
 *
 * <p>Order is strict and mutually exclusive: ONE_OS, then ECARX, then UNKNOWN.
 * The ECARX probe only starts after the OneOS probe returned null or threw, so
 * a device never opens two vendor transports. A selection is cached, which
 * keeps the route stable across the 1s poll loop and prevents re-probing.</p>
 *
 * <p>The probe is an interface so JVM tests can simulate all three outcomes
 * without any vendor class on the classpath.</p>
 */
public final class CarOSRouter {
    public enum Platform { ONE_OS, ECARX, UNKNOWN }

    /** One probe attempt per candidate channel. A throwing probe is unavailable. */
    public interface Probe {
        /** @return a live {@code IGlyCar} handle, or null when OneOS is absent. */
        Object openOneOs() throws Exception;
        /** @return a live {@code ICar} handle, or null when ECARX is absent. */
        Object openEcarx() throws Exception;
        /** Releases a handle that routing decided not to use. Never throws. */
        void release(Object handle);
    }

    /** The single channel chosen for this process. */
    public static final class Selection {
        private final Platform platform;
        private final Object handle;
        private final String oneOsReason;
        private final String ecarxReason;

        Selection(Platform platform, Object handle, String oneOsReason, String ecarxReason) {
            this.platform = platform;
            this.handle = handle;
            this.oneOsReason = oneOsReason == null ? "" : oneOsReason;
            this.ecarxReason = ecarxReason == null ? "" : ecarxReason;
        }

        public Platform platform() { return platform; }
        /** The vendor handle for the selected channel, or null for UNKNOWN. */
        public Object handle() { return handle; }
        /** Why OneOS was skipped; empty when it was selected. */
        public String oneOsReason() { return oneOsReason; }
        /** Why ECARX was skipped; empty when it was selected or never tried. */
        public String ecarxReason() { return ecarxReason; }
        public boolean usable() { return platform != Platform.UNKNOWN && handle != null; }

        /** A stable short phrase for logs and the published snapshot. */
        public String describe() {
            if (platform == Platform.ONE_OS) return "OneOS GlyCar";
            if (platform == Platform.ECARX) return "ECARX AdaptAPI";
            return "no vehicle OS channel";
        }
    }

    private final Probe probe;
    private final Object lock = new Object();
    private Selection selection;

    public CarOSRouter(Probe probe) {
        if (probe == null) throw new IllegalArgumentException("probe must not be null");
        this.probe = probe;
    }

    /** Routes once; later calls return the cached decision. */
    public Selection select() {
        synchronized (lock) {
            if (selection != null) return selection;
            String oneOsReason = "";
            Object handle = null;
            Platform platform;
            String ecarxReason = "";

            try {
                handle = probe.openOneOs();
                if (handle == null) oneOsReason = "ONE_OS_HANDLE_NULL";
            } catch (Exception | LinkageError error) {
                handle = null;
                oneOsReason = failure(error);
            }

            if (handle != null) {
                platform = Platform.ONE_OS;
            } else {
                // Only reachable after the OneOS probe failed: one transport per process.
                try {
                    Object car = probe.openEcarx();
                    if (car == null) {
                        ecarxReason = "ECARX_HANDLE_NULL";
                        platform = Platform.UNKNOWN;
                    } else {
                        handle = car;
                        platform = Platform.ECARX;
                    }
                } catch (Exception | LinkageError error) {
                    ecarxReason = failure(error);
                    platform = Platform.UNKNOWN;
                }
            }

            selection = new Selection(platform, handle, oneOsReason, ecarxReason);
            UniLog.i(LogTags.VEHICLE, "车辆 OS 通道路由完成", "platform", platform.name(),
                    "channel", selection.describe(), "oneOs", oneOsReason.isEmpty() ? "ok" : oneOsReason,
                    "ecarx", ecarxReason.isEmpty() ? "not tried" : ecarxReason);
            return selection;
        }
    }

    /** Releases the selected handle if routing is torn down before adoption. */
    public void close() {
        Selection current;
        synchronized (lock) {
            current = selection;
            selection = null;
        }
        if (current != null && current.handle != null) probe.release(current.handle);
    }

    /** Probe backed by the real vendor classes; never bundles them. */
    public static Probe androidProbe(final Context context) {
        return new AndroidProbe(context);
    }

    /** @return a human readable cause, unwrapping reflective wrappers. */
    static String failure(Throwable error) {
        Throwable current = error;
        while (current instanceof InvocationTargetException && current.getCause() != null) {
            current = current.getCause();
        }
        String message = current.getMessage();
        return current.getClass().getSimpleName() + (message == null ? "" : ":" + message);
    }

    private static final class AndroidProbe implements Probe {
        private static final String GLY_CAR = "com.geely.os.car.GlyCar";
        private static final String ECARX_CAR = OfficialCarContract.SDK_CAR;
        private final Context context;

        AndroidProbe(Context context) { this.context = context; }

        @Override public Object openOneOs() throws Exception {
            Class<?> type = Class.forName(GLY_CAR);
            return type.getMethod("create", Context.class).invoke(null, context);
        }

        @Override public Object openEcarx() throws Exception {
            // Reusing an already created ICar keeps one instance per process: the
            // vendor disconnect() can be a no-op that leaves listeners alive.
            Object shared = OfficialCarReader.borrowedSdkCar();
            if (shared != null) return shared;
            Class<?> type = Class.forName(ECARX_CAR);
            return type.getMethod("create", Context.class).invoke(null, context);
        }

        @Override public void release(Object handle) {
            if (handle == null) return;
            try {
                Method disconnect = handle.getClass().getMethod("disconnect");
                disconnect.setAccessible(true);
                disconnect.invoke(handle);
            } catch (Exception | LinkageError ignored) {
                // A no-op disconnect is a known firmware behaviour; nothing to repair.
            }
        }
    }
}
