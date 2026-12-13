package xyz.i4o.uni.launcher.showroom;

import android.graphics.SurfaceTexture;
import android.content.res.AssetManager;
import android.opengl.EGL14;
import android.opengl.EGLConfig;
import android.opengl.EGLContext;
import android.opengl.EGLDisplay;
import android.opengl.EGLExt;
import android.opengl.EGLSurface;
import android.opengl.GLES20;
import android.opengl.Matrix;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.SystemClock;
import android.view.Choreographer;
import android.view.Surface;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.FloatBuffer;
import java.io.InputStream;
import android.util.Log;

/**
 * 独立 GL 线程，把车模渲染进 Flutter 的 SurfaceTexture。
 *
 * <p>所有状态只在 GL 线程上读写：Flutter 侧的手势通过 {@link #post} 投递。
 * 不可见时停掉 Choreographer 回调，车机上不会有空转的 GPU 负载。转台、拖动惯性
 * 都在这里推进，Dart 侧不需要每帧往返通道。
 */
final class ShowroomRenderer implements Choreographer.FrameCallback {
    private static final String TAG = "UniShowroom";
    private static final float TAU = (float) (Math.PI * 2);
    private static final float DEFAULT_YAW = -0.64f;
    private static final float DEFAULT_PITCH = 0.21f;
    private static final float DEFAULT_ZOOM = 1.38f;
    private static final float DEFAULT_PAN_X = -0.44f;
    private static final float DEFAULT_PAN_Y = 0.15f;
    private static final long FRAME_NS = 1_000_000_000L / 30;

    private static final int IBL_SHARP_W = 512, IBL_SHARP_H = 256;
    private static final int IBL_BLUR_W = 64, IBL_BLUR_H = 32;
    private static volatile ByteBuffer cachedSharpRgbm, cachedBlurRgbm;

    private final HandlerThread thread = new HandlerThread("UniShowroomGL");
    private final Handler handler;
    private final SurfaceTexture texture;
    private final CarMesh mesh;
    private final AssetManager assets;
    private final java.util.function.Consumer<String> onInitialized;
    private final java.util.function.Consumer<String> onRuntimeFailure;

    private EGLDisplay display = EGL14.EGL_NO_DISPLAY;
    private EGLContext context = EGL14.EGL_NO_CONTEXT;
    private EGLSurface surface = EGL14.EGL_NO_SURFACE;
    private EGLConfig config;
    private Surface window;
    private int width, height, glSamples;
    private boolean visible, scheduled, glReady;
    private volatile boolean released;
    private boolean runtimeFailureReported;
    private long lastFrameNs, lastRenderNs, activeStartNs;
    private int activeFrames, activeJankFrames;
    private long activeRenderSumNs, activeRenderMaxNs;
    private boolean glErrorLogged;

    // 相机与姿态（默认静止在经典低机位前 45°，开门时平滑运镜放大特写对应位置）
    private float yaw = DEFAULT_YAW, yawVelocity = 0f, pitch = DEFAULT_PITCH, zoom = DEFAULT_ZOOM;
    private float panX = DEFAULT_PAN_X, panY = DEFAULT_PAN_Y;
    private float targetYaw = DEFAULT_YAW, targetPitch = DEFAULT_PITCH, targetZoom = DEFAULT_ZOOM;
    private float targetPanX = DEFAULT_PAN_X, targetPanY = DEFAULT_PAN_Y;
    private boolean dragging, cameraAnimating;
    private boolean overview;
    private int focusedGroup = CarMesh.GROUP_BODY;
    private float time;
    // 外观（默认「领克灰」= 2021 款实车「天空灰」，中深中性银灰 #505050 的线性值
    // 0.0781 = (80/255)^2.2；明度经 820A 模拟器四档灰阶取样定稿，见 CarShowroomPage）。
    // 必须三通道相等：toLinear() 用 γ=2.2，输入带一点蓝就会在线性空间放大近 2 倍，
    // 再叠加偏冷棚拍 IBL 会明显发蓝。四色由 Dart 侧 paint(argb) 实时切换，见 CarShowroomPage。
    private final float[] paint = {0.078f, 0.078f, 0.078f};
    private final float[] accent = {0.25f, 0.62f, 1f};
    private boolean dark = true;
    // 动件开合状态（0=Body, 1=LF, 2=RF, 3=LB, 4=RB, 5=Trunk）与大灯状态
    private final float[] doorTarget = new float[CarMesh.GROUP_COUNT];
    private final float[] doorCurrent = new float[CarMesh.GROUP_COUNT];
    private float lightTarget = 0f, lightCurrent = 0f;
    private float lightHoldRemaining = 0f;
    private boolean lightInitialized = false;

    private int carProgram, floorProgram;
    private int[] vbo, ibo;
    private int floorVbo;
    private int envSharpTex, envBlurTex;
    private final float[] view = new float[16], proj = new float[16], viewProj = new float[16],
            model = new float[16], hinge = new float[16];
    private final float[][] partModels = new float[CarMesh.GROUP_COUNT][16];
    private final float[] eye = new float[3];
    private float floorY, footW, footL, carHeight;

    ShowroomRenderer(SurfaceTexture texture, CarMesh mesh, int width, int height,
                     AssetManager assets, java.util.function.Consumer<String> onInitialized,
                     java.util.function.Consumer<String> onRuntimeFailure) {
        this.texture = texture;
        this.mesh = mesh;
        this.assets = assets;
        this.onInitialized = onInitialized;
        this.onRuntimeFailure = onRuntimeFailure;
        this.width = width;
        this.height = height;
        thread.start();
        handler = new Handler(thread.getLooper());
        // 归一化：模型局部坐标的 y 最小值为地面
        floorY = mesh.center[1] - mesh.half[1];
        footW = mesh.half[0];
        footL = mesh.half[2];
        carHeight = mesh.half[1] * 2;
        handler.post(this::initGl);
    }

    /** Hits the live car geometry in normalized stage space [0,1]x[0,1] on the GL thread. */
    void hitTest(float normX, float normY, java.util.function.Consumer<Boolean> callback) {
        if (released) {
            callback.accept(false);
            return;
        }
        post(() -> {
            if (released || width < 1 || height < 1) {
                callback.accept(false);
                return;
            }
            setupCamera();
            computePartModels(model);
            callback.accept(ShowroomHitTest.hitTest(viewProj, partModels, mesh, normX, normY));
        });
    }

    void post(Runnable task) {
        if (!released) handler.post(task);
    }

    // ---- 来自 Flutter 的指令（均在 GL 线程执行） ----

    void setVisible(boolean value) {
        post(() -> {
            if (visible != value) {
                Log.i(TAG, "GL setVisible " + value + " glReady=" + glReady);
            }
            visible = value;
            if (visible) {
                schedule();
            } else {
                // 切离展厅时清零 FPS 统计窗口，避免暂停时间被算入后续帧率分母
                activeStartNs = 0;
                activeFrames = 0;
                activeJankFrames = 0;
                activeRenderSumNs = 0;
                activeRenderMaxNs = 0;
                lastFrameNs = 0;
            }
        });
    }

    void resize(int w, int h) {
        post(() -> {
            if (w == width && h == height) return;
            Log.i(TAG, "GL resize " + width + "x" + height + " -> " + w + "x" + h + " glReady=" + glReady);
            width = w;
            height = h;
            texture.setDefaultBufferSize(w, h);
            if (glReady) {
                try {
                    recreateSurface();
                    if (!renderFrame()) reportRuntimeFailure("RESIZE_FRAME_FAILED");
                } catch (RuntimeException error) {
                    Log.e(TAG, "GL resize recreateSurface failed", error);
                    reportRuntimeFailure("RESIZE_FAILED");
                }
            }
        });
    }

