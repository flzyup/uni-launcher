package xyz.i4o.uni.launcher;

import android.content.Context;
import android.graphics.SurfaceTexture;
import android.media.AudioAttributes;
import android.media.MediaPlayer;
import android.opengl.EGL14;
import android.opengl.EGLConfig;
import android.opengl.EGLContext;
import android.opengl.EGLDisplay;
import android.opengl.EGLSurface;
import android.opengl.GLES11Ext;
import android.opengl.GLES20;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.Looper;
import android.view.Surface;

import java.io.File;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.FloatBuffer;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

import io.flutter.plugin.common.MethodChannel;
import io.flutter.view.TextureRegistry;
import xyz.i4o.uni.launcher.log.LogTags;
import xyz.i4o.uni.launcher.log.UniLog;

/**
 * Process-wide single-decoder, multi-surface video wallpaper mirror (GLES 2.0).
 *
 * <p>Decodes one {@link MediaPlayer} stream into a single OES {@link SurfaceTexture}
 * and blits each decoded frame to every active playing consumer ({@code MainActivity}
 * desktop and {@code FeatureScreenPresentation} cluster) via EGL14 window surfaces:
 * <ul>
 *   <li>Zero consumers playing &rarr; decoder and EGL input texture are released (0% CPU/VPU).</li>
 *   <li>1 consumer playing (e.g. only cluster while Amap covers desktop) &rarr; 1 decoder, 1 blit.</li>
 *   <li>2 consumers on the same video &rarr; 1 hardware decoder shared across both screens,
 *       saving ~50% decode CPU/VPU/RAM with frame-exact sync.</li>
 * </ul>
 * Falls back cleanly to {@code null} result if GL init fails so Dart keeps the static poster.
 */
public final class SharedWallpaperVideo {
    private static final String VERT_SHADER =
            "attribute vec4 aPos;\n"
                    + "attribute vec4 aTex;\n"
                    + "uniform mat4 uTexMatrix;\n"
                    + "varying vec2 vTex;\n"
                    + "void main() {\n"
                    + "  gl_Position = aPos;\n"
                    + "  vTex = (uTexMatrix * aTex).xy;\n"
                    + "}\n";

    private static final String FRAG_SHADER =
            "#extension GL_OES_EGL_image_external : require\n"
                    + "precision mediump float;\n"
                    + "varying vec2 vTex;\n"
                    + "uniform samplerExternalOES sTex;\n"
                    + "void main() {\n"
                    + "  gl_FragColor = texture2D(sTex, vTex);\n"
                    + "}\n";

    private static final float[] QUAD_POS = {
            -1f, -1f,
             1f, -1f,
            -1f,  1f,
             1f,  1f,
    };

    private static final float[] QUAD_TEX = {
            0f, 0f,
            1f, 0f,
            0f, 1f,
            1f, 1f,
    };

    private static SharedWallpaperVideo instance;

    private final Context appContext;
    private final WallpaperMediaStore store;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final Map<Client, Consumer> consumers = new LinkedHashMap<>();

    // Decoder state (main thread only)
    private MediaPlayer player;
    private String activePath = "";
    private int videoWidth = 1;
    private int videoHeight = 1;
    private boolean prepared;
    private boolean firstFrameSeen;
    private final Runnable prepareTimeout = this::releaseDecoderIfIdleOrFailed;

    // GL thread state (glHandler only)
    private HandlerThread glThread;
    private Handler glHandler;
    private EGLDisplay eglDisplay = EGL14.EGL_NO_DISPLAY;
    private EGLContext eglContext = EGL14.EGL_NO_CONTEXT;
    private EGLConfig eglConfig;
    private EGLSurface pbufferSurface = EGL14.EGL_NO_SURFACE;
    private int program;
    private int aPosLoc;
    private int aTexLoc;
    private int uTexMatrixLoc;
    private int oesTexId;
    private SurfaceTexture inputTexture;
    private Surface inputSurface;
    private final float[] stMatrix = new float[16];
    private final FloatBuffer posBuf;
    private final FloatBuffer texBuf;

    /** Per-FlutterEngine handle registered on MainActivity or FeatureScreenPresentation. */
    public static final class Client {
        private final SharedWallpaperVideo shared;
        private final TextureRegistry registry;
        private final MethodChannel events;
        private final int maxWidth;
        private final int maxHeight;
        private boolean visible = true;
        private boolean closed;

