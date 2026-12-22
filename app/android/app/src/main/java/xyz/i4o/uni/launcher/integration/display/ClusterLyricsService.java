package xyz.i4o.uni.launcher.integration.display;

import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.graphics.PixelFormat;
import android.hardware.display.DisplayManager;
import android.os.Build;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.util.DisplayMetrics;
import android.view.Display;
import android.view.Gravity;
import android.view.View;
import android.view.WindowManager;

import org.json.JSONObject;

import java.lang.ref.WeakReference;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

import xyz.i4o.uni.launcher.LauncherRuntime;
import xyz.i4o.uni.launcher.integration.lyrics.LyricCast;
import xyz.i4o.uni.launcher.integration.lyrics.LyricTimeline;

/**
 * Renders the unified UNI cluster overlay on a secondary display using TWO compact, independent
 * overlay windows (zero full-screen transparent overdraw):
 *
 * <ol>
 *   <li><b>Window #1 (Top-centered)</b>: {@link ClusterTrafficLightView} — enlarged directional
 *       arrows + tabular countdown numerals only (no clock, date or weather). Automatically hidden
 *       ({@link View#GONE}) whenever no live signal is present.</li>
 *   <li><b>Window #2 (Bottom-centered)</b>: {@link ClusterLyricsView} — pure lyrics only with
 *       desktop-matched translucent glass, synced corner radius, ~2.27x active-line scale, balanced
 *       auto-wrap (no ellipsis), 20% vertical fade mask and unified wave karaoke sweep.</li>
 * </ol>
 *
 * <p>Optionally drives {@link DimPresentationGate} (default off, experimental Situation-B toggle)
 * while yielding immediately whenever Amap navigation is active.
 */
public final class ClusterLyricsService extends Service {
    public static final String PREFS = "cluster-lyrics";
    public static final String KEY_ENABLED = "enabled";
    public static final String KEY_DISPLAY_ID = "displayId";
    public static final String KEY_DISPLAY_NAME = "displayName";
    public static final String KEY_FONT_SP = "fontSp";
    public static final String KEY_BACKGROUND = "background";
    public static final String KEY_X = "xRatio";
    public static final String KEY_Y = "yRatio";
    public static final String KEY_WIDTH = "widthRatio";
    public static final String KEY_ROWS = "rows";
    public static final String KEY_ACCENT = "accent";
    public static final String KEY_FOLLOW_THEME = "followTheme";
    public static final String KEY_STYLE = "style";
    public static final String KEY_MOTION = "motion";

    // New unified 2-window config keys
    public static final String KEY_SHOW_TRAFFIC = "showTrafficLight";
    public static final String KEY_SHOW_LYRICS = "showLyrics";
    public static final String KEY_SAFE_MARGIN = "safeMargin";
    public static final String KEY_LYRIC_Y = "lyricYRatio";
    public static final String KEY_TRAFFIC_Y = "trafficYRatio";
    public static final String KEY_TRAFFIC_SCALE = "trafficScale";
    public static final String KEY_NAV_COMPACT = "navCompact";
    public static final String KEY_NIGHT_DIM = "nightDim";
    public static final String KEY_FORCE_DIM = "forceDimSwitch";
    public static final String KEY_PREFER_CLUSTER_OVER_NAV = "preferClusterOverNav";
    public static final String KEY_SHOW_WALLPAPER = "showDesktopBackground";

    // UNI特色屏 mode & customization keys (default: twinDial / 双炮筒)
    public static final String KEY_FEATURE_MODE = "featureMode";
    public static final String KEY_FEATURE_THEME = "featureTheme";
    public static final String KEY_FEATURE_SYNC_QNX = "featureSyncQnxTheme";
    public static final String KEY_FEATURE_OUTER = "featureOuterMode";
    public static final String KEY_FEATURE_CENTER_SLOT = "featureCenterSlot";
    public static final String KEY_FEATURE_RIGHT_SLOT = "featureRightSlot";
    public static final String KEY_FEATURE_LEFT_X = "featureLeftAlignX";
    public static final String KEY_FEATURE_LEFT_Y = "featureLeftAlignY";
    public static final String KEY_FEATURE_RIGHT_X = "featureRightAlignX";
    public static final String KEY_FEATURE_DIAL_SCALE = "featureDialScale";
    public static final String KEY_FEATURE_WALLPAPER = "featureWallpaper";
    public static final String KEY_FEATURE_SPECTRUM = "featureSpectrumStyle";
    public static final String KEY_FEATURE_INTEGRATED_LYRICS = "featureShowIntegratedLyrics";
    public static final String KEY_FEATURE_ALWAYS_TL = "featureAlwaysShowTrafficLight";
    public static final String KEY_FEATURE_NAV_FUSION = "featureNavFusionMode";
    public static final String KEY_FEATURE_CAR_MODEL = "featureCarModel";
    public static final String KEY_FEATURE_CAR_STYLE = "featureCarStyle";

    private static final float DEFAULT_FONT_SP = ClusterPanelGeometry.DEFAULT_FONT_SP;
    private static final long RETRY_MIN_MS = 1000;
    private static final long RETRY_MAX_MS = 30000;
    private static final long FRAME_MS = 33;
    private static final long FEED_MS = 700;
    public static final int DEFAULT_ACCENT = ClusterThemePalette.DEFAULT_ACCENT;

    private static volatile String lastReport = "未启用";
    private static volatile String lastDimReport = "未开启";
    private static volatile int lastTrafficCount;
    private static volatile boolean lastNavigating;
    private static volatile boolean lastNight;
    private static WeakReference<ClusterLyricsService> live = new WeakReference<>(null);

    private DisplayManager displays;
    private final Handler handler = new Handler(Looper.getMainLooper());
    private DimPresentationGate dimGate;

    private WindowManager displayWindows;
    private ClusterWallpaperView wallpaperPanel;
    private ClusterLyricsView lyricPanel;
    private ClusterTrafficLightView trafficPanel;
    private FeatureScreenPresentation featureCast;
    private MirrorClusterPresentation mirrorCast;
    private String wallpaperKey = "";
    private int attachedDisplayId = -1;
    private int failures;
    private boolean frameScheduled;
    private LyricCast.State lastDrawn = LyricCast.State.EMPTY;
    private boolean feedRunning;
    private boolean currentNavigating;
    private boolean currentNight;
    private long lastHealthRetry;
    private int pumpTicks;

    private final Runnable frameRunner = new Runnable() {
        @Override
        public void run() {
            frameScheduled = false;
            tickLyrics();
        }
    };

    private final Runnable feed = new Runnable() {
        @Override
        public void run() {
            if (!feedRunning) return;
            pump();
            handler.postDelayed(this, FEED_MS);
        }
    };

    private final Runnable lineWake = new Runnable() {
        @Override
        public void run() {
            if (lyricPanel != null) startFrames();
        }
    };

    private final DisplayManager.DisplayListener displayListener =
            new DisplayManager.DisplayListener() {
                @Override
                public void onDisplayAdded(int displayId) {
                    reconcile("display-added");
                }

                @Override
                public void onDisplayRemoved(int displayId) {
                    if (displayId == attachedDisplayId) detach("display-removed");
                    reconcile("display-removed");
                }

                @Override
                public void onDisplayChanged(int displayId) {
                    if (displayId == attachedDisplayId || featureCast != null || mirrorCast != null) {
                        reattach("display-changed");
                    }
                }
            };

