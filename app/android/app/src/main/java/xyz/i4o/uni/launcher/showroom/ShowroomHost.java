package xyz.i4o.uni.launcher.showroom;

import android.content.Context;
import android.content.SharedPreferences;
import android.os.Handler;
import android.os.Looper;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.view.TextureRegistry;
import java.io.InputStream;
import java.util.HashMap;
import java.util.Map;
import java.util.WeakHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import android.util.Log;

/**
 * 首页「领克 01 展厅」的原生端：一个 Flutter 外部纹理 + 一条 GL 线程。
 *
 * <p>通道 {@code xyz.i4o.uni.launcher/showroom}：
 * create{width,height} → {textureId}；resize；visible；orbit{dx,dy}；release{vx}；
 * zoom{factor}；paint(argb)；theme{dark,accent}；dispose。
 */
public final class ShowroomHost {
    private static final String TAG = "UniShowroom";
    private static final String PREFS = "showroom";
    private static final String MODEL_05 = "05";
    private static final String MODEL_01 = "01";
    private static final Map<BinaryMessenger, ShowroomHost> CHANNEL_OWNERS = new WeakHashMap<>();

    private static String normalizeModel(Object raw) {
        if (raw instanceof String) {
            String s = ((String) raw).trim();
            if (MODEL_01.equals(s)) return MODEL_01;
            if (MODEL_05.equals(s)) return MODEL_05;
        }
        return null;
    }

    private static String assetForModel(String model) {
        return MODEL_01.equals(model) ? "showroom/lynk_co_01.lnk1" : "showroom/lynk_co_05.lnk1";
    }

    private final Context context;
    private final TextureRegistry textures;
    private final MethodChannel channel;
    private final BinaryMessenger messenger;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService loader = Executors.newSingleThreadExecutor();
    private CarMesh mesh;
    private String loadedModel;
    private TextureRegistry.SurfaceTextureEntry entry;
    private ShowroomRenderer renderer;
    private boolean closed, requestedVisible, hostVisible = true;
    private int generation;