        private Client(SharedWallpaperVideo shared, TextureRegistry registry,
                       MethodChannel events, int maxWidth, int maxHeight) {
            this.shared = shared;
            this.registry = registry;
            this.events = events;
            this.maxWidth = maxWidth;
            this.maxHeight = maxHeight;
        }

        public void setVisible(boolean value) {
            if (closed || visible == value) return;
            visible = value;
            if (!value) shared.stopClient(this);
        }

        public void play(String cover, int token, MethodChannel.Result result) {
            if (closed || !visible) {
                result.success(null);
                return;
            }
            shared.play(this, cover, token, result);
        }

        public void setPlaying(int token, boolean playing) {
            if (closed) return;
            shared.setPlaying(this, token, playing);
        }

        public void stop(int token) {
            if (closed) return;
            shared.stopToken(this, token);
        }

        public void close() {
            if (closed) return;
            closed = true;
            visible = false;
            shared.stopClient(this);
        }
    }

    private static final class Consumer {
        final Client client;
        final int token;
        final String path;
        final TextureRegistry.SurfaceTextureEntry entry;
        final Surface surface;
        final int maxWidth;
        final int maxHeight;
        MethodChannel.Result pending;
        boolean playing = true;
        EGLSurface eglSurface = EGL14.EGL_NO_SURFACE;
        int surfaceWidth = 1;
        int surfaceHeight = 1;

        Consumer(Client client, int token, String path,
                 TextureRegistry.SurfaceTextureEntry entry, Surface surface,
                 int maxWidth, int maxHeight, MethodChannel.Result pending) {
            this.client = client;
            this.token = token;
            this.path = path;
            this.entry = entry;
            this.surface = surface;
            this.maxWidth = maxWidth;
            this.maxHeight = maxHeight;
            this.pending = pending;
        }
    }

    public static synchronized Client attach(Context context, TextureRegistry registry,
                                             MethodChannel events, int maxWidth, int maxHeight) {
        if (instance == null) {
            instance = new SharedWallpaperVideo(context.getApplicationContext());
        }
        return new Client(instance, registry, events, maxWidth, maxHeight);
    }

    /** Diagnostics snapshot for tests/dumpsys. */
    public static synchronized Map<String, Object> diagnostics() {
        Map<String, Object> out = new HashMap<>();
        if (instance == null) {
            out.put("consumers", 0);
            out.put("decoderActive", false);
            return out;
        }
        out.put("consumers", instance.consumers.size());
        out.put("decoderActive", instance.player != null);
        out.put("path", instance.activePath);
        out.put("width", instance.videoWidth);
        out.put("height", instance.videoHeight);
        return out;
    }

    /** Scales video dimensions to stay within consumer's max display bounds. */
    static int[] fitBounds(int videoW, int videoH, int maxW, int maxH) {
        int vw = Math.max(1, videoW);
        int vh = Math.max(1, videoH);
        int mw = Math.max(1, maxW);
        int mh = Math.max(1, maxH);
        double scale = Math.min(1.0, Math.min((double) mw / vw, (double) mh / vh));
        int w = Math.max(2, (int) Math.round(vw * scale));
        int h = Math.max(2, (int) Math.round(vh * scale));
        return new int[]{w, h};
    }

    private SharedWallpaperVideo(Context appContext) {
        this.appContext = appContext;
        this.store = new WallpaperMediaStore(appContext);
        posBuf = ByteBuffer.allocateDirect(QUAD_POS.length * 4).order(ByteOrder.nativeOrder()).asFloatBuffer();
        posBuf.put(QUAD_POS).position(0);
        texBuf = ByteBuffer.allocateDirect(QUAD_TEX.length * 4).order(ByteOrder.nativeOrder()).asFloatBuffer();
        texBuf.put(QUAD_TEX).position(0);
    }

    private void addConsumer(Client client, Consumer consumer) {
        synchronized (consumers) {
            consumers.put(client, consumer);
        }
    }

    private Consumer getConsumer(Client client) {
        synchronized (consumers) {
            return consumers.get(client);
        }
    }

    private Consumer removeConsumer(Client client) {
        synchronized (consumers) {
            return consumers.remove(client);
        }
    }

    private List<Consumer> snapshotConsumers() {
        synchronized (consumers) {
            return new ArrayList<>(consumers.values());
        }
    }