    @Override
    public void onCreate() {
        super.onCreate();
        live = new WeakReference<>(this);
        displays = (DisplayManager) getSystemService(Context.DISPLAY_SERVICE);
        dimGate = new DimPresentationGate(this);
        migrateLegacyLayout(getSharedPreferences(PREFS, Context.MODE_PRIVATE));
        if (displays != null) displays.registerDisplayListener(displayListener, handler);
        reconcile("service-created");
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        reconcile("start-command");
        return START_STICKY;
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    @Override
    public void onDestroy() {
        if (displays != null) displays.unregisterDisplayListener(displayListener);
        stopFeed();
        handler.removeCallbacksAndMessages(null);
        if (dimGate != null) {
            dimGate.release(currentNavigating);
            lastDimReport = dimGate.report();
        }
        detach("service-destroyed");
        live = new WeakReference<>(null);
        super.onDestroy();
    }

    // ---- control surface ----

    public static void apply(Context context, Map<String, Object> values) {
        SharedPreferences prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
        migrateLegacyLayout(prefs);
        SharedPreferences.Editor edit = prefs.edit();
        Object enabledValue = values.get("enabled");
        boolean enabled = enabledValue instanceof Boolean
                ? (Boolean) enabledValue
                : prefs.getBoolean(KEY_ENABLED, false);
        edit.putBoolean(KEY_ENABLED, enabled);
        if (values.containsKey("displayId")) {
            edit.putInt(KEY_DISPLAY_ID, asInt(values.get("displayId"), prefs.getInt(KEY_DISPLAY_ID, -1)));
        }
        if (values.containsKey("displayName")) {
            Object name = values.get("displayName");
            edit.putString(KEY_DISPLAY_NAME, name == null ? "" : String.valueOf(name));
        }
        if (values.containsKey("fontSp")) {
            edit.putFloat(KEY_FONT_SP, ClusterPanelGeometry.fontSp(
                    (float) asDouble(values.get("fontSp"), DEFAULT_FONT_SP)));
        }
        if (values.containsKey("motion")) {
            edit.putString(KEY_MOTION, ClusterPanelGeometry.motionName(values.get("motion")));
        }
        if (values.containsKey("solidBackground")) {
            edit.putBoolean(KEY_BACKGROUND, asBool(values.get("solidBackground"), true));
        }
        if (values.containsKey("xRatio")) {
            edit.putFloat(KEY_X, ClusterPanelGeometry.clampRatio(
                    (float) asDouble(values.get("xRatio"), ClusterPanelGeometry.DEFAULT_X_RATIO),
                    ClusterPanelGeometry.DEFAULT_X_RATIO));
        }
        if (values.containsKey("yRatio")) {
            edit.putFloat(KEY_Y, ClusterPanelGeometry.clampRatio(
                    (float) asDouble(values.get("yRatio"), ClusterPanelGeometry.DEFAULT_LYRIC_Y_RATIO),
                    ClusterPanelGeometry.DEFAULT_LYRIC_Y_RATIO));
        }
        if (values.containsKey("widthRatio")) {
            edit.putFloat(KEY_WIDTH, ClusterPanelGeometry.widthRatio(
                    (float) asDouble(values.get("widthRatio"),
                            ClusterPanelGeometry.DEFAULT_WIDTH_RATIO)));
        }
        if (values.containsKey("rows")) {
            edit.putInt(KEY_ROWS, ClusterPanelGeometry.rows(
                    asInt(values.get("rows"), ClusterPanelGeometry.DEFAULT_ROWS)));
        }
        if (values.containsKey("accent")) {
            edit.putInt(KEY_ACCENT, asInt(values.get("accent"), DEFAULT_ACCENT));
        }
        if (values.containsKey("followTheme")) {
            edit.putBoolean(KEY_FOLLOW_THEME, asBool(values.get("followTheme"), true));
        }
        if (values.containsKey("style")) {
            edit.putString(KEY_STYLE, ClusterPanelGeometry.styleName(values.get("style")));
        }
        if (values.containsKey("showTrafficLight")) {
            edit.putBoolean(KEY_SHOW_TRAFFIC, asBool(values.get("showTrafficLight"), true));
        }
        if (values.containsKey("showLyrics")) {
            edit.putBoolean(KEY_SHOW_LYRICS, asBool(values.get("showLyrics"), true));
        }
        if (values.containsKey("safeMargin")) {
            edit.putFloat(KEY_SAFE_MARGIN, ClusterPanelGeometry.safeMargin(
                    (float) asDouble(values.get("safeMargin"), ClusterPanelGeometry.DEFAULT_SAFE_MARGIN)));
        }
        if (values.containsKey("lyricYRatio")) {
            edit.putFloat(KEY_LYRIC_Y, ClusterPanelGeometry.clampRatio(
                    (float) asDouble(values.get("lyricYRatio"), ClusterPanelGeometry.DEFAULT_LYRIC_Y_RATIO),
                    ClusterPanelGeometry.DEFAULT_LYRIC_Y_RATIO));
        }
        if (values.containsKey("trafficYRatio")) {
            edit.putFloat(KEY_TRAFFIC_Y, ClusterPanelGeometry.clampRatio(
                    (float) asDouble(values.get("trafficYRatio"), ClusterPanelGeometry.DEFAULT_TRAFFIC_Y_RATIO),
                    ClusterPanelGeometry.DEFAULT_TRAFFIC_Y_RATIO));
        }
        if (values.containsKey("trafficScale")) {
            edit.putString(KEY_TRAFFIC_SCALE, ClusterPanelGeometry.trafficScaleName(values.get("trafficScale")));
        }
        if (values.containsKey("navCompact")) {
            edit.putBoolean(KEY_NAV_COMPACT, asBool(values.get("navCompact"), true));
        }
        if (values.containsKey("nightDim")) {
            edit.putBoolean(KEY_NIGHT_DIM, asBool(values.get("nightDim"), true));
        }
        if (values.containsKey("forceDimSwitch")) {
            edit.putBoolean(KEY_FORCE_DIM, asBool(values.get("forceDimSwitch"), false));
        }
        if (values.containsKey("preferClusterOverNav")) {
            edit.putBoolean(KEY_PREFER_CLUSTER_OVER_NAV, asBool(values.get("preferClusterOverNav"), false));
        }
        if (values.containsKey("showDesktopBackground")) {
            edit.putBoolean(KEY_SHOW_WALLPAPER, asBool(values.get("showDesktopBackground"), true));
        }
        String featureMode = DimThemeSync.normalizeMode(
                values.containsKey("featureMode") ? values.get("featureMode")
                        : prefs.getString(KEY_FEATURE_MODE, DimThemeSync.MODE_TWIN_DIAL));
        if (values.containsKey("featureMode")) {
            edit.putString(KEY_FEATURE_MODE, featureMode);
        }
        String featureTheme = DimThemeSync.normalizeTheme(
                values.containsKey("featureTheme") ? values.get("featureTheme")
                        : prefs.getString(KEY_FEATURE_THEME, DimThemeSync.THEME_GOLD));
        if (values.containsKey("featureTheme")) {
            edit.putString(KEY_FEATURE_THEME, featureTheme);
        }
        boolean syncQnx = values.containsKey("featureSyncQnxTheme")
                ? asBool(values.get("featureSyncQnxTheme"), true)
                : prefs.getBoolean(KEY_FEATURE_SYNC_QNX, true);
        if (values.containsKey("featureSyncQnxTheme")) {
            edit.putBoolean(KEY_FEATURE_SYNC_QNX, syncQnx);
        }
        if (values.containsKey("featureOuterMode")) {
            edit.putString(KEY_FEATURE_OUTER, DimThemeSync.normalizeOuterMode(values.get("featureOuterMode")));
        }
        if (values.containsKey("featureCenterSlot")) {
            edit.putString(KEY_FEATURE_CENTER_SLOT, DimThemeSync.normalizeCenterSlot(values.get("featureCenterSlot")));
        }
        if (values.containsKey("featureRightSlot")) {
            edit.putString(KEY_FEATURE_RIGHT_SLOT,
                    DimThemeSync.normalizeRightSlot(values.get("featureRightSlot"), featureMode));
        }
        if (values.containsKey("featureLeftAlignX")) {
            edit.putFloat(KEY_FEATURE_LEFT_X,
                    DimThemeSync.clampOffset((float) asDouble(values.get("featureLeftAlignX"), 0.0)));
        }
        if (values.containsKey("featureLeftAlignY")) {
            edit.putFloat(KEY_FEATURE_LEFT_Y,
                    DimThemeSync.clampOffset((float) asDouble(values.get("featureLeftAlignY"), 0.0)));
        }
        if (values.containsKey("featureRightAlignX")) {
            edit.putFloat(KEY_FEATURE_RIGHT_X,
                    DimThemeSync.clampOffset((float) asDouble(values.get("featureRightAlignX"), 0.0)));
        }
        if (values.containsKey("featureDialScale")) {
            edit.putFloat(KEY_FEATURE_DIAL_SCALE,
                    DimThemeSync.clampScale((float) asDouble(values.get("featureDialScale"), 1.0)));
        }
        if (values.containsKey("featureWallpaper")) {
            edit.putString(KEY_FEATURE_WALLPAPER,
                    DimThemeSync.normalizeWallpaper(values.get("featureWallpaper")));
        }
        if (values.containsKey("featureSpectrumStyle")) {
            edit.putString(KEY_FEATURE_SPECTRUM,
                    DimThemeSync.normalizeSpectrumStyle(values.get("featureSpectrumStyle")));
        }
        if (values.containsKey("featureShowIntegratedLyrics")) {
            edit.putBoolean(KEY_FEATURE_INTEGRATED_LYRICS,
                    asBool(values.get("featureShowIntegratedLyrics"), true));
        }
        if (values.containsKey("featureAlwaysShowTrafficLight")) {
            edit.putBoolean(KEY_FEATURE_ALWAYS_TL,
                    asBool(values.get("featureAlwaysShowTrafficLight"), false));
        }
        if (values.containsKey("featureNavFusionMode")) {
            edit.putString(KEY_FEATURE_NAV_FUSION,
                    DimThemeSync.normalizeNavFusionMode(values.get("featureNavFusionMode")));
        }
        if (values.containsKey("featureCarModel")) {
            edit.putString(KEY_FEATURE_CAR_MODEL,
                    DimThemeSync.normalizeCarModel(values.get("featureCarModel")));
        }
        if (values.containsKey("featureCarStyle")) {
            edit.putString(KEY_FEATURE_CAR_STYLE,
                    DimThemeSync.normalizeCarStyle(values.get("featureCarStyle")));
        }
        edit.apply();

        String targetName = prefs.getString(KEY_DISPLAY_NAME, "");
        if (enabled && DisplayPicker.isFeatureScreen(targetName)) {
            DimThemeSync.sync(context, syncQnx && !DimThemeSync.MODE_SCREENSAVER.equals(featureMode), featureTheme);
        }
        try {
            LauncherRuntime.notifyFeatureScreenChanged(context);
        } catch (RuntimeException | LinkageError ignored) {
        }

        Intent intent = new Intent(context, ClusterLyricsService.class);
        if (!enabled) {
            context.stopService(intent);
            lastReport = "已关闭";
            lastDimReport = "未开启";
            return;
        }
        try {
            context.startService(intent);
        } catch (IllegalStateException background) {
            lastReport = "后台启动被系统拒绝，回到桌面再试";
            return;
        }
        refresh(context);
    }

    public static void apply(Context context, boolean enabled, int displayId, String displayName,
                             float fontSp, boolean solidBackground) {
        Map<String, Object> values = new LinkedHashMap<>();
        values.put("enabled", enabled);
        values.put("displayId", displayId);
        values.put("displayName", displayName == null ? "" : displayName);
        values.put("fontSp", fontSp);
        values.put("solidBackground", solidBackground);
        apply(context, values);
    }

    public static void refresh(Context context) {
        ClusterLyricsService service = live.get();
        if (service != null) {
            final ClusterLyricsService target = service;
            service.handler.post(new Runnable() {
                @Override
                public void run() {
                    target.reconcile("refresh");
                }
            });
            return;
        }
        context.startService(new Intent(context, ClusterLyricsService.class));
    }

    public static boolean enabled(Context context) {
        return context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .getBoolean(KEY_ENABLED, false);
    }

    public static String report() {
        return lastReport;
    }

    public static Map<String, Object> status(Context context) {
        SharedPreferences prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
        migrateLegacyLayout(prefs);
        migrateSavedDisplay(prefs);
        ClusterThemePalette.Theme theme = ClusterThemePalette.fromContext(context);
        Map<String, Object> out = new LinkedHashMap<>();
        out.put("enabled", prefs.getBoolean(KEY_ENABLED, false));
        out.put("displayId", prefs.getInt(KEY_DISPLAY_ID, -1));
        out.put("displayName", prefs.getString(KEY_DISPLAY_NAME, ""));
        out.put("fontSp", prefs.getFloat(KEY_FONT_SP, DEFAULT_FONT_SP));
        out.put("solidBackground", prefs.getBoolean(KEY_BACKGROUND, true));
        out.put("xRatio", prefs.getFloat(KEY_X, ClusterPanelGeometry.DEFAULT_X_RATIO));
        out.put("yRatio", prefs.getFloat(KEY_Y, ClusterPanelGeometry.DEFAULT_LYRIC_Y_RATIO));
        out.put("widthRatio", prefs.getFloat(KEY_WIDTH, ClusterPanelGeometry.DEFAULT_WIDTH_RATIO));
        out.put("rows", prefs.getInt(KEY_ROWS, ClusterPanelGeometry.DEFAULT_ROWS));
        boolean followTheme = prefs.getBoolean(KEY_FOLLOW_THEME, true);
        out.put("followTheme", followTheme);
        out.put("accent", followTheme ? theme.accent : prefs.getInt(KEY_ACCENT, DEFAULT_ACCENT));
        out.put("style", ClusterPanelGeometry.styleName(prefs.getString(KEY_STYLE, ClusterPanelGeometry.STYLE_THEME)));
        out.put("motion", ClusterPanelGeometry.motionName(prefs.getString(KEY_MOTION,
                ClusterPanelGeometry.MOTION_NAME_FLOW)));

        // New unified fields
        out.put("showTrafficLight", prefs.getBoolean(KEY_SHOW_TRAFFIC, true));
        out.put("showLyrics", prefs.getBoolean(KEY_SHOW_LYRICS, true));
        out.put("safeMargin", prefs.getFloat(KEY_SAFE_MARGIN, ClusterPanelGeometry.DEFAULT_SAFE_MARGIN));
        out.put("lyricYRatio", prefs.getFloat(KEY_LYRIC_Y, ClusterPanelGeometry.DEFAULT_LYRIC_Y_RATIO));
        out.put("trafficYRatio", prefs.getFloat(KEY_TRAFFIC_Y, ClusterPanelGeometry.DEFAULT_TRAFFIC_Y_RATIO));
        out.put("trafficScale", ClusterPanelGeometry.trafficScaleName(
                prefs.getString(KEY_TRAFFIC_SCALE, ClusterPanelGeometry.TRAFFIC_SIZE_LARGE)));
        out.put("navCompact", prefs.getBoolean(KEY_NAV_COMPACT, true));
        out.put("nightDim", prefs.getBoolean(KEY_NIGHT_DIM, true));
        out.put("forceDimSwitch", prefs.getBoolean(KEY_FORCE_DIM, false));
        out.put("preferClusterOverNav", prefs.getBoolean(KEY_PREFER_CLUSTER_OVER_NAV, false));
        out.put("showDesktopBackground", prefs.getBoolean(KEY_SHOW_WALLPAPER, true));
        out.put("dimGateReport", lastDimReport);
        out.put("trafficCount", lastTrafficCount);
        out.put("navigating", lastNavigating);
        out.put("nightMode", lastNight);
        out.put("desktopSkin", theme.skin);
        out.put("desktopSkinLabel", ClusterThemePalette.skinLabel(theme.skin));
        out.put("desktopRadius", theme.radiusDp);
        String fMode = DimThemeSync.normalizeMode(prefs.getString(KEY_FEATURE_MODE, DimThemeSync.MODE_TWIN_DIAL));
        out.put("featureMode", fMode);
        out.put("featureTheme", DimThemeSync.normalizeTheme(prefs.getString(KEY_FEATURE_THEME, DimThemeSync.THEME_GOLD)));
        out.put("featureSyncQnxTheme", prefs.getBoolean(KEY_FEATURE_SYNC_QNX, true));
        out.put("featureOuterMode", DimThemeSync.normalizeOuterMode(prefs.getString(KEY_FEATURE_OUTER, "speed")));
        out.put("featureCenterSlot", DimThemeSync.normalizeCenterSlot(prefs.getString(KEY_FEATURE_CENTER_SLOT, "car")));
        out.put("featureRightSlot", DimThemeSync.normalizeRightSlot(
                prefs.getString(KEY_FEATURE_RIGHT_SLOT,
                        DimThemeSync.MODE_MEGA_DIAL.equals(fMode) ? "telemetry" : "trip"),
                fMode));
        out.put("featureLeftAlignX", prefs.getFloat(KEY_FEATURE_LEFT_X, 0f));
        out.put("featureLeftAlignY", prefs.getFloat(KEY_FEATURE_LEFT_Y, 0f));
        out.put("featureRightAlignX", prefs.getFloat(KEY_FEATURE_RIGHT_X, 0f));
        out.put("featureDialScale", prefs.getFloat(KEY_FEATURE_DIAL_SCALE, 1f));
        out.put("featureWallpaper", DimThemeSync.normalizeWallpaper(
                prefs.getString(KEY_FEATURE_WALLPAPER, DimThemeSync.WP_CARBON)));
        out.put("featureSpectrumStyle", DimThemeSync.normalizeSpectrumStyle(
                prefs.getString(KEY_FEATURE_SPECTRUM, DimThemeSync.SPEC_RADIAL)));
        out.put("featureShowIntegratedLyrics", prefs.getBoolean(KEY_FEATURE_INTEGRATED_LYRICS, true));
        out.put("featureAlwaysShowTrafficLight", prefs.getBoolean(KEY_FEATURE_ALWAYS_TL, false));
        out.put("featureNavFusionMode", DimThemeSync.normalizeNavFusionMode(
                prefs.getString(KEY_FEATURE_NAV_FUSION, DimThemeSync.NAV_HUD)));
        out.put("featureCarModel", DimThemeSync.normalizeCarModel(
                prefs.getString(KEY_FEATURE_CAR_MODEL, DimThemeSync.CAR_MODEL_AUTO)));
        out.put("featureCarStyle", DimThemeSync.normalizeCarStyle(
                prefs.getString(KEY_FEATURE_CAR_STYLE, DimThemeSync.CAR_STYLE_PHOTO)));
        out.put("qnxThemeReport", DimThemeSync.report());

        out.put("report", reportForDisplay(prefs.getInt(KEY_DISPLAY_ID, -1)));
        LyricCast.State cast = LyricCast.state();
        out.put("track", cast.title);
        out.put("artist", cast.artist);
        out.put("lyricLines", cast.timeline.lineCount());
        out.put("lyricLabel", cast.sourceLabel);
        out.put("playing", cast.playing);
        return out;
    }

    private static String reportForDisplay(int displayId) {
        String report = lastReport;
        if (!report.startsWith("已投射") || displayId < 0) return report;
        int marker = report.lastIndexOf(" · ");
        String head = marker > 0 ? report.substring(0, marker) : report;
        return head + " · " + describeLyrics();
    }

    public static List<Object> displays(Context context) {
        List<Object> out = new ArrayList<>();
        DisplayManager manager = (DisplayManager) context.getSystemService(Context.DISPLAY_SERVICE);
        if (manager == null) return out;
        int[] presentationIds =
                ids(manager.getDisplays(DisplayManager.DISPLAY_CATEGORY_PRESENTATION));
        for (Display display : manager.getDisplays()) {
            if (display == null || !display.isValid()) continue;
            if (!DisplayPicker.listedForCluster(display.getDisplayId(), display.getName())) continue;
            try {
                DisplayMetrics metrics = new DisplayMetrics();
                display.getRealMetrics(metrics);
                Map<String, Object> row = new LinkedHashMap<>();
                row.put("id", display.getDisplayId());
                row.put("name", display.getName());
                row.put("presentation", contains(presentationIds, display.getDisplayId()));
                row.put("width", metrics.widthPixels);
                row.put("height", metrics.heightPixels);
                row.put("densityDpi", metrics.densityDpi);
                row.put("label", DisplayPicker.label(display.getName(), display.getDisplayId(),
                        metrics.widthPixels, metrics.heightPixels, metrics.densityDpi));
                out.add(row);
            } catch (Exception skipped) {
                // Skip vanishing display mid-enumeration.
            }
        }
        java.util.Collections.sort(out, (a, b) -> {
            String na = String.valueOf(((Map<?, ?>) a).get("name"));
            String nb = String.valueOf(((Map<?, ?>) b).get("name"));
            return Integer.compare(DisplayPicker.sortRank(na), DisplayPicker.sortRank(nb));
        });
        return out;
    }

    // ---- periodic feed (media + traffic lights + day/night + DIM gate) ----

    private void startFeed() {
        if (feedRunning) return;
        feedRunning = true;
        handler.post(feed);
    }

    private void stopFeed() {
        if (!feedRunning) return;
        feedRunning = false;
        handler.removeCallbacks(feed);
        try {
            LauncherRuntime.get(this).releaseMediaCast();
        } catch (RuntimeException | LinkageError ignored) {
        }
    }

    private void pump() {
        JSONObject tlSnapshot = null;
        boolean night = false;
        try {
            LauncherRuntime rt = LauncherRuntime.get(this);
            rt.pumpMediaCast();
            tlSnapshot = rt.trafficLightsSnapshot();
            night = rt.isNightMode();
        } catch (RuntimeException | LinkageError ignored) {
        }

        boolean navigating = tlSnapshot != null && tlSnapshot.optBoolean("navigating", false);
        if (navigating) {
            try {
                LauncherRuntime rt = LauncherRuntime.get(this);
                if (!rt.isSelectedNavigationRunning()) {
                    rt.clearStaleNavigation();
                    navigating = false;
                }
            } catch (RuntimeException | LinkageError ignored) {
            }
        }
        boolean stateChanged = (navigating != currentNavigating) || (night != currentNight);
        currentNavigating = navigating;
        currentNight = night;
        lastNavigating = navigating;
        lastNight = night;

        SharedPreferences prefs = getSharedPreferences(PREFS, Context.MODE_PRIVATE);
        if (dimGate != null) {
            dimGate.sync(prefs.getBoolean(KEY_FORCE_DIM, false), navigating,
                    prefs.getBoolean(KEY_PREFER_CLUSTER_OVER_NAV, false));
            lastDimReport = dimGate.report();
        }
        syncWallpaper(prefs);

        if (trafficPanel != null) {
            boolean showTraffic = prefs.getBoolean(KEY_SHOW_TRAFFIC, true);
            trafficPanel.updateSnapshot(showTraffic ? tlSnapshot : null);
            lastTrafficCount = trafficPanel.lightCount();
            int wantVis = showTraffic && trafficPanel.hasVisibleLights() ? View.VISIBLE : View.GONE;
            if (trafficPanel.getVisibility() != wantVis) {
                trafficPanel.setVisibility(wantVis);
            }
            if (wantVis == View.VISIBLE) {
                layoutTrafficWindow(prefs);
            }
        }

        if (stateChanged) {
            restyle();
        }

        if (lyricPanel != null && LyricCast.state() != lastDrawn) startFrames();
        if (lyricPanel != null && ++pumpTicks % 2 == 0) startFrames();

        if (lyricPanel != null && !healthy(lyricPanel)
                && System.currentTimeMillis() - lastHealthRetry > 5000) {
            lastHealthRetry = System.currentTimeMillis();
            reattach("health:" + describe(lyricPanel));
        }
    }

    private static boolean healthy(View view) {
        try {
            return view.isAttachedToWindow() && view.getParent() != null;
        } catch (RuntimeException gone) {
            return false;
        }
    }

    private static String describe(View view) {
        try {
            return view.isAttachedToWindow() ? "detached-from-parent" : "detached-from-window";
        } catch (RuntimeException gone) {
            return "unreadable";
        }
    }

    // ---- attach / detach ----

    private void reconcile(String reason) {
        if (!enabled(this)) {
            stopFeed();
            if (dimGate != null) {
                dimGate.release(currentNavigating);
                lastDimReport = dimGate.report();
            }
            detach(reason + ":disabled");
            return;
        }
        if (!android.provider.Settings.canDrawOverlays(this)) {
            detach(reason + ":no-overlay-permission");
            lastReport = "缺少「显示在其他应用上层」权限";
            return;
        }
        if (displays == null) displays = (DisplayManager) getSystemService(Context.DISPLAY_SERVICE);
        if (displays == null) return;

        Display[] raw = displays.getDisplays();
        java.util.ArrayList<Display> kept = new java.util.ArrayList<>();
        for (Display display : raw) {
            if (display == null || !display.isValid()) continue;
            if (display.getDisplayId() > 0
                    && !DisplayPicker.listedForCluster(display.getDisplayId(), display.getName())) {
                continue;
            }
            kept.add(display);
        }
        Display[] all = kept.toArray(new Display[0]);
        int[] ids = ids(all);
        int[] presentationIds =
                ids(displays.getDisplays(DisplayManager.DISPLAY_CATEGORY_PRESENTATION));
        String[] names = new String[all.length];
        boolean[] presentation = new boolean[all.length];
        for (int i = 0; i < all.length; i++) {
            names[i] = all[i] == null ? "" : all[i].getName();
            presentation[i] = all[i] != null && contains(presentationIds, all[i].getDisplayId());
        }
        SharedPreferences prefs = getSharedPreferences(PREFS, Context.MODE_PRIVATE);
        migrateSavedDisplay(prefs);
        int picked = DisplayPicker.pick(ids, names, presentation,
                prefs.getString(KEY_DISPLAY_NAME, ""), prefs.getInt(KEY_DISPLAY_ID, -1));
        if (picked < 0) {
            detach(reason + ":no-target");
            return;
        }
        Display target = all[picked];
        if (DisplayPicker.isFeatureScreen(target.getName())) {
            String fMode = DimThemeSync.normalizeMode(prefs.getString(KEY_FEATURE_MODE, DimThemeSync.MODE_TWIN_DIAL));
            String fTheme = DimThemeSync.normalizeTheme(prefs.getString(KEY_FEATURE_THEME, DimThemeSync.THEME_GOLD));
            boolean syncQnx = prefs.getBoolean(KEY_FEATURE_SYNC_QNX, true);
            String label = "UNI特色屏 · " + DimThemeSync.modeLabel(fMode);
            DimThemeSync.sync(this, syncQnx && !DimThemeSync.MODE_SCREENSAVER.equals(fMode), fTheme);
            if (attachedDisplayId == target.getDisplayId() && showing(featureCast)
                    && lyricPanel == null && wallpaperPanel == null && trafficPanel == null) {
                lastReport = label;
                startFeed();
                return;
            }
            attachFeatureScreen(target);
            return;
        }
        if (DisplayPicker.isDesktopMirror(target.getName())) {
            if (attachedDisplayId == target.getDisplayId() && showing(mirrorCast)
                    && lyricPanel == null && wallpaperPanel == null && trafficPanel == null) {
                lastReport = "已投射 · 桌面镜像屏 · ID " + target.getDisplayId();
                startFeed();
                return;
            }
            attachDesktopMirror(target);
            return;
        }
        if (target.getDisplayId() == attachedDisplayId && lyricPanel != null
                && trafficPanel != null && wallpaperPanel != null) {
            restyle();
            return;
        }
        attach(target, reason);
    }

    private void restyle() {
        WindowManager windows = displayWindows;
        if (windows == null || lyricPanel == null || trafficPanel == null) return;
        Display display = displays == null ? null : displays.getDisplay(attachedDisplayId);
        if (display == null || !display.isValid()) return;
        try {
            SharedPreferences prefs = getSharedPreferences(PREFS, Context.MODE_PRIVATE);
            syncWallpaper(prefs);
            DisplayMetrics metrics = new DisplayMetrics();
            display.getRealMetrics(metrics);
            float density = metrics.density <= 0 ? 1f : metrics.density;
            ClusterThemePalette.Theme theme = ClusterThemePalette.fromContext(this);
            boolean frameless = ClusterPanelGeometry.STYLE_PLAIN.equals(
                    ClusterPanelGeometry.styleName(prefs.getString(KEY_STYLE, ClusterPanelGeometry.STYLE_THEME)))
                    || !prefs.getBoolean(KEY_BACKGROUND, true);
            boolean followTheme = prefs.getBoolean(KEY_FOLLOW_THEME, true);
            int accent = followTheme ? theme.accent : prefs.getInt(KEY_ACCENT, DEFAULT_ACCENT);
            boolean nightDim = prefs.getBoolean(KEY_NIGHT_DIM, true) && currentNight;
            boolean navCompact = prefs.getBoolean(KEY_NAV_COMPACT, true)
                    && currentNavigating
                    && !prefs.getBoolean(KEY_PREFER_CLUSTER_OVER_NAV, false);
            boolean showLyrics = prefs.getBoolean(KEY_SHOW_LYRICS, true);
            boolean showTraffic = prefs.getBoolean(KEY_SHOW_TRAFFIC, true);
            float safeMargin = prefs.getFloat(KEY_SAFE_MARGIN, ClusterPanelGeometry.DEFAULT_SAFE_MARGIN);
            float lyricY = prefs.getFloat(KEY_LYRIC_Y, ClusterPanelGeometry.DEFAULT_LYRIC_Y_RATIO);
            float fontPx = prefs.getFloat(KEY_FONT_SP, DEFAULT_FONT_SP) * density;
            int motion = ClusterPanelGeometry.motionOf(prefs.getString(KEY_MOTION,
                    ClusterPanelGeometry.MOTION_NAME_FLOW));

            // 1. Update bottom pure-lyrics window
            lyricPanel.configureUnified(theme, density, fontPx, accent, frameless,
                    motion, nightDim, navCompact);
            lyricPanel.setVisibility(showLyrics ? View.VISIBLE : View.GONE);
            WindowManager.LayoutParams lp = (WindowManager.LayoutParams) lyricPanel.getLayoutParams();
            if (lp != null) {
                int lw = ClusterPanelGeometry.lyricPanelWidth(metrics.widthPixels, safeMargin);
                int lh = ClusterPanelGeometry.lyricPanelHeight(metrics.heightPixels, navCompact);
                int[] lo = ClusterPanelGeometry.origin(metrics.widthPixels, metrics.heightPixels,
                        lw, lh, 0.5f, lyricY);
                lp.width = lw;
                lp.height = lh;
                lp.x = lo[0];
                lp.y = lo[1];
                windows.updateViewLayout(lyricPanel, lp);
            }

            // 2. Update top-centered traffic light window
            String tlScale = prefs.getString(KEY_TRAFFIC_SCALE, ClusterPanelGeometry.TRAFFIC_SIZE_LARGE);
            trafficPanel.configure(theme, density, tlScale, frameless, nightDim);
            trafficPanel.setVisibility(showTraffic && trafficPanel.hasVisibleLights() ? View.VISIBLE : View.GONE);
            layoutTrafficWindow(prefs);

            if (dimGate != null) {
                dimGate.sync(prefs.getBoolean(KEY_FORCE_DIM, false), currentNavigating,
                        prefs.getBoolean(KEY_PREFER_CLUSTER_OVER_NAV, false));
                lastDimReport = dimGate.report();
            }
        } catch (Exception gone) {
            detach("restyle-failed");
            scheduleRetry("restyle-failed");
        }
    }

    static void migrateLegacyLayout(SharedPreferences prefs) {
        if (prefs == null) return;
        SharedPreferences.Editor edit = null;
        if (prefs.contains(KEY_SAFE_MARGIN)
                && ClusterPanelGeometry.nearly(prefs.getFloat(KEY_SAFE_MARGIN, 0f),
                ClusterPanelGeometry.LEGACY_SAFE_MARGIN)) {
            edit = prefs.edit();
            edit.putFloat(KEY_SAFE_MARGIN, ClusterPanelGeometry.DEFAULT_SAFE_MARGIN);
        }
        if (prefs.contains(KEY_LYRIC_Y)
                && ClusterPanelGeometry.nearly(prefs.getFloat(KEY_LYRIC_Y, 0f),
                ClusterPanelGeometry.LEGACY_LYRIC_Y_RATIO)) {
            if (edit == null) edit = prefs.edit();
            edit.putFloat(KEY_LYRIC_Y, ClusterPanelGeometry.DEFAULT_LYRIC_Y_RATIO);
        }
        if (prefs.contains(KEY_Y)
                && ClusterPanelGeometry.nearly(prefs.getFloat(KEY_Y, 0f),
                ClusterPanelGeometry.LEGACY_LYRIC_Y_RATIO)) {
            if (edit == null) edit = prefs.edit();
            edit.putFloat(KEY_Y, ClusterPanelGeometry.DEFAULT_LYRIC_Y_RATIO);
        }
        if (prefs.contains(KEY_TRAFFIC_Y)
                && ClusterPanelGeometry.nearly(prefs.getFloat(KEY_TRAFFIC_Y, 0f),
                ClusterPanelGeometry.LEGACY_TRAFFIC_Y_RATIO)) {
            if (edit == null) edit = prefs.edit();
            edit.putFloat(KEY_TRAFFIC_Y, ClusterPanelGeometry.DEFAULT_TRAFFIC_Y_RATIO);
        }
        if (edit != null) edit.apply();
    }

    static void migrateSavedDisplay(SharedPreferences prefs) {
        if (prefs == null) return;
        String saved = prefs.getString(KEY_DISPLAY_NAME, "");
        String migrated = DisplayPicker.migratedDisplayName(saved);
        if (migrated.equals(saved)) return;
        prefs.edit().putString(KEY_DISPLAY_NAME, migrated).putInt(KEY_DISPLAY_ID, -1).apply();
    }

    public static JSONObject featureScreenJson(Context context) {
        JSONObject out = new JSONObject();
        if (context == null) return out;
        SharedPreferences prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
        String mode = DimThemeSync.normalizeMode(prefs.getString(KEY_FEATURE_MODE, DimThemeSync.MODE_TWIN_DIAL));
        try {
            out.put("mode", mode)
                    .put("theme", DimThemeSync.normalizeTheme(prefs.getString(KEY_FEATURE_THEME, DimThemeSync.THEME_GOLD)))
                    .put("syncQnxTheme", prefs.getBoolean(KEY_FEATURE_SYNC_QNX, true))
                    .put("outerMode", DimThemeSync.normalizeOuterMode(prefs.getString(KEY_FEATURE_OUTER, "speed")))
                    .put("centerSlot", DimThemeSync.normalizeCenterSlot(prefs.getString(KEY_FEATURE_CENTER_SLOT, "car")))
                    .put("rightSlot", DimThemeSync.normalizeRightSlot(
                            prefs.getString(KEY_FEATURE_RIGHT_SLOT,
                                    DimThemeSync.MODE_MEGA_DIAL.equals(mode) ? "telemetry" : "trip"),
                            mode))
                    .put("leftAlignX", prefs.getFloat(KEY_FEATURE_LEFT_X, 0f))
                    .put("leftAlignY", prefs.getFloat(KEY_FEATURE_LEFT_Y, 0f))
                    .put("rightAlignX", prefs.getFloat(KEY_FEATURE_RIGHT_X, 0f))
                    .put("dialScale", prefs.getFloat(KEY_FEATURE_DIAL_SCALE, 1f))
                    .put("wallpaper", DimThemeSync.normalizeWallpaper(
                            prefs.getString(KEY_FEATURE_WALLPAPER, DimThemeSync.WP_CARBON)))
                    .put("spectrumStyle", DimThemeSync.normalizeSpectrumStyle(
                            prefs.getString(KEY_FEATURE_SPECTRUM, DimThemeSync.SPEC_RADIAL)))
                    .put("showIntegratedLyrics", prefs.getBoolean(KEY_FEATURE_INTEGRATED_LYRICS, true))
                    .put("alwaysShowTrafficLight", prefs.getBoolean(KEY_FEATURE_ALWAYS_TL, false))
                    .put("navFusionMode", DimThemeSync.normalizeNavFusionMode(
                            prefs.getString(KEY_FEATURE_NAV_FUSION, DimThemeSync.NAV_HUD)))
                    .put("carModel", DimThemeSync.normalizeCarModel(
                            prefs.getString(KEY_FEATURE_CAR_MODEL, DimThemeSync.CAR_MODEL_AUTO)))
                    .put("carStyle", DimThemeSync.normalizeCarStyle(
                            prefs.getString(KEY_FEATURE_CAR_STYLE, DimThemeSync.CAR_STYLE_PHOTO)));
        } catch (Exception ignored) {
        }
        return out;
    }

    private void attachFeatureScreen(Display target) {
        detach("feature-screen");
        SharedPreferences prefs = getSharedPreferences(PREFS, Context.MODE_PRIVATE);
        String modeLabel = "UNI特色屏 · " + DimThemeSync.modeLabel(
                prefs.getString(KEY_FEATURE_MODE, DimThemeSync.MODE_TWIN_DIAL));
        Display panel = UniVirtualDisplayService.findClusterPanel(displays);
        if (panel == null) {
            attachedDisplayId = target.getDisplayId();
            lastReport = modeLabel;
            startFeed();
            return;
        }
        try {
            featureCast = new FeatureScreenPresentation(
                    this, panel, LauncherRuntime.get(this));
            featureCast.show();
            attachedDisplayId = target.getDisplayId();
            lastReport = modeLabel;
            startFeed();
        } catch (Exception | LinkageError failed) {
            featureCast = null;
            scheduleRetry("feature-screen:" + failed.getClass().getSimpleName());
        }
    }

    private void attachDesktopMirror(Display target) {
        detach("desktop-mirror");
        Display panel = UniVirtualDisplayService.findClusterPanel(displays);
        if (panel == null) {
            attachedDisplayId = target.getDisplayId();
            lastReport = "已投射 · 桌面镜像屏 · ID " + target.getDisplayId();
            startFeed();
            return;
        }
        try {
            UniVirtualDisplayService.ensureStarted(this);
            mirrorCast = new MirrorClusterPresentation(this, panel);
            mirrorCast.show();
            attachedDisplayId = target.getDisplayId();
            lastReport = "已投射 · 桌面镜像屏 · ID " + target.getDisplayId();
            startFeed();
        } catch (Exception | LinkageError failed) {
            mirrorCast = null;
            UniVirtualDisplayService.bindMirrorSurface(null);
            scheduleRetry("desktop-mirror:" + failed.getClass().getSimpleName());
        }
    }

    private static boolean showing(android.app.Presentation presentation) {
        try {
            return presentation != null && presentation.isShowing();
        } catch (RuntimeException gone) {
            return false;
        }
    }

    private void syncWallpaper(SharedPreferences prefs) {
        ClusterWallpaperView view = wallpaperPanel;
        if (view == null || prefs == null) return;
        boolean show = prefs.getBoolean(KEY_SHOW_WALLPAPER, true) && !currentNavigating;
        view.setVisibility(show ? View.VISIBLE : View.GONE);
        boolean nightDim = prefs.getBoolean(KEY_NIGHT_DIM, true) && currentNight;
        view.setNightDim(nightDim);
        if (!show) return;
        ClusterWallpaperSource.Spec spec = ClusterWallpaperSource.fromContext(this, currentNight);
        view.setFallbackColor(spec.fallbackColor);
        if (spec.key.equals(wallpaperKey) && view.getWidth() > 0) return;
        Display display = displays == null ? null : displays.getDisplay(attachedDisplayId);
        int reqW = 1920;
        int reqH = 720;
        if (display != null) {
            DisplayMetrics metrics = new DisplayMetrics();
            display.getRealMetrics(metrics);
            if (metrics.widthPixels > 0) reqW = metrics.widthPixels;
            if (metrics.heightPixels > 0) reqH = metrics.heightPixels;
        }
        view.setBitmap(ClusterWallpaperSource.decode(this, spec, reqW, reqH));
        wallpaperKey = spec.key;
    }

    private void layoutTrafficWindow(SharedPreferences prefs) {
        if (trafficPanel == null || displayWindows == null) return;
        Display display = displays == null ? null : displays.getDisplay(attachedDisplayId);
        if (display == null || !display.isValid()) return;
        try {
            DisplayMetrics metrics = new DisplayMetrics();
            display.getRealMetrics(metrics);
            int[] sz = trafficPanel.desiredSize();
            float ty = prefs.getFloat(KEY_TRAFFIC_Y, ClusterPanelGeometry.DEFAULT_TRAFFIC_Y_RATIO);
            int[] origin = ClusterPanelGeometry.origin(metrics.widthPixels, metrics.heightPixels,
                    sz[0], sz[1], 0.5f, ty);
            WindowManager.LayoutParams tp = (WindowManager.LayoutParams) trafficPanel.getLayoutParams();
            if (tp != null && (tp.width != sz[0] || tp.height != sz[1] || tp.x != origin[0] || tp.y != origin[1])) {
                tp.width = sz[0];
                tp.height = sz[1];
                tp.x = origin[0];
                tp.y = origin[1];
                displayWindows.updateViewLayout(trafficPanel, tp);
            }
        } catch (Exception ignored) {
        }
    }

    private void reattach(String reason) {
        if (displayWindows == null || featureCast != null || mirrorCast != null) {
            detach(reason + ":virtual");
            reconcile(reason);
            return;
        }
        Display display = displays == null ? null : displays.getDisplay(attachedDisplayId);
        if (display == null || !display.isValid()) {
            detach(reason + ":gone");
            reconcile(reason);
            return;
        }
        attach(display, reason);
    }

    private WindowManager.LayoutParams overlayParams(int width, int height, int x, int y, String title) {
        WindowManager.LayoutParams params = new WindowManager.LayoutParams(
                width,
                height,
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
                        ? WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
                        : WindowManager.LayoutParams.TYPE_PHONE,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
                        | WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE
                        | WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL
                        | WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN
                        | WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS
                        | WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED,
                PixelFormat.TRANSLUCENT);
        params.gravity = Gravity.TOP | Gravity.START;
        params.x = x;
        params.y = y;
        params.setTitle(title);
        return params;
    }

    private void attach(Display target, String reason) {
        detach(reason + ":reattach");
        try {
            Context displayContext = createDisplayContext(target);
            WindowManager windows =
                    (WindowManager) displayContext.getSystemService(Context.WINDOW_SERVICE);
            if (windows == null) {
                scheduleRetry(reason + ":no-window-manager");
                return;
            }
            DisplayMetrics metrics = new DisplayMetrics();
            target.getRealMetrics(metrics);
            float density = metrics.density <= 0 ? 1f : metrics.density;
            SharedPreferences prefs = getSharedPreferences(PREFS, Context.MODE_PRIVATE);
            ClusterThemePalette.Theme theme = ClusterThemePalette.fromContext(this);
            boolean frameless = ClusterPanelGeometry.STYLE_PLAIN.equals(
                    ClusterPanelGeometry.styleName(prefs.getString(KEY_STYLE, ClusterPanelGeometry.STYLE_THEME)))
                    || !prefs.getBoolean(KEY_BACKGROUND, true);
            boolean followTheme = prefs.getBoolean(KEY_FOLLOW_THEME, true);
            int accent = followTheme ? theme.accent : prefs.getInt(KEY_ACCENT, DEFAULT_ACCENT);
            boolean nightDim = prefs.getBoolean(KEY_NIGHT_DIM, true) && currentNight;
            boolean navCompact = prefs.getBoolean(KEY_NAV_COMPACT, true)
                    && currentNavigating
                    && !prefs.getBoolean(KEY_PREFER_CLUSTER_OVER_NAV, false);
            boolean showLyrics = prefs.getBoolean(KEY_SHOW_LYRICS, true);
            boolean showTraffic = prefs.getBoolean(KEY_SHOW_TRAFFIC, true);
            float safeMargin = prefs.getFloat(KEY_SAFE_MARGIN, ClusterPanelGeometry.DEFAULT_SAFE_MARGIN);
            float lyricY = prefs.getFloat(KEY_LYRIC_Y, ClusterPanelGeometry.DEFAULT_LYRIC_Y_RATIO);
            float trafficY = prefs.getFloat(KEY_TRAFFIC_Y, ClusterPanelGeometry.DEFAULT_TRAFFIC_Y_RATIO);
            float fontPx = prefs.getFloat(KEY_FONT_SP, DEFAULT_FONT_SP) * density;
            int motion = ClusterPanelGeometry.motionOf(prefs.getString(KEY_MOTION,
                    ClusterPanelGeometry.MOTION_NAME_FLOW));

            // Window #0: desktop wallpaper fills the presentation layer when Amap is idle.
            ClusterWallpaperView wallView = new ClusterWallpaperView(displayContext);
            windows.addView(wallView, overlayParams(
                    metrics.widthPixels, metrics.heightPixels, 0, 0, "UNI 仪表背景"));
            wallpaperPanel = wallView;
            wallpaperKey = "";
            syncWallpaper(prefs);

            // Window #1: Top-centered Traffic Light (starts GONE until live signal arrives)
            ClusterTrafficLightView tlView = new ClusterTrafficLightView(displayContext);
            String tlScale = prefs.getString(KEY_TRAFFIC_SCALE, ClusterPanelGeometry.TRAFFIC_SIZE_LARGE);
            tlView.configure(theme, density, tlScale, frameless, nightDim);
            tlView.setVisibility(View.GONE);
            int[] tlSize = tlView.desiredSize();
            int[] tlOrigin = ClusterPanelGeometry.origin(metrics.widthPixels, metrics.heightPixels,
                    tlSize[0], tlSize[1], 0.5f, trafficY);
            windows.addView(tlView, overlayParams(tlSize[0], tlSize[1], tlOrigin[0], tlOrigin[1], "UNI 仪表红绿灯"));

            // Window #2: Bottom-centered Pure Lyrics
            ClusterLyricsView lyrView = new ClusterLyricsView(displayContext);
            lyrView.configureUnified(theme, density, fontPx, accent, frameless,
                    motion, nightDim, navCompact);
            lyrView.setVisibility(showLyrics ? View.VISIBLE : View.GONE);
            int lw = ClusterPanelGeometry.lyricPanelWidth(metrics.widthPixels, safeMargin);
            int lh = ClusterPanelGeometry.lyricPanelHeight(metrics.heightPixels, navCompact);
            int[] lo = ClusterPanelGeometry.origin(metrics.widthPixels, metrics.heightPixels,
                    lw, lh, 0.5f, lyricY);
            windows.addView(lyrView, overlayParams(lw, lh, lo[0], lo[1], "UNI 仪表歌词"));

            trafficPanel = tlView;
            lyricPanel = lyrView;
            displayWindows = windows;
            attachedDisplayId = target.getDisplayId();
            failures = 0;
            lastReport = "已投射 · " + target.getName() + " · ID " + target.getDisplayId()
                    + " · " + describeLyrics();
            if (!showTraffic) lastTrafficCount = 0;

            startFrames();
            startFeed();
        } catch (Exception | LinkageError failed) {
            wallpaperPanel = null;
            trafficPanel = null;
            lyricPanel = null;
            displayWindows = null;
            attachedDisplayId = -1;
            wallpaperKey = "";
            scheduleRetry(reason + ":" + failed.getClass().getSimpleName());
        }
    }

    private static String describeLyrics() {
        LyricCast.State cast = LyricCast.state();
        int lines = cast.timeline.lineCount();
        if (lines > 0) {
            return (cast.sourceLabel.isEmpty() ? "歌词" : cast.sourceLabel) + " " + lines + " 行";
        }
        return cast.title.isEmpty() ? "尚未拿到曲目" : "正在匹配歌词";
    }

    private void detach(String reason) {
        stopFrames();
        if (displayWindows != null) {
            if (trafficPanel != null) {
                try { displayWindows.removeViewImmediate(trafficPanel); } catch (Exception ignored) {}
            }
            if (lyricPanel != null) {
                try { displayWindows.removeViewImmediate(lyricPanel); } catch (Exception ignored) {}
            }
            if (wallpaperPanel != null) {
                try { displayWindows.removeViewImmediate(wallpaperPanel); } catch (Exception ignored) {}
            }
        }
        if (wallpaperPanel != null) wallpaperPanel.release();
        wallpaperPanel = null;
        trafficPanel = null;
        lyricPanel = null;
        displayWindows = null;
        if (featureCast != null) {
            try { featureCast.dismiss(); } catch (Exception ignored) {}
            featureCast = null;
        }
        if (mirrorCast != null) {
            try { mirrorCast.dismiss(); } catch (Exception ignored) {}
            mirrorCast = null;
        }
        UniVirtualDisplayService.bindMirrorSurface(null);
        attachedDisplayId = -1;
        wallpaperKey = "";
        if (lastReport.startsWith("已投射")) lastReport = "已断开 · " + reason;
    }

    private void scheduleRetry(String reason) {
        failures++;
        if (failures <= 1 || reason.startsWith("retry")) {
            lastReport = "投射失败 · " + reason;
        }
        long delay = Math.min(RETRY_MAX_MS, RETRY_MIN_MS << Math.min(5, Math.max(0, failures - 1)));
        handler.postDelayed(() -> reconcile("retry"), delay);
    }

    // ---- lyric frames ----

    private void startFrames() {
        if (frameScheduled) return;
        frameScheduled = true;
        handler.postDelayed(frameRunner, FRAME_MS);
    }

    private void stopFrames() {
        handler.removeCallbacks(lineWake);
        if (!frameScheduled) return;
        handler.removeCallbacks(frameRunner);
        frameScheduled = false;
    }

    private void tickLyrics() {
        ClusterLyricsView view = lyricPanel;
        if (view == null) return;
        LyricCast.State state = LyricCast.state();
        lastDrawn = state;
        view.setState(state, System.currentTimeMillis());
        view.invalidate();
        if (view.animates() && state.playing && state.hasTimeline()) {
            startFrames();
            return;
        }
        scheduleLineWake(state);
    }

    private void scheduleLineWake(LyricCast.State state) {
        handler.removeCallbacks(lineWake);
        if (lyricPanel == null || state == null || !state.playing || !state.hasTimeline()) return;
        long now = System.currentTimeMillis();
        long songNow = state.positionAt(now);
        LyricTimeline.Cursor cursor = state.cursorAt(now);
        long boundary = -1;
        for (LyricTimeline.Nearby near : cursor.nearby) {
            if (near.offset > 0 && near.timeMs > songNow) {
                boundary = near.timeMs;
                break;
            }
        }
        if (boundary <= songNow && cursor.lineDurationMs > 0) {
            boundary = cursor.lineStartMs + cursor.lineDurationMs;
        }
        long waitMs = 1500;
        if (boundary > songNow) {
            waitMs = Math.max(60, Math.min(1500, (long) ((boundary - songNow) / state.speed)));
        }
        handler.postDelayed(lineWake, waitMs);
    }

    // ---- small helpers ----

    private static int asInt(Object value, int fallback) {
        if (value instanceof Number) return ((Number) value).intValue();
        if (value instanceof String) {
            try { return Integer.parseInt(((String) value).trim()); }
            catch (NumberFormatException ignored) { return fallback; }
        }
        return fallback;
    }

    private static double asDouble(Object value, double fallback) {
        if (value instanceof Number) return ((Number) value).doubleValue();
        if (value instanceof String) {
            try { return Double.parseDouble(((String) value).trim()); }
            catch (NumberFormatException ignored) { return fallback; }
        }
        return fallback;
    }

    private static boolean asBool(Object value, boolean fallback) {
        if (value instanceof Boolean) return (Boolean) value;
        if (value instanceof Number) return ((Number) value).intValue() != 0;
        if (value instanceof String) return Boolean.parseBoolean((String) value);
        return fallback;
    }

    private static int[] ids(Display[] all) {
        int[] out = new int[all.length];
        for (int i = 0; i < all.length; i++) {
            out[i] = all[i] == null || !all[i].isValid() ? -1 : all[i].getDisplayId();
        }
        return out;
    }

    private static boolean contains(int[] values, int want) {
        for (int value : values) if (value == want) return true;
        return false;
    }
}