    void orbit(float dx, float dy) {
        post(() -> {
            if (overview) return;
            dragging = true;
            cameraAnimating = false;
            lightHoldRemaining = 0f;
            yaw += dx * 0.0065f;
            pitch = clamp(pitch + dy * 0.0035f, 0.02f, 0.56f);
            yawVelocity = 0;
            schedule();
        });
    }

    void release(float vx) {
        post(() -> {
            if (overview) return;
            dragging = false;
            yawVelocity = clamp(vx * 0.0055f, -5f, 5f);
            if (Math.abs(yawVelocity) < 0.05f) yawVelocity = 0f;
            schedule();
        });
    }

    void resetView() {
        post(() -> {
            if (overview) return;
            dragging = false;
            yawVelocity = 0f;
            focusedGroup = CarMesh.GROUP_BODY;
            setCameraTarget(DEFAULT_YAW, DEFAULT_PITCH, DEFAULT_ZOOM, DEFAULT_PAN_X, DEFAULT_PAN_Y);
            schedule();
        });
    }

    void zoomBy(float factor) {
        post(() -> {
            if (overview) return;
            cameraAnimating = false;
            lightHoldRemaining = 0f;
            zoom = clamp(zoom * factor, 0.72f, 2.4f);
            schedule();
        });
    }

    void setOverview(boolean enabled) {
        setOverview(enabled, false);
    }

    void setOverview(boolean enabled, boolean immediate) {
        post(() -> {
            overview = enabled;
            dragging = false;
            lightHoldRemaining = 0f;
            focusedGroup = CarMesh.GROUP_BODY;
            float ty = enabled ? 3.14159f : DEFAULT_YAW;
            float tp = enabled ? 1.43f : DEFAULT_PITCH;
            float tz = enabled ? 0.92f : DEFAULT_ZOOM;
            float px = enabled ? 0.90f : DEFAULT_PAN_X;
            float py = enabled ? 0f : DEFAULT_PAN_Y;
            if (immediate) {
                yaw = targetYaw = ty;
                pitch = targetPitch = tp;
                zoom = targetZoom = tz;
                panX = targetPanX = px;
                panY = targetPanY = py;
                yawVelocity = 0f;
                cameraAnimating = false;
            } else {
                setCameraTarget(ty, tp, tz, px, py);
            }
            schedule();
        });
    }

    /** 大灯模式：0 = 关闭, 1 = 近光, 2 = 远光。 */
    void setLights(int mode, boolean focusCamera) {
        post(() -> {
            float next = clamp(mode, 0f, 2f);
            boolean changed = !lightInitialized || Math.abs(next - lightTarget) > 0.25f;
            boolean firstInit = !lightInitialized;
            lightInitialized = true;
            lightTarget = next;
            if (firstInit && !focusCamera) {
                lightCurrent = next;
            }
            if (changed && focusCamera && !overview) {
                // 大灯远/近光状态变化：保持与默认一致的车体大小（DEFAULT_ZOOM），仅柔和转向车头
                setCameraTarget(-0.38f, 0.17f, DEFAULT_ZOOM, -0.34f, 0.14f);
                lightHoldRemaining = 2.6f;
            }
            schedule();
        });
    }

    void setPaint(int argb) {
        post(() -> {
            toLinear(argb, paint);
            schedule();
        });
    }

    void setTheme(boolean darkTheme, int accentArgb) {
        post(() -> {
            dark = darkTheme;
            toLinear(accentArgb, accent);
            schedule();
        });
    }

    void setDoors(boolean lf, boolean rf, boolean lb, boolean rb, boolean trunk) {
        post(() -> {
            boolean[] next = {false, lf, rf, lb, rb, trunk};
            int newlyOpened = -1;
            int newlyOpenedCount = 0;
            int openCount = 0;
            int anyOpenGroup = CarMesh.GROUP_BODY;
            boolean changed = false;

            for (int i = 1; i < CarMesh.GROUP_COUNT; i++) {
                boolean wasOpen = doorTarget[i] > 0.5f;
                if (next[i] != wasOpen) changed = true;
                if (next[i] && !wasOpen) {
                    newlyOpened = i;
                    newlyOpenedCount++;
                }
                if (next[i]) {
                    openCount++;
                    anyOpenGroup = i;
                }
                doorTarget[i] = next[i] ? 1f : 0f;
            }

            if (changed && !overview) {
                if (openCount == 0) {
                    // 全部关闭：平滑拉远回到默认全景构图
                    focusedGroup = CarMesh.GROUP_BODY;
                    setCameraTarget(DEFAULT_YAW, DEFAULT_PITCH, DEFAULT_ZOOM, DEFAULT_PAN_X, DEFAULT_PAN_Y);
                } else if (newlyOpenedCount >= 3) {
                    // 一键全开：拉至全景高机位展示五门齐开
                    focusedGroup = CarMesh.GROUP_BODY;
                    setCameraTarget(-0.92f, 0.22f, 1.18f, -0.40f, 0.04f);
                } else if (newlyOpened > 0) {
                    // 刚打开某扇门/尾门：平滑运镜放大特写该位置
                    focusOnGroup(newlyOpened);
                } else if (focusedGroup > 0 && !next[focusedGroup]) {
                    // 当前特写的门关了但还有别的门开着：切去特写仍开着的那扇门
                    focusOnGroup(anyOpenGroup);
                }
            }
            schedule();
        });
    }

    private void focusOnGroup(int group) {
        focusedGroup = group;
        switch (group) {
            case CarMesh.GROUP_LF_DOOR:
                setCameraTarget(-1.02f, 0.14f, 1.56f, -0.26f, 0.02f);
                break;
            case CarMesh.GROUP_RF_DOOR:
                setCameraTarget(1.02f, 0.14f, 1.56f, -0.22f, 0.02f);
                break;
            case CarMesh.GROUP_LB_DOOR:
                setCameraTarget(-1.98f, 0.14f, 1.58f, -0.24f, 0.02f);
                break;
            case CarMesh.GROUP_RB_DOOR:
                setCameraTarget(1.98f, 0.14f, 1.58f, -0.24f, 0.02f);
                break;
            case CarMesh.GROUP_TRUNK:
                // 车尾 3/4 特写：留足掀背尾门顶部空间
                setCameraTarget(-2.72f, 0.16f, 1.58f, -0.22f, 0.12f);
                break;
            default:
                setCameraTarget(DEFAULT_YAW, DEFAULT_PITCH, DEFAULT_ZOOM, DEFAULT_PAN_X, DEFAULT_PAN_Y);
                break;
        }
    }

    private void setCameraTarget(float ty, float tp, float tz, float px, float py) {
        targetYaw = ty;
        targetPitch = tp;
        targetZoom = tz;
        targetPanX = px;
        targetPanY = py;
        yawVelocity = 0f;
        cameraAnimating = true;
    }

    void release() {
        if (released) return;
        released = true;
        handler.post(() -> {
            Choreographer.getInstance().removeFrameCallback(this);
            destroyGl();
            thread.quitSafely();
        });
    }

    // ---- 帧循环 ----

    private void schedule() {
        if (scheduled || !visible || !glReady || released) return;
        scheduled = true;
        Choreographer.getInstance().postFrameCallback(this);
    }