    private void play(Client client, String cover, int token, MethodChannel.Result result) {
        stopClient(client);
        File file;
        try {
            file = store.videoForCover(cover);
        } catch (Exception e) {
            UniLog.w(LogTags.WALLPAPER, "无法定位视频壁纸文件", e);
            result.success(null);
            return;
        }
        if (file == null || !file.isFile()) {
            result.success(null);
            return;
        }
        String path = file.getAbsolutePath();
        TextureRegistry.SurfaceTextureEntry entry = client.registry.createSurfaceTexture();
        int[] initDims = fitBounds(videoWidth > 1 ? videoWidth : 1920,
                videoHeight > 1 ? videoHeight : 1080, client.maxWidth, client.maxHeight);
        entry.surfaceTexture().setDefaultBufferSize(initDims[0], initDims[1]);
        Surface surface = new Surface(entry.surfaceTexture());
        Consumer consumer = new Consumer(client, token, path, entry, surface,
                client.maxWidth, client.maxHeight, result);
        consumer.surfaceWidth = initDims[0];
        consumer.surfaceHeight = initDims[1];
        addConsumer(client, consumer);

        ensureGlThread();
        glHandler.post(() -> {
            if (!initEglLocked()) {
                main.post(() -> failConsumer(consumer));
                return;
            }
            if (!attachConsumerSurfaceLocked(consumer)) {
                main.post(() -> failConsumer(consumer));
                return;
            }
            // If decoder is already streaming the exact same file with a decoded frame,
            // blit immediately so the second screen joins with zero restart stutter.
            main.post(() -> {
                if (getConsumer(client) != consumer) return;
                if (player != null && path.equals(activePath) && firstFrameSeen) {
                    resizeConsumerSurface(consumer, videoWidth, videoHeight);
                    completeConsumer(consumer);
                    updatePlayerPlaybackState();
                    if (glHandler != null) glHandler.post(this::renderLatestFrameLocked);
                } else if (player == null || !path.equals(activePath)) {
                    startDecoder(path);
                }
            });
        });
    }

