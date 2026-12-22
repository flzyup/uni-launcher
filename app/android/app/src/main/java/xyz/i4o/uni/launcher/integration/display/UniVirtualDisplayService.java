package xyz.i4o.uni.launcher.integration.display;

import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.graphics.Bitmap;
import android.graphics.PixelFormat;
import android.hardware.display.DisplayManager;
import android.hardware.display.VirtualDisplay;
import android.media.Image;
import android.media.ImageReader;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.IBinder;
import android.os.Looper;
import android.util.DisplayMetrics;
import android.view.Display;
import android.view.Surface;

import java.io.File;
import java.io.FileOutputStream;
import java.nio.ByteBuffer;

import xyz.i4o.uni.launcher.LauncherRuntime;
import xyz.i4o.uni.launcher.log.LogTags;
import xyz.i4o.uni.launcher.log.UniLog;

/**
 * Persistent UNI virtual screens:
 * <ul>
 *   <li>{@link DisplayPicker#DESKTOP_MIRROR_NAME} mirrors the default desktop.</li>
 *   <li>{@link DisplayPicker#FEATURE_SCREEN_NAME} always paints screensaver content,
 *       even when the desktop itself is not in screensaver mode.</li>
 * </ul>
 * Both virtual screens follow the HDMI cluster panel's resolution and density when
 * that panel is present. The navigation embed surface stays an internal
 * {@code UNI Live Navigation} display and is not listed as a cluster target.
 */
public final class UniVirtualDisplayService extends Service {
    private static final long WATCH_MS = 5000L;
    private static volatile UniVirtualDisplayService live;
    private static volatile Surface pendingMirror;

    private final Handler main = new Handler(Looper.getMainLooper());
    private DisplayManager displays;
    private LauncherRuntime runtime;
    private HandlerThread drainThread;
    private Handler drainHandler;

    private VirtualDisplay mirrorDisplay;
    private ImageReader mirrorReader;
    private Surface mirrorOutput;
    private int mirrorWidth;
    private int mirrorHeight;
    private int mirrorDensity;
    private VirtualDisplay featureDisplay;
    private ImageReader featureReader;
    private FeatureScreenPresentation featurePresentation;
    private int featureWidth;
    private int featureHeight;
    private int featureDensity;

    private final Runnable watch = new Runnable() {
        @Override
        public void run() {
            ensureDisplays();
            main.postDelayed(this, WATCH_MS);
        }
    };

    public static void ensureStarted(Context context) {
        if (context == null) return;
        try {
            context.getApplicationContext().startService(
                    new Intent(context.getApplicationContext(), UniVirtualDisplayService.class));
        } catch (RuntimeException failed) {
            UniLog.w(LogTags.SYS, "虚拟屏服务无法启动", failed);
        }
    }

    /** Route the desktop mirror onto a cluster SurfaceView, or restore the idle reader. */
    public static void bindMirrorSurface(Surface surface) {
        pendingMirror = surface;
        UniVirtualDisplayService service = live;
        if (service == null) return;
        service.main.post(() -> service.applyMirrorSurface(pendingMirror));
    }

    @Override
    public void onCreate() {
        super.onCreate();
        live = this;
        displays = (DisplayManager) getSystemService(DISPLAY_SERVICE);
        runtime = LauncherRuntime.get(this);
        drainThread = new HandlerThread("uni-vd-drain");
        drainThread.start();
        drainHandler = new Handler(drainThread.getLooper());
        ensureDisplays();
        applyMirrorSurface(pendingMirror);
        main.postDelayed(watch, WATCH_MS);
        UniLog.i(LogTags.SYS, "桌面镜像屏与 UNI特色屏已启动");
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        ensureDisplays();
        return START_STICKY;
    }