    @Override
    public void doFrame(long frameTimeNanos) {
        scheduled = false;
        if (!visible || released || !glReady) return;
        // 车机屏幕 60Hz，转台只需 30fps：跳过过近的 vsync
        if (lastRenderNs != 0 && frameTimeNanos - lastRenderNs < FRAME_NS - 4_000_000L) {
            schedule();
            return;
        }
        float dt = lastFrameNs == 0 ? 1f / 30 : Math.min(0.1f, (frameTimeNanos - lastFrameNs) / 1e9f);
        lastFrameNs = frameTimeNanos;
        lastRenderNs = frameTimeNanos;
        boolean keepAnimating = step(dt);
        long t0 = SystemClock.elapsedRealtimeNanos();
        try {
            if (!renderFrame()) {
                reportRuntimeFailure("RENDER_FRAME_FAILED");
                return;
            }
        } catch (RuntimeException | LinkageError error) {
            Log.e(TAG, "GL render failed", error);
            reportRuntimeFailure("RENDER_EXCEPTION");
            return;
        }
        long renderNs = SystemClock.elapsedRealtimeNanos() - t0;
        countActiveFps(frameTimeNanos, renderNs, keepAnimating);
        if (keepAnimating) {
            schedule();
        } else {
            lastFrameNs = 0;
        }
    }

    private void reportRuntimeFailure(String reason) {
        if (released || runtimeFailureReported) return;
        runtimeFailureReported = true;
        onRuntimeFailure.accept(reason);
    }

    private boolean step(float dt) {
        time += dt;
        boolean active = dragging;
        if (!dragging) {
            if (cameraAnimating) {
                float k = 1f - (float) Math.exp(-dt * 5.8f);
                float dy = wrapAngle(targetYaw - yaw);
                yaw += dy * k;
                pitch += (targetPitch - pitch) * k;
                zoom += (targetZoom - zoom) * k;
                panX += (targetPanX - panX) * k;
                panY += (targetPanY - panY) * k;
                if (Math.abs(dy) < 0.003f && Math.abs(targetPitch - pitch) < 0.002f
                        && Math.abs(targetZoom - zoom) < 0.003f
                        && Math.abs(targetPanX - panX) < 0.003f
                        && Math.abs(targetPanY - panY) < 0.003f) {
                    yaw = targetYaw;
                    pitch = targetPitch;
                    zoom = targetZoom;
                    panX = targetPanX;
                    panY = targetPanY;
                    cameraAnimating = false;
                } else {
                    active = true;
                }
            } else if (Math.abs(yawVelocity) > 0.008f) {
                // 松手后平滑阻尼停住，绝不自动旋转
                yaw += yawVelocity * dt;
                yawVelocity *= (float) Math.exp(-dt * 4.5f);
                active = true;
            } else {
                yawVelocity = 0f;
            }
        }
        if (yaw > TAU) yaw -= TAU;
        if (yaw < -TAU) yaw += TAU;
        float dk = 1f - (float) Math.exp(-dt * 7.5f);
        for (int i = 1; i < CarMesh.GROUP_COUNT; i++) {
            float diff = doorTarget[i] - doorCurrent[i];
            if (Math.abs(diff) > 0.001f) {
                doorCurrent[i] += diff * dk;
                active = true;
            } else {
                doorCurrent[i] = doorTarget[i];
            }
        }
        float ldiff = lightTarget - lightCurrent;
        if (Math.abs(ldiff) > 0.002f) {
            lightCurrent += ldiff * (1f - (float) Math.exp(-dt * 6.5f));
            active = true;
        } else {
            lightCurrent = lightTarget;
        }
        if (lightHoldRemaining > 0f) {
            lightHoldRemaining -= dt;
            if (lightHoldRemaining <= 0f) {
                lightHoldRemaining = 0f;
                // 特写展示完毕：若有门开着则切回门特写，否则平滑拉回默认全景
                if (focusedGroup > CarMesh.GROUP_BODY) {
                    focusOnGroup(focusedGroup);
                } else {
                    setCameraTarget(DEFAULT_YAW, DEFAULT_PITCH, DEFAULT_ZOOM, DEFAULT_PAN_X, DEFAULT_PAN_Y);
                }
            }
            active = true;
        }
        return active;
    }

    private static float wrapAngle(float a) {
        while (a > Math.PI) a -= TAU;
        while (a < -Math.PI) a += TAU;
        return a;
    }

    /**
     * 按需渲染下的帧率统计：只在「连续动画段」结束时打印该段真实 fps。
     *
     * <p>车机静止时 GL 线程完全不重绘，按固定时间窗口统计会打出 0.0 fps 的误导日志，
     * 上车排查时容易被误读成渲染卡死。这里改为累计拖动 / 惯性 / 开门 / 运镜段内的
     * 实际渲染帧，段结束才输出，静止不打印。
     */
    private void countActiveFps(long now, long renderNs, boolean keepAnimating) {
        if (activeStartNs == 0) activeStartNs = now;
        activeFrames++;
        activeRenderSumNs += renderNs;
        if (renderNs > activeRenderMaxNs) activeRenderMaxNs = renderNs;
        if (renderNs > 33_333_333L) activeJankFrames++;
        long elapsed = now - activeStartNs;
        if (keepAnimating && elapsed < 3_000_000_000L) return;
        if (elapsed > 200_000_000L && activeFrames >= 4) {
            double avgMs = (activeRenderSumNs / (double) activeFrames) / 1e6;
            double maxMs = activeRenderMaxNs / 1e6;
            Log.i(TAG, String.format(java.util.Locale.ROOT,
                    "%.1f fps (%d frames / %.2fs) frameMs(avg=%.1f max=%.1f jank=%d) %dx%d %d tris samples=%d%s",
                    activeFrames * 1e9 / (double) elapsed, activeFrames, elapsed / 1e9,
                    avgMs, maxMs, activeJankFrames, width, height, mesh.triangles, glSamples,
                    keepAnimating ? " [ongoing]" : ""));
        }
        activeStartNs = 0;
        activeFrames = 0;
        activeJankFrames = 0;
        activeRenderSumNs = 0;
        activeRenderMaxNs = 0;
    }

    // ---- GL ----

