package xyz.i4o.uni.launcher.integration.display;

import android.app.Presentation;
import android.content.Context;
import android.graphics.Color;
import android.graphics.PixelFormat;
import android.graphics.drawable.ColorDrawable;
import android.os.Bundle;
import android.view.Display;
import android.view.WindowManager;

import org.json.JSONObject;

import io.flutter.embedding.android.FlutterTextureView;
import io.flutter.embedding.android.FlutterView;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.EventChannel;
import io.flutter.plugin.common.MethodChannel;
import xyz.i4o.uni.launcher.LauncherEngines;
import xyz.i4o.uni.launcher.LauncherRuntime;
import xyz.i4o.uni.launcher.SharedWallpaperVideo;
import xyz.i4o.uni.launcher.audio.SpectrumBridge;
import xyz.i4o.uni.launcher.log.LogBridge;
import xyz.i4o.uni.launcher.platform.SharedNavMirror;

/** Full-screen screensaver host used by UNI特色屏 and the HDMI cluster cast. */
final class FeatureScreenPresentation extends Presentation {
    private final LauncherRuntime runtime;
    private FlutterEngine engine;
    private FlutterView view;
    private SpectrumBridge spectrum;
    private SharedWallpaperVideo.Client wallpaperVideo;
    private MethodChannel wallpaperEvents;
    private MethodChannel methods;
    private EventChannel events;
    private EventChannel.EventSink sink;
    private final LauncherRuntime.StaticCursor cursor = new LauncherRuntime.StaticCursor();
    private String lastPacket = "";

    FeatureScreenPresentation(Context outer, Display display, LauncherRuntime runtime) {
        super(outer, display);
        this.runtime = runtime;
    }

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        WindowManager.LayoutParams attrs = getWindow() == null ? null : getWindow().getAttributes();
        if (getWindow() != null) {
            getWindow().addFlags(WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
                    | WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL
                    | WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED);
            getWindow().setFormat(PixelFormat.TRANSLUCENT);
            getWindow().setBackgroundDrawable(new ColorDrawable(Color.TRANSPARENT));
            if (attrs != null) {
                attrs.width = WindowManager.LayoutParams.MATCH_PARENT;
                attrs.height = WindowManager.LayoutParams.MATCH_PARENT;
                getWindow().setAttributes(attrs);
            }
        }
        engine = LauncherEngines.create(getContext(), "featureScreenMain", false);
        spectrum = SpectrumBridge.attach(getContext(), engine);
        LogBridge.attach(getContext(), engine);
        wallpaperEvents = new MethodChannel(engine.getDartExecutor().getBinaryMessenger(),
                "xyz.i4o.uni.launcher/wallpaper-video");
        // Cap secondary display video texture to cluster resolution (1920x720)
        // and share the single process-wide hardware decoder with MainActivity.
        wallpaperVideo = SharedWallpaperVideo.attach(getContext(), engine.getRenderer(),
                wallpaperEvents, 1920, 720);
        methods = new MethodChannel(engine.getDartExecutor().getBinaryMessenger(),
                "xyz.i4o.uni.launcher/platform");
        methods.setMethodCallHandler((call, result) -> {
            try {
                if ("snapshot".equals(call.method)) {
                    result.success(packet());
                } else if ("prelude".equals(call.method)) {
                    result.success(runtime.prelude().toString());
                } else if ("action".equals(call.method)) {
                    String raw = (String) call.arguments;
                    if (raw == null || raw.length() > 8192) {
                        result.error("invalid", "操作无效", null);
                        return;
                    }
                    runtime.handle(new JSONObject(raw));
                    result.success(null);
                } else if ("playWallpaperVideo".equals(call.method)) {
                    if (wallpaperVideo == null) {
                        result.success(null);
                        return;
                    }
                    wallpaperVideo.play(call.argument("cover"), call.<Integer>argument("owner"), result);
                } else if ("setWallpaperVideoPlaying".equals(call.method)) {
                    if (wallpaperVideo != null) {
                        wallpaperVideo.setPlaying(call.<Integer>argument("owner"),
                                Boolean.TRUE.equals(call.argument("playing")));
                    }
                    result.success(null);
                } else if ("stopWallpaperVideo".equals(call.method)) {
                    if (wallpaperVideo != null) {
                        wallpaperVideo.stop((Integer) call.arguments);
                    }
                    result.success(null);
                } else if ("attachNavMirror".equals(call.method)) {
                    if (engine == null) {
                        result.success(null);
                        return;
                    }
                    int maxW = call.argument("maxWidth") instanceof Number
                            ? ((Number) call.argument("maxWidth")).intValue() : 1920;
                    int maxH = call.argument("maxHeight") instanceof Number
                            ? ((Number) call.argument("maxHeight")).intValue() : 720;
                    result.success(SharedNavMirror.attachSecondary(this, engine.getRenderer(), maxW, maxH));
                } else if ("detachNavMirror".equals(call.method)) {
                    SharedNavMirror.detachSecondary(this);
                    result.success(null);
                } else if ("mark".equals(call.method)) {
                    result.success(null);
                } else {
                    result.notImplemented();
                }
            } catch (Exception failed) {
                result.error("unavailable", "操作暂不可用", null);
            }
        });
        events = new EventChannel(engine.getDartExecutor().getBinaryMessenger(),
                "xyz.i4o.uni.launcher/events");
        events.setStreamHandler(new EventChannel.StreamHandler() {
            @Override
            public void onListen(Object args, EventChannel.EventSink next) {
                sink = next;
                lastPacket = "";
                runtime.addListener(FeatureScreenPresentation.this, FeatureScreenPresentation.this::publish);
                publish();
            }

            @Override
            public void onCancel(Object args) {
                sink = null;
                runtime.removeListener(FeatureScreenPresentation.this);
            }
        });
        FlutterTextureView texture = new FlutterTextureView(getContext());
        // Keep translucent so AMap Auto's native 1920x720 pure-map Presentation
        // underneath display 1 shines through when navFusionMode == backdrop.
        texture.setOpaque(false);
        view = new FlutterView(getContext(), texture);
        view.setBackgroundColor(Color.TRANSPARENT);
        view.setFocusable(false);
        setContentView(view);
        view.attachToFlutterEngine(engine);
    }

    private String packet() {
        try {
            JSONObject snapshot = runtime.snapshot(cursor, true);
            snapshot.put("hostMode", "feature-screen");
            snapshot.put("featureScreen", ClusterLyricsService.featureScreenJson(getContext()));
            return snapshot.toString();
        } catch (Exception failed) {
            return "{}";
        }
    }

    private void publish() {
        EventChannel.EventSink current = sink;
        if (current == null) return;
        String next = packet();
        if (next.equals(lastPacket)) return;
        lastPacket = next;
        current.success(next);
    }

    @Override
    protected void onStop() {
        runtime.removeListener(this);
        if (view != null) {
            try { view.detachFromFlutterEngine(); } catch (RuntimeException ignored) {}
        }
        SharedNavMirror.detachSecondary(this);
        if (wallpaperVideo != null) {
            wallpaperVideo.close();
            wallpaperVideo = null;
        }
        if (wallpaperEvents != null) {
            wallpaperEvents.setMethodCallHandler(null);
            wallpaperEvents = null;
        }
        if (spectrum != null) spectrum.close();
        if (methods != null) methods.setMethodCallHandler(null);
        if (events != null) events.setStreamHandler(null);
        if (engine != null) engine.destroy();
        engine = null;
        view = null;
        super.onStop();
    }
}