    public ShowroomHost(Context context, BinaryMessenger messenger, TextureRegistry textures) {
        this.context = context.getApplicationContext();
        this.textures = textures;
        this.messenger = messenger;
        channel = new MethodChannel(messenger, "xyz.i4o.uni.launcher/showroom");
        synchronized (CHANNEL_OWNERS) { CHANNEL_OWNERS.put(messenger, this); }
        channel.setMethodCallHandler((call, result) -> {
            try {
                switch (call.method) {
                    case "create":
                        create(
                            dimension(call.argument("width")),
                            dimension(call.argument("height")),
                            normalizeModel(call.argument("model")),
                            result);
                        return;
                    case "resize": {
                        int rw = dimension(call.argument("width"));
                        int rh = dimension(call.argument("height"));
                        Log.i(TAG, "cmd resize " + rw + "x" + rh);
                        if (renderer != null) renderer.resize(rw, rh);
                        break;
                    }
                    case "visible": {
                        boolean v = Boolean.TRUE.equals(call.arguments);
                        if (v != requestedVisible) {
                            Log.i(TAG, "cmd visible req=" + v + " host=" + hostVisible);
                        }
                        requestedVisible = v;
                        applyVisibility();
                        break;
                    }
                    case "orbit":
                        if (renderer != null) renderer.orbit(number(call.argument("dx")), number(call.argument("dy")));
                        break;
                    case "release":
                        if (renderer != null) renderer.release(number(call.argument("vx")));
                        break;
                    case "reset":
                        Log.i(TAG, "cmd reset");
                        if (renderer != null) renderer.resetView();
                        break;
                    case "overview":
                        if (renderer != null) {
                            renderer.setOverview(
                                    Boolean.TRUE.equals(call.argument("enabled")),
                                    Boolean.TRUE.equals(call.argument("immediate")));
                        }
                        break;
                    case "zoom":
                        if (renderer != null) {
                            float f = number(call.argument("factor"));
                            if (f > 0.5f && f < 2f) renderer.zoomBy(f);
                        }
                        break;
                    case "paint": {
                        int argb = call.arguments instanceof Number ? ((Number) call.arguments).intValue() : 0;
                        String activeModel = loadedModel != null ? loadedModel : MODEL_05;
                        Log.i(TAG, "cmd paint model=" + activeModel + " 0x" + Integer.toHexString(argb));
                        prefs().edit().putInt("paint_" + activeModel, argb).apply();
                        if (renderer != null) renderer.setPaint(argb);
                        break;
                    }
                    case "theme":
                        if (renderer != null) {
                            Object accent = call.argument("accent");
                            boolean dark = Boolean.TRUE.equals(call.argument("dark"));
                            int accentColor = accent instanceof Number ? ((Number) accent).intValue() : 0xff3fa0ff;
                            Log.i(TAG, "cmd theme dark=" + dark + " accent=0x" + Integer.toHexString(accentColor));
                            renderer.setTheme(dark, accentColor);
                        }
                        break;
                    case "doors":
                        if (renderer != null) {
                            boolean lf = Boolean.TRUE.equals(call.argument("lf"));
                            boolean rf = Boolean.TRUE.equals(call.argument("rf"));
                            boolean lb = Boolean.TRUE.equals(call.argument("lb"));
                            boolean rb = Boolean.TRUE.equals(call.argument("rb"));
                            boolean trunk = Boolean.TRUE.equals(call.argument("trunk"));
                            Log.i(TAG, "cmd doors lf=" + lf + " rf=" + rf + " lb=" + lb + " rb=" + rb + " trunk=" + trunk);
                            renderer.setDoors(lf, rf, lb, rb, trunk);
                        }
                        break;
                    case "lights":
                        if (renderer != null) {
                            Object rawMode = call.argument("mode");
                            int mode = rawMode instanceof Number
                                    ? ((Number) rawMode).intValue()
                                    : (Boolean.TRUE.equals(call.argument("on")) ? 1 : 0);
                            boolean focus = Boolean.TRUE.equals(call.argument("focus"));
                            Log.i(TAG, "cmd lights mode=" + mode + " focus=" + focus);
                            renderer.setLights(mode, focus);
                        }
                        break;
                    case "toggleTrunk": {
                        boolean open = Boolean.TRUE.equals(call.argument("open"));
                        Map<String, Object> resp = new HashMap<>();
                        // 实车电动尾门控制 ID 尚未在 IP753 核对，安全兜底不发未验证写指令
                        if (xyz.i4o.uni.launcher.integration.OfficialCarContract.TRUNK_CONTROL_FUNCTION == 0) {
                            resp.put("executed", false);
                            resp.put("reason", "TRUNK_CONTROL_UNVERIFIED");
                            resp.put("requestedOpen", open);
                        } else {
                            resp.put("executed", true);
                            resp.put("requestedOpen", open);
                        }
                        Log.i(TAG, "cmd toggleTrunk open=" + open + " resp=" + resp);
                        result.success(resp);
                        return;
                    }
                    case "hitTest": {
                        Object rawX = call.argument("x");
                        Object rawY = call.argument("y");
                        if (renderer == null || !(rawX instanceof Number) || !(rawY instanceof Number)) {
                            result.success(false);
                            return;
                        }
                        float nx = ((Number) rawX).floatValue();
                        float ny = ((Number) rawY).floatValue();
                        renderer.hitTest(nx, ny, hit -> main.post(() -> result.success(hit)));
                        return;
                    }
                    case "log": {
                        String level = call.argument("level") instanceof String ? (String) call.argument("level") : "I";
                        String msg = call.argument("msg") instanceof String ? (String) call.argument("msg") : "";
                        if (!msg.isEmpty()) {
                            if ("W".equals(level)) Log.w("UniShowroomUI", msg);
                            else Log.i("UniShowroomUI", msg);
                        }
                        break;
                    }
                    case "dispose":
                        Log.i(TAG, "cmd dispose");
                        disposeRenderer();
                        break;
                    default:
                        result.notImplemented();
                        return;
                }
                result.success(null);
            } catch (Exception | LinkageError error) {
                Log.w(TAG, "showroom call failed: " + call.method, error);
                result.error("showroom_unavailable", "车模展厅暂不可用", null);
            }
        });
    }

    private SharedPreferences prefs() {
        return context.getSharedPreferences(PREFS, 0);
    }