    private void startDecoder(String path) {
        releaseDecoder();
        activePath = path;
        prepared = false;
        firstFrameSeen = false;
        // Evict any consumers asking for a stale path during carousel transition.
        List<Client> stale = new ArrayList<>();
        synchronized (consumers) {
            for (Map.Entry<Client, Consumer> e : consumers.entrySet()) {
                if (!path.equals(e.getValue().path)) stale.add(e.getKey());
            }
        }
        for (Client c : stale) stopClient(c);
        if (snapshotConsumers().isEmpty()) {
            releaseGlIfIdle();
            return;
        }
        final Surface target = inputSurface;
        if (target == null || !target.isValid()) {
            failAllConsumers();
            return;
        }
        try {
            MediaPlayer next = new MediaPlayer();
            player = next;
            next.setAudioAttributes(new AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA).build());
            next.setVolume(0f, 0f);
            next.setSurface(target);
            next.setDataSource(path);
            next.setOnErrorListener((media, what, extra) -> {
                if (media == player) {
                    UniLog.w(LogTags.WALLPAPER, "共享视频壁纸播放失败", "what", what, "extra", extra);
                    failAllConsumers();
                }
                return true;
            });
            next.setOnPreparedListener(media -> {
                if (media != player) return;
                prepared = true;
                videoWidth = Math.max(1, media.getVideoWidth());
                videoHeight = Math.max(1, media.getVideoHeight());
                for (Consumer c : consumers.values()) {
                    resizeConsumerSurface(c, videoWidth, videoHeight);
                }
                try {
                    int audio = media.getSelectedTrack(MediaPlayer.TrackInfo.MEDIA_TRACK_TYPE_AUDIO);
                    if (audio >= 0) media.deselectTrack(audio);
                } catch (RuntimeException ignored) {
                }
                try {
                    media.setLooping(true);
                    if (anyPlaying()) media.start();
                } catch (RuntimeException e) {
                    UniLog.w(LogTags.WALLPAPER, "无法启动共享视频壁纸", e);
                    failAllConsumers();
                }
            });
            next.setOnInfoListener((media, what, extra) -> {
                if (media != player || what != MediaPlayer.MEDIA_INFO_VIDEO_RENDERING_START) return false;
                main.removeCallbacks(prepareTimeout);
                firstFrameSeen = true;
                videoWidth = Math.max(1, media.getVideoWidth());
                videoHeight = Math.max(1, media.getVideoHeight());
                for (Consumer c : new ArrayList<>(consumers.values())) {
                    resizeConsumerSurface(c, videoWidth, videoHeight);
                    completeConsumer(c);
                }
                UniLog.i(LogTags.WALLPAPER, "共享视频壁纸首帧",
                        "width", videoWidth, "height", videoHeight,
                        "consumers", consumers.size());
                return true;
            });
            main.postDelayed(prepareTimeout, 8000L);
            next.prepareAsync();
        } catch (Exception e) {
            UniLog.w(LogTags.WALLPAPER, "无法打开共享视频壁纸", e);
            failAllConsumers();
        }
    }

    private void resizeConsumerSurface(Consumer c, int vw, int vh) {
        int[] dims = fitBounds(vw, vh, c.maxWidth, c.maxHeight);
        if (c.surfaceWidth == dims[0] && c.surfaceHeight == dims[1]) return;
        c.surfaceWidth = dims[0];
        c.surfaceHeight = dims[1];
        try {
            c.entry.surfaceTexture().setDefaultBufferSize(dims[0], dims[1]);
        } catch (RuntimeException ignored) {
        }
    }

    private void completeConsumer(Consumer c) {
        MethodChannel.Result res = c.pending;
        if (res == null) return;
        c.pending = null;
        Map<String, Object> frame = new HashMap<>(4);
        frame.put("id", c.entry.id());
        frame.put("width", videoWidth);
        frame.put("height", videoHeight);
        try {
            res.success(frame);
        } catch (RuntimeException ignored) {
        }
    }

    private void setPlaying(Client client, int token, boolean playing) {
        Consumer c = getConsumer(client);
        if (c == null || c.token != token) return;
        c.playing = playing;
        updatePlayerPlaybackState();
    }

    private void stopToken(Client client, int token) {
        Consumer c = getConsumer(client);
        if (c != null && c.token == token) stopClient(client);
    }

    private void stopClient(Client client) {
        Consumer c = removeConsumer(client);
        if (c == null) return;
        if (c.pending != null) {
            MethodChannel.Result res = c.pending;
            c.pending = null;
            try { res.success(null); } catch (RuntimeException ignored) {}
        } else if (!client.closed) {
            try { client.events.invokeMethod("released", c.token); } catch (RuntimeException ignored) {}
        }
        if (glHandler != null) {
            glHandler.post(() -> {
                detachConsumerSurfaceLocked(c);
                main.post(() -> {
                    try { c.surface.release(); } catch (RuntimeException ignored) {}
                    try { c.entry.release(); } catch (RuntimeException ignored) {}
                });
            });
        } else {
            try { c.surface.release(); } catch (RuntimeException ignored) {}
            try { c.entry.release(); } catch (RuntimeException ignored) {}
        }
        if (snapshotConsumers().isEmpty()) {
            releaseDecoder();
            releaseGlIfIdle();
        } else {
            updatePlayerPlaybackState();
        }
    }

    private void failConsumer(Consumer c) {
        if (getConsumer(c.client) == c) stopClient(c.client);
    }

    private void failAllConsumers() {
        releaseDecoder();
        List<Client> keys;
        synchronized (consumers) {
            keys = new ArrayList<>(consumers.keySet());
        }
        for (Client client : keys) {
            stopClient(client);
        }
        releaseGlIfIdle();
    }

    private void releaseDecoderIfIdleOrFailed() {
        if (!firstFrameSeen) {
            UniLog.w(LogTags.WALLPAPER, "共享视频壁纸首帧超时，释放解码器");
            failAllConsumers();
        }
    }

    private boolean anyPlaying() {
        for (Consumer c : snapshotConsumers()) {
            if (c.playing) return true;
        }
        return false;
    }

    private void updatePlayerPlaybackState() {
        if (player == null || !prepared) return;
        try {
            if (anyPlaying()) {
                if (!player.isPlaying()) player.start();
            } else if (player.isPlaying()) {
                player.pause();
            }
        } catch (RuntimeException e) {
            UniLog.w(LogTags.WALLPAPER, "无法切换共享视频播放状态", e);
            failAllConsumers();
        }
    }

    private void releaseDecoder() {
        main.removeCallbacks(prepareTimeout);
        activePath = "";
        prepared = false;
        firstFrameSeen = false;
        if (player != null) {
            MediaPlayer old = player;
            player = null;
            try { old.release(); } catch (RuntimeException ignored) {}
            UniLog.i(LogTags.WALLPAPER, "共享视频壁纸解码器已释放");
        }
    }

    // ---- GLES 2.0 mirror thread ----

    private void ensureGlThread() {
        if (glThread != null && glThread.isAlive()) return;
        glThread = new HandlerThread("UniWallpaperGL");
        glThread.start();
        glHandler = new Handler(glThread.getLooper());
    }

    private boolean initEglLocked() {
        if (eglDisplay != EGL14.EGL_NO_DISPLAY && inputTexture != null) return true;
        try {
            eglDisplay = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY);
            if (eglDisplay == EGL14.EGL_NO_DISPLAY) return false;
            int[] version = new int[2];
            if (!EGL14.eglInitialize(eglDisplay, version, 0, version, 1)) return false;

            int[] attribs = {
                    EGL14.EGL_RED_SIZE, 8,
                    EGL14.EGL_GREEN_SIZE, 8,
                    EGL14.EGL_BLUE_SIZE, 8,
                    EGL14.EGL_ALPHA_SIZE, 8,
                    EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT,
                    EGL14.EGL_NONE
            };
            EGLConfig[] configs = new EGLConfig[1];
            int[] num = new int[1];
            if (!EGL14.eglChooseConfig(eglDisplay, attribs, 0, configs, 0, 1, num, 0) || num[0] < 1) {
                return false;
            }
            eglConfig = configs[0];
            int[] ctxAttribs = {EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE};
            eglContext = EGL14.eglCreateContext(eglDisplay, eglConfig, EGL14.EGL_NO_CONTEXT, ctxAttribs, 0);
            if (eglContext == EGL14.EGL_NO_CONTEXT) return false;

            int[] pbAttribs = {EGL14.EGL_WIDTH, 1, EGL14.EGL_HEIGHT, 1, EGL14.EGL_NONE};
            pbufferSurface = EGL14.eglCreatePbufferSurface(eglDisplay, eglConfig, pbAttribs, 0);
            if (!EGL14.eglMakeCurrent(eglDisplay, pbufferSurface, pbufferSurface, eglContext)) {
                return false;
            }

            program = buildProgram(VERT_SHADER, FRAG_SHADER);
            if (program == 0) return false;
            aPosLoc = GLES20.glGetAttribLocation(program, "aPos");
            aTexLoc = GLES20.glGetAttribLocation(program, "aTex");
            uTexMatrixLoc = GLES20.glGetUniformLocation(program, "uTexMatrix");

            int[] tex = new int[1];
            GLES20.glGenTextures(1, tex, 0);
            oesTexId = tex[0];
            GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, oesTexId);
            GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_LINEAR);
            GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES20.GL_TEXTURE_MAG_FILTER, GLES20.GL_LINEAR);
            GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE);
            GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE);

            inputTexture = new SurfaceTexture(oesTexId);
            inputTexture.setOnFrameAvailableListener(st -> onFrameAvailableLocked(), glHandler);
            inputSurface = new Surface(inputTexture);
            return true;
        } catch (Throwable error) {
            UniLog.w(LogTags.WALLPAPER, "共享视频 GL 初始化失败", error);
            releaseGlResourcesLocked();
            return false;
        }
    }

    private boolean attachConsumerSurfaceLocked(Consumer c) {
        try {
            int[] surfAttribs = {EGL14.EGL_NONE};
            c.eglSurface = EGL14.eglCreateWindowSurface(eglDisplay, eglConfig, c.surface, surfAttribs, 0);
            return c.eglSurface != EGL14.EGL_NO_SURFACE;
        } catch (Throwable error) {
            UniLog.w(LogTags.WALLPAPER, "创建消费端 EGLSurface 失败", error);
            c.eglSurface = EGL14.EGL_NO_SURFACE;
            return false;
        }
    }

    private void detachConsumerSurfaceLocked(Consumer c) {
        if (eglDisplay != EGL14.EGL_NO_DISPLAY && c.eglSurface != EGL14.EGL_NO_SURFACE) {
            try {
                EGL14.eglMakeCurrent(eglDisplay, pbufferSurface, pbufferSurface, eglContext);
                EGL14.eglDestroySurface(eglDisplay, c.eglSurface);
            } catch (Throwable ignored) {
            }
        }
        c.eglSurface = EGL14.EGL_NO_SURFACE;
    }

    private void onFrameAvailableLocked() {
        if (inputTexture == null || eglDisplay == EGL14.EGL_NO_DISPLAY) return;
        try {
            EGL14.eglMakeCurrent(eglDisplay, pbufferSurface, pbufferSurface, eglContext);
            inputTexture.updateTexImage();
            inputTexture.getTransformMatrix(stMatrix);
            renderLatestFrameLocked();
        } catch (Throwable ignored) {
        }
    }

    private void renderLatestFrameLocked() {
        if (program == 0 || oesTexId == 0 || eglDisplay == EGL14.EGL_NO_DISPLAY) return;
        List<Consumer> snapshot = snapshotConsumers();
        for (Consumer c : snapshot) {
            if (!c.playing || c.eglSurface == EGL14.EGL_NO_SURFACE) continue;
            try {
                if (!EGL14.eglMakeCurrent(eglDisplay, c.eglSurface, c.eglSurface, eglContext)) {
                    continue;
                }
                GLES20.glViewport(0, 0, c.surfaceWidth, c.surfaceHeight);
                GLES20.glClearColor(0f, 0f, 0f, 1f);
                GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT);
                GLES20.glUseProgram(program);
                GLES20.glActiveTexture(GLES20.GL_TEXTURE0);
                GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, oesTexId);
                GLES20.glUniformMatrix4fv(uTexMatrixLoc, 1, false, stMatrix, 0);
                posBuf.position(0);
                GLES20.glVertexAttribPointer(aPosLoc, 2, GLES20.GL_FLOAT, false, 0, posBuf);
                GLES20.glEnableVertexAttribArray(aPosLoc);
                texBuf.position(0);
                GLES20.glVertexAttribPointer(aTexLoc, 2, GLES20.GL_FLOAT, false, 0, texBuf);
                GLES20.glEnableVertexAttribArray(aTexLoc);
                GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4);
                EGL14.eglSwapBuffers(eglDisplay, c.eglSurface);
            } catch (Throwable ignored) {
            }
        }
    }

    private void releaseGlIfIdle() {
        if (!snapshotConsumers().isEmpty() || glHandler == null) return;
        final HandlerThread oldThread = glThread;
        glHandler.post(() -> {
            if (!snapshotConsumers().isEmpty()) return;
            releaseGlResourcesLocked();
            if (oldThread != null) oldThread.quitSafely();
        });
        glThread = null;
        glHandler = null;
    }

    private void releaseGlResourcesLocked() {
        if (inputSurface != null) {
            try { inputSurface.release(); } catch (Throwable ignored) {}
            inputSurface = null;
        }
        if (inputTexture != null) {
            try { inputTexture.setOnFrameAvailableListener(null); } catch (Throwable ignored) {}
            try { inputTexture.release(); } catch (Throwable ignored) {}
            inputTexture = null;
        }
        if (eglDisplay != EGL14.EGL_NO_DISPLAY) {
            try {
                if (oesTexId != 0) {
                    GLES20.glDeleteTextures(1, new int[]{oesTexId}, 0);
                    oesTexId = 0;
                }
                if (program != 0) {
                    GLES20.glDeleteProgram(program);
                    program = 0;
                }
                EGL14.eglMakeCurrent(eglDisplay, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT);
                if (pbufferSurface != EGL14.EGL_NO_SURFACE) EGL14.eglDestroySurface(eglDisplay, pbufferSurface);
                if (eglContext != EGL14.EGL_NO_CONTEXT) EGL14.eglDestroyContext(eglDisplay, eglContext);
                EGL14.eglTerminate(eglDisplay);
            } catch (Throwable ignored) {
            }
        }
        pbufferSurface = EGL14.EGL_NO_SURFACE;
        eglContext = EGL14.EGL_NO_CONTEXT;
        eglDisplay = EGL14.EGL_NO_DISPLAY;
    }

    private static int buildProgram(String vs, String fs) {
        int v = compileShader(GLES20.GL_VERTEX_SHADER, vs);
        int f = compileShader(GLES20.GL_FRAGMENT_SHADER, fs);
        if (v == 0 || f == 0) return 0;
        int prog = GLES20.glCreateProgram();
        GLES20.glAttachShader(prog, v);
        GLES20.glAttachShader(prog, f);
        GLES20.glLinkProgram(prog);
        int[] link = new int[1];
        GLES20.glGetProgramiv(prog, GLES20.GL_LINK_STATUS, link, 0);
        GLES20.glDeleteShader(v);
        GLES20.glDeleteShader(f);
        if (link[0] == 0) {
            GLES20.glDeleteProgram(prog);
            return 0;
        }
        return prog;
    }

    private static int compileShader(int type, String src) {
        int s = GLES20.glCreateShader(type);
        GLES20.glShaderSource(s, src);
        GLES20.glCompileShader(s);
        int[] ok = new int[1];
        GLES20.glGetShaderiv(s, GLES20.GL_COMPILE_STATUS, ok, 0);
        if (ok[0] == 0) {
            GLES20.glDeleteShader(s);
            return 0;
        }
        return s;
    }
}