    private void initGl() {
        long tStart = SystemClock.uptimeMillis();
        try {
            display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY);
            int[] version = new int[2];
            if (!EGL14.eglInitialize(display, version, 0, version, 1)) throw new IllegalStateException("eglInitialize");
            texture.setDefaultBufferSize(width, height);
            window = new Surface(texture);
            // 820A / Adreno 530 等车机的 EGL 驱动对 MSAA window surface 支持并不一致：
            // eglChooseConfig 能返回 4x config，但 eglCreateWindowSurface 仍可能失败。
            // 优先 4x，失败则销毁 context 降级到无 MSAA 重建，避免驱动差异导致展厅永久黑屏。
            if (!initEglWithSamples(4) && !initEglWithSamples(0)) {
                throw new IllegalStateException("No usable EGL config");
            }
            long tEgl = SystemClock.uptimeMillis();
            carProgram = program(ShowroomShaders.CAR_VERTEX, ShowroomShaders.CAR_FRAGMENT);
            floorProgram = program(ShowroomShaders.FLOOR_VERTEX, ShowroomShaders.FLOOR_FRAGMENT);
            long tShader = SystemClock.uptimeMillis();
            upload();
            long tUpload = SystemClock.uptimeMillis();
            initStudioIbl();
            long tIbl = SystemClock.uptimeMillis();
            glReady = true;
            logGlCapabilities();
            if (!renderFrame()) throw new IllegalStateException("FIRST_FRAME_FAILED");
            long tFrame = SystemClock.uptimeMillis();
            int glErr = GLES20.glGetError();
            Log.i(TAG, String.format(java.util.Locale.ROOT,
                    "GL init timings: egl=%dms shader=%dms upload=%dms ibl=%dms firstFrame=%dms total=%dms glErr=0x%x",
                    tEgl - tStart, tShader - tEgl, tUpload - tShader, tIbl - tUpload,
                    tFrame - tIbl, tFrame - tStart, glErr));
            onInitialized.accept(null);
            schedule();
        } catch (RuntimeException | LinkageError error) {
            Log.e(TAG, "Showroom GL init failed after " + (SystemClock.uptimeMillis() - tStart) + "ms", error);
            destroyGl();
            onInitialized.accept(error.getClass().getSimpleName());
        }
    }

    /** 用指定 MSAA 采样数建立 context + window surface；失败时完整清理，返回 false 供降级。 */
    private boolean initEglWithSamples(int samples) {
        EGLConfig cfg = chooseConfig(16, samples);
        if (cfg == null) {
            Log.w(TAG, "EGL chooseConfig failed samples=" + samples + " err=0x" + Integer.toHexString(EGL14.eglGetError()));
            return false;
        }
        EGLContext ctx = EGL14.eglCreateContext(display, cfg, EGL14.EGL_NO_CONTEXT,
                new int[]{EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE}, 0);
        if (ctx == EGL14.EGL_NO_CONTEXT) {
            Log.w(TAG, "EGL createContext failed samples=" + samples + " err=0x" + Integer.toHexString(EGL14.eglGetError()));
            return false;
        }
        EGLSurface srf = EGL14.eglCreateWindowSurface(display, cfg, window, new int[]{EGL14.EGL_NONE}, 0);
        if (srf == EGL14.EGL_NO_SURFACE || !EGL14.eglMakeCurrent(display, srf, srf, ctx)) {
            int err = EGL14.eglGetError();
            Log.w(TAG, "EGL surface/makeCurrent failed samples=" + samples + " err=0x" + Integer.toHexString(err));
            EGL14.eglMakeCurrent(display, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT);
            if (srf != EGL14.EGL_NO_SURFACE) EGL14.eglDestroySurface(display, srf);
            EGL14.eglDestroyContext(display, ctx);
            return false;
        }
        config = cfg;
        context = ctx;
        surface = srf;
        glSamples = samples;
        return true;
    }

    /** 上车排查用：一条日志给出 GPU、GLES 版本、fragment highp 精度、采样数、分辨率与面数。 */
    private void logGlCapabilities() {
        int[] range = new int[2], precision = new int[1];
        GLES20.glGetShaderPrecisionFormat(GLES20.GL_FRAGMENT_SHADER, GLES20.GL_HIGH_FLOAT,
                range, 0, precision, 0);
        Log.i(TAG, String.format(java.util.Locale.ROOT,
                "GL ready %dx%d samples=%d tris=%d | %s | %s | frag highp=%d",
                width, height, glSamples, mesh.triangles,
                GLES20.glGetString(GLES20.GL_RENDERER),
                GLES20.glGetString(GLES20.GL_VERSION), precision[0]));
    }

    private EGLConfig chooseConfig(int depthBits, int samples) {
        int[] attrs = samples > 0
                ? new int[]{EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT, EGL14.EGL_SURFACE_TYPE, EGL14.EGL_WINDOW_BIT,
                EGL14.EGL_RED_SIZE, 8, EGL14.EGL_GREEN_SIZE, 8, EGL14.EGL_BLUE_SIZE, 8, EGL14.EGL_ALPHA_SIZE, 8,
                EGL14.EGL_DEPTH_SIZE, depthBits, EGL14.EGL_SAMPLE_BUFFERS, 1, EGL14.EGL_SAMPLES, samples, EGL14.EGL_NONE}
                : new int[]{EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT, EGL14.EGL_SURFACE_TYPE, EGL14.EGL_WINDOW_BIT,
                EGL14.EGL_RED_SIZE, 8, EGL14.EGL_GREEN_SIZE, 8, EGL14.EGL_BLUE_SIZE, 8, EGL14.EGL_ALPHA_SIZE, 8,
                EGL14.EGL_DEPTH_SIZE, depthBits, EGL14.EGL_NONE};
        EGLConfig[] configs = new EGLConfig[1];
        int[] count = new int[1];
        if (!EGL14.eglChooseConfig(display, attrs, 0, configs, 0, 1, count, 0) || count[0] < 1) return null;
        return configs[0];
    }

    private void recreateSurface() {
        if (surface != EGL14.EGL_NO_SURFACE) {
            EGL14.eglMakeCurrent(display, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT);
            EGL14.eglDestroySurface(display, surface);
        }
        surface = EGL14.eglCreateWindowSurface(display, config, window, new int[]{EGL14.EGL_NONE}, 0);
        if (surface == EGL14.EGL_NO_SURFACE) throw new IllegalStateException("eglCreateWindowSurface");
        if (!EGL14.eglMakeCurrent(display, surface, surface, context)) throw new IllegalStateException("eglMakeCurrent");
    }

    private void upload() {
        int n = mesh.parts.length;
        vbo = new int[n];
        ibo = new int[n];
        GLES20.glGenBuffers(n, vbo, 0);
        GLES20.glGenBuffers(n, ibo, 0);
        for (int i = 0; i < n; i++) {
            CarMesh.Part part = mesh.parts[i];
            // 保留 CPU 侧直接内存缓冲并在上传前 rewind，避免 ShowroomHost 缓存复用 CarMesh 重建纹理时 NPE
            part.vertices.rewind();
            part.indices.rewind();
            GLES20.glBindBuffer(GLES20.GL_ARRAY_BUFFER, vbo[i]);
            GLES20.glBufferData(GLES20.GL_ARRAY_BUFFER, part.vertices.capacity(), part.vertices, GLES20.GL_STATIC_DRAW);
            GLES20.glBindBuffer(GLES20.GL_ELEMENT_ARRAY_BUFFER, ibo[i]);
            GLES20.glBufferData(GLES20.GL_ELEMENT_ARRAY_BUFFER, part.indices.capacity(), part.indices, GLES20.GL_STATIC_DRAW);
        }
        float[] quad = {-1, -1, 1, -1, -1, 1, 1, 1};
        FloatBuffer fb = ByteBuffer.allocateDirect(quad.length * 4).order(ByteOrder.nativeOrder()).asFloatBuffer();
        fb.put(quad).position(0);
        int[] ids = new int[1];
        GLES20.glGenBuffers(1, ids, 0);
        floorVbo = ids[0];
        GLES20.glBindBuffer(GLES20.GL_ARRAY_BUFFER, floorVbo);
        GLES20.glBufferData(GLES20.GL_ARRAY_BUFFER, quad.length * 4, fb, GLES20.GL_STATIC_DRAW);
        GLES20.glBindBuffer(GLES20.GL_ARRAY_BUFFER, 0);
        GLES20.glBindBuffer(GLES20.GL_ELEMENT_ARRAY_BUFFER, 0);
    }

    private boolean renderFrame() {
        if (!glReady || surface == EGL14.EGL_NO_SURFACE) return false;
        GLES20.glViewport(0, 0, width, height);
        GLES20.glClearColor(0, 0, 0, 0);
        GLES20.glClearDepthf(1f);
        GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT | GLES20.GL_DEPTH_BUFFER_BIT);
        setupCamera();

        // 1. 轻量车底接触阴影：只压暗壁纸，不画倒影和展台色块
        GLES20.glDisable(GLES20.GL_DEPTH_TEST);
        GLES20.glEnable(GLES20.GL_BLEND);
        GLES20.glBlendFunc(GLES20.GL_ONE, GLES20.GL_ONE_MINUS_SRC_ALPHA);
        drawFloor();

        // 3. 车身不透明部件
        GLES20.glEnable(GLES20.GL_DEPTH_TEST);
        GLES20.glDepthFunc(GLES20.GL_LEQUAL);
        GLES20.glDepthMask(true);
        GLES20.glDisable(GLES20.GL_CULL_FACE);
        GLES20.glDisable(GLES20.GL_BLEND);
        drawCar(model, false, false);

        // 4. 半透明车窗与前/后灯罩玻璃（最后叠加，透出车内桶椅与北极之光日行灯/尾灯）
        GLES20.glEnable(GLES20.GL_BLEND);
        GLES20.glBlendFunc(GLES20.GL_ONE, GLES20.GL_ONE_MINUS_SRC_ALPHA);
        GLES20.glDepthMask(false);
        drawCar(model, false, true);
        GLES20.glDepthMask(true);

        if (!EGL14.eglSwapBuffers(display, surface)) {
            int error = EGL14.eglGetError();
            Log.w(TAG, "eglSwapBuffers failed 0x" + Integer.toHexString(error));
            if (error == EGL14.EGL_BAD_SURFACE || error == EGL14.EGL_BAD_NATIVE_WINDOW) {
                try {
                    recreateSurface();
                    Log.i(TAG, "recreateSurface recovered");
                } catch (RuntimeException recErr) {
                    Log.e(TAG, "recreateSurface failed", recErr);
                }
            }
            return false;
        } else if (!glErrorLogged) {
            int err = GLES20.glGetError();
            if (err != GLES20.GL_NO_ERROR) {
                glErrorLogged = true;
                Log.w(TAG, "GL error during renderFrame: 0x" + Integer.toHexString(err));
                return false;
            }
        }
        return true;
    }

    private void setupCamera() {
        float aspect = Math.max(0.5f, width / (float) Math.max(1, height));
        // 竖直视场按车高留白计算；俯视车辆信息模式改为按车长留白，避免宽屏下前后保险杠被视口裁切
        float fovY = 26f;
        float tanY = (float) Math.tan(Math.toRadians(fovY / 2));
        float topDown = clamp((pitch - 0.45f) / 0.90f, 0f, 1f);
        float needY = lerp(carHeight * 1.05f, footL * 1.22f, topDown);
        float needX = footL * 2.35f;
        float dist = Math.max(needY / tanY, needX / (tanY * aspect)) / zoom;
        float cy = carHeight * 0.34f;
        eye[0] = 0;
        eye[1] = cy + (float) Math.sin(pitch) * dist;
        eye[2] = (float) Math.cos(pitch) * dist;
        // 收紧 near/far 裁剪面，在 16-bit 深度缓冲下也能把深度精度提升 4 倍，彻底避免 Z-fighting
        Matrix.perspectiveM(proj, 0, fovY, aspect, Math.max(1.2f, dist - 3.6f), dist + 4.2f);
        // 相机焦点：全景时偏左实现左文右车；开门特写时平滑推进并对准对应门/尾门
        float shiftX = panX / zoom;
        float lookY = cy * 0.96f + panY;
        Matrix.setLookAtM(view, 0, eye[0] + shiftX, eye[1] + panY * 0.6f, eye[2], shiftX, lookY, 0, 0, 1, 0);
        Matrix.multiplyMM(viewProj, 0, proj, 0, view, 0);
        // 模型矩阵：先把地面移到 y=0 并居中，再绕 y 轴转
        Matrix.setIdentityM(model, 0);
        Matrix.rotateM(model, 0, (float) Math.toDegrees(yaw), 0, 1, 0);
        Matrix.translateM(model, 0, -mesh.center[0], -floorY, -mesh.center[2]);
    }

    private void drawFloor() {
        GLES20.glUseProgram(floorProgram);
        int aPos = GLES20.glGetAttribLocation(floorProgram, "aPos");
        GLES20.glBindBuffer(GLES20.GL_ARRAY_BUFFER, floorVbo);
        GLES20.glEnableVertexAttribArray(aPos);
        GLES20.glVertexAttribPointer(aPos, 2, GLES20.GL_FLOAT, false, 8, 0);
        GLES20.glUniformMatrix4fv(loc(floorProgram, "uViewProj"), 1, false, viewProj, 0);
        float radius = footL * 2.75f;
        GLES20.glUniform1f(loc(floorProgram, "uRadius"), radius);
        GLES20.glUniform1f(loc(floorProgram, "uYaw"), yaw);
        GLES20.glUniform2f(loc(floorProgram, "uFoot"), footW, footL);
        // 亮色壁纸上阴影再轻一点，暗色壁纸略加重，避免一块发灰的地坪。
        GLES20.glUniform1f(loc(floorProgram, "uStrength"), dark ? 1.0f : 0.72f);
        GLES20.glUniform1f(loc(floorProgram, "uBeam"), lightCurrent);
        GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4);
        GLES20.glDisableVertexAttribArray(aPos);
    }

    private void drawCar(float[] modelMatrix, boolean reflection, boolean glassPass) {
        int p = carProgram;
        GLES20.glUseProgram(p);
        int uModel = loc(p, "uModel");
        GLES20.glUniformMatrix4fv(loc(p, "uViewProj"), 1, false, viewProj, 0);
        GLES20.glUniform3f(loc(p, "uCenter"), mesh.center[0], mesh.center[1], mesh.center[2]);
        GLES20.glUniform3f(loc(p, "uHalf"), mesh.half[0], mesh.half[1], mesh.half[2]);
        GLES20.glUniform3f(loc(p, "uEye"), eye[0], eye[1], eye[2]);
        // 主光从左上前方打来
        float lx = -0.45f, ly = 0.8f, lz = 0.4f, ll = (float) Math.sqrt(lx * lx + ly * ly + lz * lz);
        GLES20.glUniform3f(loc(p, "uLight"), lx / ll, ly / ll, lz / ll);
        GLES20.glUniform1f(loc(p, "uMirror"), reflection ? 1f : 0f);
        GLES20.glUniform1f(loc(p, "uExposure"), dark ? 1.02f : 1.10f);
        GLES20.glUniform1f(loc(p, "uAlpha"), glassPass ? 0.30f : 1.0f);
        GLES20.glUniform1f(loc(p, "uEnvGain"), dark ? 0.78f : 1.05f);
        GLES20.glActiveTexture(GLES20.GL_TEXTURE0);
        GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, envSharpTex);
        GLES20.glUniform1i(loc(p, "uEnvSharp"), 0);
        GLES20.glActiveTexture(GLES20.GL_TEXTURE1);
        GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, envBlurTex);
        GLES20.glUniform1i(loc(p, "uEnvBlur"), 1);

        computePartModels(modelMatrix);

        int aPos = GLES20.glGetAttribLocation(p, "aPos"), aNrm = GLES20.glGetAttribLocation(p, "aNrm");
        GLES20.glEnableVertexAttribArray(aPos);
        GLES20.glEnableVertexAttribArray(aNrm);
        int uBase = loc(p, "uBase"), uMat = loc(p, "uMat"), uEmit = loc(p, "uEmit"), uAlpha = loc(p, "uAlpha"),
                uHeadlightMode = loc(p, "uHeadlightMode");
        int lastGroup = -1;
        for (int i = 0; i < mesh.parts.length; i++) {
            CarMesh.Part part = mesh.parts[i];
            boolean isGlass = part.material == CarMesh.GLASS || part.material == CarMesh.LENS;
            if (isGlass != glassPass) continue;
            if (reflection && (part.material == CarMesh.INTERIOR)) continue;
            if (part.group != lastGroup) {
                lastGroup = part.group;
                GLES20.glUniformMatrix4fv(uModel, 1, false, partModels[lastGroup], 0);
            }
            if (glassPass) {
                // 车窗采用官网同款深熏黑隐私玻璃 (0.70)，柔和隐藏内饰低模；灯罩采用清澈透明 (0.20)
                GLES20.glUniform1f(uAlpha, part.material == CarMesh.LENS ? 0.20f : 0.70f);
            }
            GLES20.glUniform1f(uHeadlightMode, part.material == CarMesh.HEADLIGHT ? lightCurrent : 0f);
            material(part.material, uBase, uMat, uEmit);
            GLES20.glBindBuffer(GLES20.GL_ARRAY_BUFFER, vbo[i]);
            GLES20.glVertexAttribPointer(aPos, 3, GLES20.GL_SHORT, true, CarMesh.STRIDE, 0);
            GLES20.glVertexAttribPointer(aNrm, 4, GLES20.GL_BYTE, true, CarMesh.STRIDE, 8);
            GLES20.glBindBuffer(GLES20.GL_ELEMENT_ARRAY_BUFFER, ibo[i]);
            GLES20.glDrawElements(GLES20.GL_TRIANGLES, part.indexCount, GLES20.GL_UNSIGNED_SHORT, 0);
        }
        GLES20.glDisableVertexAttribArray(aPos);
        GLES20.glDisableVertexAttribArray(aNrm);
    }

    private void computePartModels(float[] modelMatrix) {
        // 预计算每个动件组的世界矩阵（车身 + 局部铰链旋转）
        for (int g = 0; g < CarMesh.GROUP_COUNT; g++) {
            CarMesh.Pivot pv = mesh.pivots[g];
            float t = doorCurrent[g];
            if (g == CarMesh.GROUP_BODY || pv.axis == CarMesh.AXIS_NONE || t <= 0.0001f) {
                System.arraycopy(modelMatrix, 0, partModels[g], 0, 16);
            } else {
                float eased = 1f - (1f - t) * (1f - t) * (1f - t);
                float deg = pv.maxDeg * eased;
                Matrix.setIdentityM(hinge, 0);
                Matrix.translateM(hinge, 0, pv.px, pv.py, pv.pz);
                if (pv.axis == CarMesh.AXIS_X) {
                    Matrix.rotateM(hinge, 0, deg, 1f, 0f, 0f);
                } else if (pv.axis == CarMesh.AXIS_Y) {
                    Matrix.rotateM(hinge, 0, deg, 0f, 1f, 0f);
                }
                Matrix.translateM(hinge, 0, -pv.px, -pv.py, -pv.pz);
                Matrix.multiplyMM(partModels[g], 0, modelMatrix, 0, hinge, 0);
            }
        }
    }

    /** 程序化材质表：基色、(漫反射, 粗糙度, 金属度, 清漆)、自发光。 */
    private void material(int id, int uBase, int uMat, int uEmit) {
        float pulse = 0.85f + 0.15f * (float) Math.sin(time * 1.7f);
        switch (id) {
            case CarMesh.PAINT: {
                // 参照领克官方展厅 CarPaint_Grey / CarPaint_White / CarPaint_Black 校准三档车漆：
                // · 白（极昼白）：压低漫反射倍率避免引擎盖 248 过曝拍平，留出顶面到侧面的立体冷白过渡
                // · 黑（暗夜黑）：压暗底漆、降粗糙度与金属度，杜绝整车发灰成炭灰，只保留锐利清漆反光带
                // · 灰/绿金属漆：提高金属度与清漆对比，呈现正视通透、掠射沉稳的金属漆 Flop 质感
                float luma = paint[0] * 0.2126f + paint[1] * 0.7152f + paint[2] * 0.0722f;
                float isWhite = clamp((luma - 0.42f) / 0.30f, 0f, 1f);
                float isBlack = clamp((0.025f - luma) / 0.018f, 0f, 1f);
                float diffK = lerp(lerp(0.96f, 0.84f, isWhite), 0.35f, isBlack);
                float rough = lerp(lerp(0.24f, 0.26f, isWhite), 0.05f, isBlack);
                float metal = lerp(lerp(0.56f, 0.05f, isWhite), 0.04f, isBlack);
                float coat = lerp(lerp(0.88f, 0.82f, isWhite), 0.42f, isBlack);
                float baseScale = lerp(1.0f, 0.40f, isBlack);
                GLES20.glUniform3f(uBase, paint[0] * baseScale, paint[1] * baseScale, paint[2] * baseScale);
                GLES20.glUniform4f(uMat, diffK, rough, metal, coat);
                GLES20.glUniform3f(uEmit, 0, 0, 0);
                break;
            }
            case CarMesh.GLASS:
                // 官网同款深熏黑隐私车窗与全景天窗，带清透棚拍高光与天光反射
                GLES20.glUniform3f(uBase, 0.008f, 0.014f, 0.018f);
                GLES20.glUniform4f(uMat, 0.14f, 0.02f, 0.04f, 0.95f);
                GLES20.glUniform3f(uEmit, 0, 0, 0);
                break;
            case CarMesh.LENS:
                // 前/后灯清澈透明灯罩，无色通透且带晶莹高光
                GLES20.glUniform3f(uBase, 0.02f, 0.025f, 0.03f);
                GLES20.glUniform4f(uMat, 0.05f, 0.015f, 0.05f, 0.50f);
                GLES20.glUniform3f(uEmit, 0, 0, 0);
                break;
            case CarMesh.CHROME:
                GLES20.glUniform3f(uBase, 0.88f, 0.90f, 0.94f);
                GLES20.glUniform4f(uMat, 0.08f, 0.04f, 0.98f, 0.30f);
                GLES20.glUniform3f(uEmit, 0, 0, 0);
                break;
            case CarMesh.TIRE:
                GLES20.glUniform3f(uBase, 0.012f, 0.013f, 0.015f);
                GLES20.glUniform4f(uMat, 0.92f, 0.92f, 0.02f, 0.0f);
                GLES20.glUniform3f(uEmit, 0, 0, 0);
                break;
            case CarMesh.RIM:
                GLES20.glUniform3f(uBase, 0.62f, 0.65f, 0.69f);
                GLES20.glUniform4f(uMat, 0.24f, 0.16f, 0.92f, 0.35f);
                GLES20.glUniform3f(uEmit, 0, 0, 0);
                break;
            case CarMesh.HEADLIGHT: {
                // 0=关闭(冷灰灯腔), 1=近光(温润冷白), 2=远光(高穿透冷蓝白强光)
                float low = clamp(lightCurrent, 0f, 1f);
                float high = clamp(lightCurrent - 1f, 0f, 1f);
                float br = lerp(0.28f, 0.80f, low) + high * 0.20f;
                float bg = lerp(0.31f, 0.86f, low) + high * 0.14f;
                float bb = lerp(0.35f, 0.94f, low) + high * 0.06f;
                float er = lerp(0.03f, 1.25f, low) + high * 1.35f;
                float eg = lerp(0.04f, 1.38f, low) + high * 1.50f;
                float eb = lerp(0.05f, 1.55f, low) + high * 1.85f;
                GLES20.glUniform3f(uBase, br, bg, bb);
                GLES20.glUniform4f(uMat, 0.30f, 0.04f, 0.35f, 0.95f);
                GLES20.glUniform3f(uEmit, er, eg, eb);
                break;
            }
            case CarMesh.TAILLIGHT: {
                float on = clamp(lightCurrent, 0f, 1f);
                GLES20.glUniform3f(uBase, lerp(0.18f, 0.42f, on), 0.015f, 0.015f);
                GLES20.glUniform4f(uMat, 0.38f, 0.06f, 0.12f, 1.0f);
                GLES20.glUniform3f(uEmit, lerp(0.06f, 1.28f, on), lerp(0.005f, 0.06f, on), lerp(0.005f, 0.03f, on));
                break;
            }
            case CarMesh.GLOSS:
                // 钢琴烤漆亮黑（悬浮顶/B柱/亮黑格栅）：深黑底 + 锐利镜面清漆
                GLES20.glUniform3f(uBase, 0.008f, 0.009f, 0.011f);
                GLES20.glUniform4f(uMat, 0.35f, 0.05f, 0.12f, 1.25f);
                GLES20.glUniform3f(uEmit, 0, 0, 0);
                break;
            case CarMesh.INTERIOR:
                GLES20.glUniform3f(uBase, 0.05f, 0.05f, 0.055f);
                GLES20.glUniform4f(uMat, 0.7f, 0.8f, 0f, 0f);
                GLES20.glUniform3f(uEmit, 0, 0, 0);
                break;
            case CarMesh.TRIM:
            default:
                GLES20.glUniform3f(uBase, 0.022f, 0.023f, 0.026f);
                GLES20.glUniform4f(uMat, 0.85f, 0.68f, 0.04f, 0.10f);
                GLES20.glUniform3f(uEmit, 0, 0, 0);
                break;
        }
    }

    private static int loc(int program, String name) {
        return GLES20.glGetUniformLocation(program, name);
    }

    private static int program(String vs, String fs) {
        int v = shader(GLES20.GL_VERTEX_SHADER, vs), f = shader(GLES20.GL_FRAGMENT_SHADER, fs);
        int p = GLES20.glCreateProgram();
        GLES20.glAttachShader(p, v);
        GLES20.glAttachShader(p, f);
        GLES20.glLinkProgram(p);
        int[] ok = new int[1];
        GLES20.glGetProgramiv(p, GLES20.GL_LINK_STATUS, ok, 0);
        GLES20.glDeleteShader(v);
        GLES20.glDeleteShader(f);
        if (ok[0] == 0) {
            String log = GLES20.glGetProgramInfoLog(p);
            GLES20.glDeleteProgram(p);
            throw new IllegalStateException("Program link failed: " + log);
        }
        return p;
    }

    private static int shader(int type, String source) {
        int s = GLES20.glCreateShader(type);
        GLES20.glShaderSource(s, source);
        GLES20.glCompileShader(s);
        int[] ok = new int[1];
        GLES20.glGetShaderiv(s, GLES20.GL_COMPILE_STATUS, ok, 0);
        if (ok[0] == 0) {
            String log = GLES20.glGetShaderInfoLog(s);
            GLES20.glDeleteShader(s);
            throw new IllegalStateException("Shader compile failed: " + log);
        }
        return s;
    }

    private void destroyGl() {
        Log.i(TAG, "destroyGl glReady=" + glReady + " size=" + width + "x" + height);
        glReady = false;
        if (display != EGL14.EGL_NO_DISPLAY) {
            if (context != EGL14.EGL_NO_CONTEXT && surface != EGL14.EGL_NO_SURFACE) {
                EGL14.eglMakeCurrent(display, surface, surface, context);
                if (vbo != null) GLES20.glDeleteBuffers(vbo.length, vbo, 0);
                if (ibo != null) GLES20.glDeleteBuffers(ibo.length, ibo, 0);
                if (floorVbo != 0) GLES20.glDeleteBuffers(1, new int[]{floorVbo}, 0);
                if (envSharpTex != 0) GLES20.glDeleteTextures(1, new int[]{envSharpTex}, 0);
                if (envBlurTex != 0) GLES20.glDeleteTextures(1, new int[]{envBlurTex}, 0);
                if (carProgram != 0) GLES20.glDeleteProgram(carProgram);
                if (floorProgram != 0) GLES20.glDeleteProgram(floorProgram);
            }
            EGL14.eglMakeCurrent(display, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT);
            if (surface != EGL14.EGL_NO_SURFACE) EGL14.eglDestroySurface(display, surface);
            if (context != EGL14.EGL_NO_CONTEXT) EGL14.eglDestroyContext(display, context);
            EGL14.eglReleaseThread();
            EGL14.eglTerminate(display);
        }
        surface = EGL14.EGL_NO_SURFACE;
        context = EGL14.EGL_NO_CONTEXT;
        display = EGL14.EGL_NO_DISPLAY;
        if (window != null) {
            window.release();
            window = null;
        }
    }

    /**
     * 生成汽车摄影棚 HDR 球面环境贴图（RGBM 编码，峰值 4.0×）及预滤波模糊贴图。
     * 包含：顶置弧形主柔光天幕 + 环绕地平线腰线反光带 + 两侧吸光黑旗板（Negative Fill），
     * 在 GLES 2.0 车机上零扩展实现真实清漆刀锋反光与金属漆柔和珠光过渡。
     * 编码后的 RGBM 字节在进程内静态缓存一次（约 520KB），重建纹理时无需重复计算。
     */
    private void initStudioIbl() {
        loadStudioIblAssets(assets);
        ensureStudioIblCache();
        ByteBuffer sharp = cachedSharpRgbm.duplicate();
        sharp.rewind();
        envSharpTex = uploadRgbmBuffer(sharp, IBL_SHARP_W, IBL_SHARP_H);
        ByteBuffer blur = cachedBlurRgbm.duplicate();
        blur.rewind();
        envBlurTex = uploadRgbmBuffer(blur, IBL_BLUR_W, IBL_BLUR_H);
    }

    private static synchronized void loadStudioIblAssets(AssetManager assets) {
        if (cachedSharpRgbm != null && cachedBlurRgbm != null) return;
        try (InputStream sharp = assets.open("showroom/studio-sharp.rgbm");
             InputStream blur = assets.open("showroom/studio-blur.rgbm")) {
            StudioIblAssets loaded = StudioIblAssets.load(sharp, blur);
            cachedSharpRgbm = loaded.sharp;
            cachedBlurRgbm = loaded.blur;
            Log.i(TAG, "Studio IBL loaded from packaged assets");
        } catch (Exception | LinkageError error) {
            Log.w(TAG, "Studio IBL assets unavailable; generating fallback", error);
        }
    }

    private static synchronized void ensureStudioIblCache() {
        if (cachedSharpRgbm != null && cachedBlurRgbm != null) return;
        // 512x256 高清 HDR 棚拍反射贴图，让清漆、钢琴黑、玻璃与镀铬反光边缘干脆锐利
        final int w = IBL_SHARP_W, h = IBL_SHARP_H;
        float[] hdr = new float[w * h * 3];
        for (int y = 0; y < h; y++) {
            float v = (y + 0.5f) / h; // 0=天顶, 0.5=地平线, 1=地底
            double elev = (0.5 - v) * Math.PI;
            double cy = Math.cos(elev);
            double sy = Math.sin(elev);
            for (int x = 0; x < w; x++) {
                float u = (x + 0.5f) / w;
                double az = (u - 0.5) * Math.PI * 2.0;
                double dx = cy * Math.cos(az);
                double dy = sy;
                double dz = cy * Math.sin(az);

                // 基础暗棚墙面与地面：低反射暗壁保持黑漆/深灰漆纯正深邃，避免侧面泛灰白雾
                float r, g, b;
                if (dy >= 0) {
                    float t = (float) Math.pow(dy, 0.55);
                    r = lerp(0.22f, 0.16f, t);
                    g = lerp(0.225f, 0.165f, t);
                    b = lerp(0.235f, 0.175f, t);
                } else {
                    float t = (float) smoothstep(0.0, 0.35, -dy);
                    r = lerp(0.14f, 0.04f, t);
                    g = lerp(0.145f, 0.042f, t);
                    b = lerp(0.155f, 0.046f, t);
                }

                // 1. 聚焦地平线腰线反光带（精准勾勒肩线与腰线刀锋高光，不把整块车门照成灰白）
                float horBand = (float) Math.exp(-Math.pow((dy - 0.06) / 0.055, 2.0));
                float horGain = horBand * 0.65f;
                r += horGain * 0.99f;
                g += horGain * 1.00f;
                b += horGain * 1.02f;

                // 2. 顶置高亮度柔光天幕（给机盖/车顶提供通透清漆反光与充足棚拍漫射能量）
                if (dy > 0.12) {
                    double px = dx / (dy + 0.42);
                    double pz = dz / (dy + 0.42);
                    float soft1 = softRect(px + 0.10, pz, 1.05, 0.58, 0.50);
                    float topFade = (float) smoothstep(0.12, 0.42, dy);
                    float topGain = soft1 * 1.65f * topFade;
                    r += topGain;
                    g += topGain;
                    b += topGain * 1.01f;
                }

                // 3. 左右侧柔光灯箱，雕塑前后翼子板与轮拱立体感
                float side1 = (float) Math.pow(Math.max(0.0, dx * -0.55 + dy * 0.45 + dz * 0.70), 7.0);
                float side2 = (float) Math.pow(Math.max(0.0, dx * 0.68 + dy * 0.40 - dz * 0.60), 8.0);
                r += side1 * 0.95f + side2 * 0.65f;
                g += side1 * 0.96f + side2 * 0.66f;
                b += side1 * 0.99f + side2 * 0.69f;

                // 4. 吸光黑旗板（Negative Fill），在金属曲面间切出干净的明暗层次
                float neg1 = (float) (Math.exp(-Math.pow((dy - 0.24) / 0.16, 2.0))
                        * Math.exp(-Math.pow(Math.sin(az - 0.40) / 0.50, 2.0)));
                float negAtten = 1.0f - clamp(neg1 * 0.36f, 0f, 0.38f);
                r *= negAtten;
                g *= negAtten;
                b *= negAtten;

                int idx = (y * w + x) * 3;
                hdr[idx] = r;
                hdr[idx + 1] = g;
                hdr[idx + 2] = b;
            }
        }
        ByteBuffer sharpBuf = encodeRgbm(hdr, w, h);

        // 下采样至 64x32 并做多轮可分离球面盒式模糊，生成金属漆/漫反射用预滤波 IBL
        final int bw = IBL_BLUR_W, bh = IBL_BLUR_H;
        final int sx = w / bw, sy = h / bh;
        final float invBox = 1f / (sx * sy);
        float[] blur = new float[bw * bh * 3];
        for (int y = 0; y < bh; y++) {
            for (int x = 0; x < bw; x++) {
                float sr = 0, sg = 0, sb = 0;
                for (int dy = 0; dy < sy; dy++) {
                    for (int dx = 0; dx < sx; dx++) {
                        int i = ((y * sy + dy) * w + (x * sx + dx)) * 3;
                        sr += hdr[i]; sg += hdr[i + 1]; sb += hdr[i + 2];
                    }
                }
                int o = (y * bw + x) * 3;
                blur[o] = sr * invBox; blur[o + 1] = sg * invBox; blur[o + 2] = sb * invBox;
            }
        }
        float[] scratch = new float[blur.length];
        for (int pass = 0; pass < 4; pass++) {
            blurHorizontal(blur, scratch, bw, bh, 3);
            blurVertical(scratch, blur, bw, bh, 2);
        }
        cachedSharpRgbm = sharpBuf;
        cachedBlurRgbm = encodeRgbm(blur, bw, bh);
    }

    private static void blurHorizontal(float[] src, float[] dst, int w, int h, int rad) {
        float inv = 1f / (rad * 2 + 1);
        for (int y = 0; y < h; y++) {
            for (int x = 0; x < w; x++) {
                float r = 0, g = 0, b = 0;
                for (int k = -rad; k <= rad; k++) {
                    int sx = (x + k + w) % w;
                    int i = (y * w + sx) * 3;
                    r += src[i]; g += src[i + 1]; b += src[i + 2];
                }
                int o = (y * w + x) * 3;
                dst[o] = r * inv; dst[o + 1] = g * inv; dst[o + 2] = b * inv;
            }
        }
    }

    private static void blurVertical(float[] src, float[] dst, int w, int h, int rad) {
        float inv = 1f / (rad * 2 + 1);
        for (int y = 0; y < h; y++) {
            for (int x = 0; x < w; x++) {
                float r = 0, g = 0, b = 0;
                for (int k = -rad; k <= rad; k++) {
                    int sy = Math.max(0, Math.min(h - 1, y + k));
                    int i = (sy * w + x) * 3;
                    r += src[i]; g += src[i + 1]; b += src[i + 2];
                }
                int o = (y * w + x) * 3;
                dst[o] = r * inv; dst[o + 1] = g * inv; dst[o + 2] = b * inv;
            }
        }
    }

    private static ByteBuffer encodeRgbm(float[] hdr, int w, int h) {
        ByteBuffer buf = ByteBuffer.allocateDirect(w * h * 4);
        for (int i = 0; i < w * h; i++) {
            float r = hdr[i * 3] / 4.0f;
            float g = hdr[i * 3 + 1] / 4.0f;
            float b = hdr[i * 3 + 2] / 4.0f;
            float m = Math.max(Math.max(r, g), Math.max(b, 1e-4f));
            m = clamp((float) Math.ceil(m * 255.0) / 255.0f, 1f / 255f, 1f);
            buf.put((byte) Math.round(clamp(r / m, 0f, 1f) * 255f));
            buf.put((byte) Math.round(clamp(g / m, 0f, 1f) * 255f));
            buf.put((byte) Math.round(clamp(b / m, 0f, 1f) * 255f));
            buf.put((byte) Math.round(m * 255f));
        }
        buf.position(0);
        return buf;
    }

    private static int uploadRgbmBuffer(ByteBuffer buf, int w, int h) {
        int[] ids = new int[1];
        GLES20.glGenTextures(1, ids, 0);
        GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, ids[0]);
        GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_LINEAR);
        GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_MAG_FILTER, GLES20.GL_LINEAR);
        GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_REPEAT);
        GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE);
        GLES20.glTexImage2D(GLES20.GL_TEXTURE_2D, 0, GLES20.GL_RGBA, w, h, 0,
                GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, buf);
        return ids[0];
    }

    private static float lerp(float a, float b, float t) {
        return a + (b - a) * t;
    }

    private static double smoothstep(double e0, double e1, double x) {
        double t = Math.max(0.0, Math.min(1.0, (x - e0) / (e1 - e0)));
        return t * t * (3.0 - 2.0 * t);
    }

    private static float softRect(double px, double py, double hx, double hy, double soft) {
        double dx = Math.abs(px) - hx;
        double dy = Math.abs(py) - hy;
        return (float) (1.0 - smoothstep(-soft, soft, Math.max(dx, dy)));
    }

    private static float clamp(float v, float lo, float hi) {
        return v < lo ? lo : (v > hi ? hi : v);
    }

    /** sRGB ARGB → 线性 RGB（近似 γ=2.2）。 */
    private static void toLinear(int argb, float[] out) {
        out[0] = (float) Math.pow(((argb >> 16) & 0xff) / 255f, 2.2);
        out[1] = (float) Math.pow(((argb >> 8) & 0xff) / 255f, 2.2);
        out[2] = (float) Math.pow((argb & 0xff) / 255f, 2.2);
    }
}