    private void create(int width, int height, String requestedModel, MethodChannel.Result result) {
        if (closed) {
            result.error("showroom_unavailable", "车模展厅已关闭", null);
            return;
        }
        final String targetModel;
        if (requestedModel != null) {
            targetModel = requestedModel;
            prefs().edit().putString("model", targetModel).apply();
        } else {
            String saved = normalizeModel(prefs().getString("model", MODEL_05));
            targetModel = saved != null ? saved : MODEL_05;
        }
        final String assetPath = assetForModel(targetModel);
        disposeRenderer();
        int request = ++generation;
        final boolean reuseCached = mesh != null && targetModel.equals(loadedModel);
        Log.i(TAG, "create gen=" + request + " model=" + targetModel
                + " size=" + width + "x" + height + " cachedMesh=" + reuseCached);
        loader.execute(() -> {
            try {
                CarMesh loaded = reuseCached ? mesh : null;
                if (loaded == null) {
                    long start = android.os.SystemClock.uptimeMillis();
                    try (InputStream in = context.getAssets().open(assetPath)) {
                        loaded = CarMesh.load(in);
                    }
                    Log.i(TAG, "mesh loaded model=" + targetModel + " "
                            + loaded.triangles + " tris parts=" + loaded.parts.length
                            + " in " + (android.os.SystemClock.uptimeMillis() - start) + "ms");
                }
                CarMesh ready = loaded;
                main.post(() -> {
                    if (closed || request != generation) {
                        Log.w(TAG, "create cancelled gen=" + request + " cur=" + generation + " closed=" + closed);
                        result.error("showroom_unavailable", "车模展厅已取消", null);
                        return;
                    }
                    mesh = ready;
                    loadedModel = targetModel;
                    entry = textures.createSurfaceTexture();
                    TextureRegistry.SurfaceTextureEntry createdEntry = entry;
                    int paint = prefs().getInt("paint_" + targetModel, 0);
                    renderer = new ShowroomRenderer(createdEntry.surfaceTexture(), ready, width, height,
                            context.getAssets(), error -> main.post(() -> {
                        if (closed || request != generation || entry != createdEntry) {
                            result.error("showroom_unavailable", "车模展厅已取消", null);
                            return;
                        }
                        if (error != null) {
                            Log.w(TAG, "GL init failed gen=" + request + " error=" + error);
                            disposeRenderer();
                            result.error("showroom_unavailable", "车模渲染初始化失败", error);
                            return;
                        }
                        Log.i(TAG, "create ok gen=" + request + " model=" + targetModel
                                + " textureId=" + createdEntry.id()
                                + " savedPaint=0x" + Integer.toHexString(paint));
                        Map<String, Object> status = new HashMap<>();
                        status.put("textureId", createdEntry.id());
                        status.put("triangles", ready.triangles);
                        status.put("paint", paint);
                        status.put("model", targetModel);
                        result.success(status);
                    }), failure -> main.post(() -> {
                        if (closed || request != generation || entry != createdEntry) return;
                        Log.w(TAG, "renderer failed gen=" + request + " reason=" + failure);
                        Map<String, Object> event = new HashMap<>();
                        event.put("textureId", createdEntry.id());
                        event.put("reason", failure);
                        disposeRenderer();
                        channel.invokeMethod("rendererFailed", event);
                    }));
                    if (paint != 0) renderer.setPaint(paint);
                    applyVisibility();
                });
            } catch (Exception | LinkageError error) {
                Log.e(TAG, "mesh load failed model=" + targetModel, error);
                main.post(() -> result.error("showroom_unavailable", "车模加载失败", null));
            }
        });
    }

    private void disposeRenderer() {
        if (renderer != null) {
            renderer.release();
            renderer = null;
        }
        if (entry != null) {
            TextureRegistry.SurfaceTextureEntry old = entry;
            entry = null;
            // GL 线程先释放 EGL 表面，再交还纹理
            main.postDelayed(old::release, 300);
        }
    }

    /** Activity 前后台：退到后台时停止渲染，回到前台按 Flutter 的请求恢复。 */
    public void setHostVisible(boolean visible) {
        if (hostVisible != visible) {
            Log.i(TAG, "setHostVisible host=" + visible + " req=" + requestedVisible);
        }
        hostVisible = visible;
        applyVisibility();
    }

    private void applyVisibility() {
        if (renderer != null) renderer.setVisible(requestedVisible && hostVisible);
    }

    public void close() {
        if (closed) return;
        closed = true;
        synchronized (CHANNEL_OWNERS) {
            if (CHANNEL_OWNERS.get(messenger) == this) {
                CHANNEL_OWNERS.remove(messenger);
                channel.setMethodCallHandler(null);
            }
        }
        disposeRenderer();
        loader.shutdown();
    }

    private static int dimension(Object raw) {
        if (!(raw instanceof Number)) throw new IllegalArgumentException("Missing dimension");
        double v = ((Number) raw).doubleValue();
        if (!Double.isFinite(v) || v < 1) throw new IllegalArgumentException("Invalid dimension");
        return Math.max(16, Math.min(2560, (int) Math.round(v)));
    }

    private static float number(Object raw) {
        if (!(raw instanceof Number)) return 0;
        double v = ((Number) raw).doubleValue();
        return Double.isFinite(v) ? (float) v : 0;
    }
}