    @Override
    public void onDestroy() {
        main.removeCallbacks(watch);
        if (live == this) live = null;
        releaseFeature();
        releaseMirror();
        if (drainThread != null) drainThread.quitSafely();
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    private void ensureDisplays() {
        if (displays == null) return;
        Spec spec = clusterSpec();
        if (spec == null) return;
        ensureMirror(spec);
        ensureFeature(spec);
    }

    private Spec clusterSpec() {
        Display chosen = findClusterPanel();
        if (chosen == null) chosen = displays.getDisplay(Display.DEFAULT_DISPLAY);
        if (chosen == null) return null;
        DisplayMetrics metrics = new DisplayMetrics();
        chosen.getRealMetrics(metrics);
        int width = Math.max(64, metrics.widthPixels);
        int height = Math.max(64, metrics.heightPixels);
        int density = metrics.densityDpi > 0 ? metrics.densityDpi : 160;
        return new Spec(width, height, density);
    }

    /** Prefer the physical HDMI / presentation panel; ignore UNI's own virtual screens. */
    static Display findClusterPanel(DisplayManager displays) {
        if (displays == null) return null;
        Display fallback = null;
        for (Display display : displays.getDisplays()) {
            if (display == null || !display.isValid() || display.getDisplayId() <= 0) continue;
            String name = display.getName();
            if (DisplayPicker.isDesktopMirror(name) || DisplayPicker.isFeatureScreen(name)
                    || DisplayPicker.isNavSurface(name)) {
                continue;
            }
            if ((display.getFlags() & Display.FLAG_PRESENTATION) != 0) return display;
            if (fallback == null) fallback = display;
        }
        return fallback;
    }

    private Display findClusterPanel() {
        return findClusterPanel(displays);
    }

    private void ensureMirror(Spec spec) {
        if (alive(mirrorDisplay) && mirrorWidth == spec.width && mirrorHeight == spec.height
                && mirrorDensity == spec.density) {
            return;
        }
        releaseMirror();
        try {
            mirrorReader = ImageReader.newInstance(
                    spec.width, spec.height, PixelFormat.RGBA_8888, 2);
            mirrorReader.setOnImageAvailableListener(this::drain, drainHandler);
            int flags = DisplayManager.VIRTUAL_DISPLAY_FLAG_PUBLIC
                    | DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR;
            Surface surface = valid(mirrorOutput) ? mirrorOutput : mirrorReader.getSurface();
            mirrorDisplay = displays.createVirtualDisplay(
                    DisplayPicker.DESKTOP_MIRROR_NAME, spec.width, spec.height, spec.density,
                    surface, flags);
            if (mirrorDisplay == null) {
                UniLog.w(LogTags.SYS, "桌面镜像屏创建失败");
                releaseMirror();
                return;
            }
            mirrorWidth = spec.width;
            mirrorHeight = spec.height;
            mirrorDensity = spec.density;
            UniLog.i(LogTags.SYS, "桌面镜像屏已创建",
                    "id", mirrorDisplay.getDisplay().getDisplayId(),
                    "size", spec.width + "x" + spec.height,
                    "dpi", spec.density);
        } catch (RuntimeException failed) {
            UniLog.w(LogTags.SYS, "桌面镜像屏创建失败", failed);
            releaseMirror();
        }
    }

    private void ensureFeature(Spec spec) {
        if (alive(featureDisplay) && featurePresentation != null && featurePresentation.isShowing()
                && featureWidth == spec.width && featureHeight == spec.height
                && featureDensity == spec.density) {
            return;
        }
        releaseFeature();
        try {
            // Own-content display: a dummy reader keeps the producer surface alive
            // if Presentation has not attached yet.
            featureReader = ImageReader.newInstance(
                    spec.width, spec.height, PixelFormat.RGBA_8888, 2);
            featureReader.setOnImageAvailableListener(this::drain, drainHandler);
            int flags = DisplayManager.VIRTUAL_DISPLAY_FLAG_PUBLIC
                    | DisplayManager.VIRTUAL_DISPLAY_FLAG_OWN_CONTENT_ONLY
                    | DisplayManager.VIRTUAL_DISPLAY_FLAG_PRESENTATION;
            featureDisplay = displays.createVirtualDisplay(
                    DisplayPicker.FEATURE_SCREEN_NAME, spec.width, spec.height, spec.density,
                    featureReader.getSurface(), flags);
            if (featureDisplay == null || featureDisplay.getDisplay() == null) {
                UniLog.w(LogTags.SYS, "UNI特色屏创建失败");
                releaseFeature();
                return;
            }
            featurePresentation = new FeatureScreenPresentation(
                    this, featureDisplay.getDisplay(), runtime);
            featurePresentation.show();
            featureWidth = spec.width;
            featureHeight = spec.height;
            featureDensity = spec.density;
            UniLog.i(LogTags.SYS, "UNI特色屏已创建",
                    "id", featureDisplay.getDisplay().getDisplayId(),
                    "size", spec.width + "x" + spec.height,
                    "dpi", spec.density);
        } catch (RuntimeException failed) {
            UniLog.w(LogTags.SYS, "UNI特色屏创建失败", failed);
            releaseFeature();
        }
    }

    private void applyMirrorSurface(Surface surface) {
        mirrorOutput = valid(surface) ? surface : null;
        if (mirrorDisplay == null) return;
        try {
            if (mirrorOutput != null) {
                mirrorDisplay.setSurface(mirrorOutput);
            } else if (mirrorReader != null) {
                mirrorDisplay.setSurface(mirrorReader.getSurface());
            }
        } catch (RuntimeException failed) {
            UniLog.w(LogTags.SYS, "桌面镜像屏输出切换失败", failed);
        }
    }

    private void drain(ImageReader reader) {
        Image image = null;
        try {
            image = reader.acquireLatestImage();
            if (image != null) maybeDump(reader, image);
        } catch (RuntimeException ignored) {
        } finally {
            if (image != null) image.close();
        }
    }

    private void maybeDump(ImageReader reader, Image image) {
        File dir = getExternalFilesDir(null);
        if (dir == null) return;
        File flag = new File(dir, "dump-vd");
        if (!flag.isFile()) return;
        String name = reader == mirrorReader ? "vd-mirror.png" : "vd-feature.png";
        File out = new File(dir, name);
        if (out.isFile() && out.lastModified() >= flag.lastModified()) return;
        Bitmap bitmap = imageToBitmap(image);
        if (bitmap == null) return;
        FileOutputStream stream = null;
        try {
            stream = new FileOutputStream(out);
            bitmap.compress(Bitmap.CompressFormat.PNG, 90, stream);
        } catch (Exception ignored) {
        } finally {
            bitmap.recycle();
            if (stream != null) try { stream.close(); } catch (Exception ignored) {}
        }
    }

    private static Bitmap imageToBitmap(Image image) {
        try {
            Image.Plane plane = image.getPlanes()[0];
            ByteBuffer buffer = plane.getBuffer();
            int width = image.getWidth();
            int height = image.getHeight();
            int pixelStride = plane.getPixelStride();
            int rowStride = plane.getRowStride();
            int rowPadding = rowStride - pixelStride * width;
            Bitmap bitmap = Bitmap.createBitmap(
                    width + rowPadding / Math.max(1, pixelStride), height, Bitmap.Config.ARGB_8888);
            bitmap.copyPixelsFromBuffer(buffer);
            if (bitmap.getWidth() == width) return bitmap;
            Bitmap cropped = Bitmap.createBitmap(bitmap, 0, 0, width, height);
            bitmap.recycle();
            return cropped;
        } catch (RuntimeException failed) {
            return null;
        }
    }

    private static boolean alive(VirtualDisplay display) {
        try {
            return display != null && display.getDisplay() != null && display.getDisplay().isValid();
        } catch (RuntimeException gone) {
            return false;
        }
    }

    private static boolean valid(Surface surface) {
        try {
            return surface != null && surface.isValid();
        } catch (RuntimeException gone) {
            return false;
        }
    }

    private void releaseMirror() {
        if (mirrorDisplay != null) {
            try { mirrorDisplay.release(); } catch (RuntimeException ignored) {}
            mirrorDisplay = null;
        }
        if (mirrorReader != null) {
            try { mirrorReader.close(); } catch (RuntimeException ignored) {}
            mirrorReader = null;
        }
        mirrorWidth = 0;
        mirrorHeight = 0;
        mirrorDensity = 0;
    }

    private void releaseFeature() {
        if (featurePresentation != null) {
            try { featurePresentation.dismiss(); } catch (RuntimeException ignored) {}
            featurePresentation = null;
        }
        if (featureDisplay != null) {
            try { featureDisplay.release(); } catch (RuntimeException ignored) {}
            featureDisplay = null;
        }
        if (featureReader != null) {
            try { featureReader.close(); } catch (RuntimeException ignored) {}
            featureReader = null;
        }
        featureWidth = 0;
        featureHeight = 0;
        featureDensity = 0;
    }

    private static final class Spec {
        final int width;
        final int height;
        final int density;

        Spec(int width, int height, int density) {
            this.width = width;
            this.height = height;
            this.density = density;
        }
    }
}
