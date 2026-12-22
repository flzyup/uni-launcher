package xyz.i4o.uni.launcher.platform;

import android.graphics.SurfaceTexture;
import android.hardware.display.VirtualDisplay;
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

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.FloatBuffer;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

import io.flutter.view.TextureRegistry;
import xyz.i4o.uni.launcher.log.LogTags;
import xyz.i4o.uni.launcher.log.UniLog;

/**
 * On-demand GLES 2.0 dual-Surface mirror for {@link LiveNavigationHost}'s single
 * {@link VirtualDisplay}.
 *
 * <p>Zero-overhead invariant: when no secondary consumer (UNI特色屏 mini-map /
 * backdrop) is attached, the GL thread is never started and the VirtualDisplay
 * renders straight to the desktop's own Surface. When a secondary consumer
 * attaches, the VirtualDisplay is redirected into a single OES SurfaceTexture
 * and each rendered frame is blitted simultaneously to both desktop and cluster
 * surfaces — zero second Amap instance, zero screenshots, zero Bitmap copies.
 */
public final class SharedNavMirror {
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

    private static final float[] QUAD_POS = {-1f, -1f, 1f, -1f, -1f, 1f, 1f, 1f};
    private static final float[] QUAD_TEX = {0f, 0f, 1f, 0f, 0f, 1f, 1f, 1f};
    // Throttle cluster secondary blits to ~15 fps so Snapdragon 820A keeps the
    // desktop map card smooth at full frame rate without GPU/SurfaceFlinger stall.
    private static final long SECONDARY_BLIT_INTERVAL_NS = 66_000_000L;

    private static final Object LOCK = new Object();
    private static VirtualDisplay activeDisplay;
    private static Surface primarySurface;
    private static int sourceWidth = 1;
    private static int sourceHeight = 1;
    private static final Map<Object, Secondary> SECONDARIES = new LinkedHashMap<>();
    private static volatile Secondary[] secondarySnapshot = new Secondary[0];
    private static long lastSecondaryBlitNs = 0L;

    private static HandlerThread glThread;
    private static Handler glHandler;
    private static EGLDisplay eglDisplay = EGL14.EGL_NO_DISPLAY;
    private static EGLContext eglContext = EGL14.EGL_NO_CONTEXT;
    private static EGLConfig eglConfig;
    private static EGLSurface pbufferSurface = EGL14.EGL_NO_SURFACE;
    private static EGLSurface primaryEglSurface = EGL14.EGL_NO_SURFACE;
    private static int program;
    private static int aPosLoc;
    private static int aTexLoc;
    private static int uTexMatrixLoc;
    private static int oesTexId;
    private static SurfaceTexture inputTexture;
    private static Surface inputSurface;
    private static final float[] ST_MATRIX = new float[16];
    private static FloatBuffer posBuf;
    private static FloatBuffer texBuf;

    private static final class Secondary {
        final Object owner;
        final TextureRegistry.SurfaceTextureEntry entry;
        final Surface surface;
        int width;
        int height;
        EGLSurface eglSurface = EGL14.EGL_NO_SURFACE;

        Secondary(Object owner, TextureRegistry.SurfaceTextureEntry entry,
                  Surface surface, int width, int height) {
            this.owner = owner;
            this.entry = entry;
            this.surface = surface;
            this.width = width;
            this.height = height;
        }
    }

    private SharedNavMirror() {}

    /** Pure helper to fit secondary nav texture bounds without upscaling. */
    public static int[] fitBounds(int srcW, int srcH, int maxW, int maxH) {
        int sw = Math.max(1, srcW);
        int sh = Math.max(1, srcH);
        int mw = Math.max(1, maxW);
        int mh = Math.max(1, maxH);
        double scale = Math.min(1.0, Math.min((double) mw / sw, (double) mh / sh));
        return new int[]{
                Math.max(2, (int) Math.round(sw * scale)),
                Math.max(2, (int) Math.round(sh * scale))
        };
    }

    /** Called by LiveNavigationHost whenever its primary VirtualDisplay is ready or resized. */
    public static void bindPrimary(VirtualDisplay display, Surface surface, int width, int height) {
        synchronized (LOCK) {
            activeDisplay = display;
            primarySurface = surface;
            sourceWidth = Math.max(1, width);
            sourceHeight = Math.max(1, height);
            if (!SECONDARIES.isEmpty()) {
                startMirrorLocked();
            }
        }
    }

    /** Called by LiveNavigationHost when its VirtualDisplay is released/rebuilt. */
    public static void unbindPrimary(VirtualDisplay display) {
        synchronized (LOCK) {
            if (activeDisplay != display) return;
            activeDisplay = null;
            primarySurface = null;
            stopMirrorLocked(false);
        }
    }

    /** Attaches a secondary display (e.g. UNI特色屏) to the live desktop map texture. */
    public static Map<String, Object> attachSecondary(
            Object owner, TextureRegistry registry, int maxWidth, int maxHeight) {
        if (owner == null || registry == null) return null;
        synchronized (LOCK) {
            if (activeDisplay == null || primarySurface == null) return null;
            detachSecondaryLocked(owner);
            int[] dims = fitBounds(sourceWidth, sourceHeight, maxWidth, maxHeight);
            TextureRegistry.SurfaceTextureEntry entry = registry.createSurfaceTexture();
            entry.surfaceTexture().setDefaultBufferSize(dims[0], dims[1]);
            Surface surface = new Surface(entry.surfaceTexture());
            Secondary sec = new Secondary(owner, entry, surface, dims[0], dims[1]);
            SECONDARIES.put(owner, sec);
            secondarySnapshot = SECONDARIES.values().toArray(new Secondary[0]);
            if (!startMirrorLocked()) {
                SECONDARIES.remove(owner);
                secondarySnapshot = SECONDARIES.values().toArray(new Secondary[0]);
                try { surface.release(); } catch (RuntimeException ignored) {}
                try { entry.release(); } catch (RuntimeException ignored) {}
                return null;
            }
            Map<String, Object> out = new HashMap<>(4);
            out.put("id", entry.id());
            out.put("width", dims[0]);
            out.put("height", dims[1]);
            return out;
        }
    }

    public static void detachSecondary(Object owner) {
        if (owner == null) return;
        synchronized (LOCK) {
            detachSecondaryLocked(owner);
            if (SECONDARIES.isEmpty()) {
                stopMirrorLocked(true);
            }
        }
    }

    public static Map<String, Object> diagnostics() {
        synchronized (LOCK) {
            Map<String, Object> out = new HashMap<>();
            out.put("primaryBound", activeDisplay != null && primarySurface != null);
            out.put("secondaries", SECONDARIES.size());
            out.put("mirrorActive", glHandler != null);
            return out;
        }
    }

    private static void releaseEntryOnMain(Surface surface, TextureRegistry.SurfaceTextureEntry entry) {
        Looper mainLooper = Looper.getMainLooper();
        Runnable task = () -> {
            try { surface.release(); } catch (RuntimeException ignored) {}
            try { entry.release(); } catch (RuntimeException ignored) {}
        };
        if (mainLooper != null && Looper.myLooper() != mainLooper) {
            new Handler(mainLooper).post(task);
        } else {
            task.run();
        }
    }

    private static void detachSecondaryLocked(Object owner) {
        Secondary sec = SECONDARIES.remove(owner);
        if (sec == null) return;
        secondarySnapshot = SECONDARIES.values().toArray(new Secondary[0]);
        final Handler h = glHandler;
        if (h != null) {
            h.post(() -> {
                if (eglDisplay != EGL14.EGL_NO_DISPLAY && sec.eglSurface != EGL14.EGL_NO_SURFACE) {
                    try {
                        EGL14.eglMakeCurrent(eglDisplay, pbufferSurface, pbufferSurface, eglContext);
                        EGL14.eglDestroySurface(eglDisplay, sec.eglSurface);
                    } catch (Throwable ignored) {}
                }
                sec.eglSurface = EGL14.EGL_NO_SURFACE;
                releaseEntryOnMain(sec.surface, sec.entry);
            });
        } else {
            releaseEntryOnMain(sec.surface, sec.entry);
        }
    }

    private static boolean startMirrorLocked() {
        if (activeDisplay == null || primarySurface == null) return false;
        if (posBuf == null) {
            posBuf = ByteBuffer.allocateDirect(QUAD_POS.length * 4).order(ByteOrder.nativeOrder()).asFloatBuffer();
            posBuf.put(QUAD_POS).position(0);
            texBuf = ByteBuffer.allocateDirect(QUAD_TEX.length * 4).order(ByteOrder.nativeOrder()).asFloatBuffer();
            texBuf.put(QUAD_TEX).position(0);
        }
        if (glThread == null || !glThread.isAlive()) {
            glThread = new HandlerThread("UniNavMirrorGL");
            glThread.start();
            glHandler = new Handler(glThread.getLooper());
        }
        final VirtualDisplay display = activeDisplay;
        final Surface prim = primarySurface;
        final int w = sourceWidth;
        final int h = sourceHeight;
        final List<Secondary> secs = new ArrayList<>(SECONDARIES.values());
        glHandler.post(() -> {
            if (!initEglLocked(w, h)) return;
            try {
                if (primaryEglSurface != EGL14.EGL_NO_SURFACE) {
                    EGL14.eglDestroySurface(eglDisplay, primaryEglSurface);
                    primaryEglSurface = EGL14.EGL_NO_SURFACE;
                }
                primaryEglSurface = EGL14.eglCreateWindowSurface(
                        eglDisplay, eglConfig, prim, new int[]{EGL14.EGL_NONE}, 0);
                if (primaryEglSurface != EGL14.EGL_NO_SURFACE
                        && EGL14.eglMakeCurrent(eglDisplay, primaryEglSurface, primaryEglSurface, eglContext)) {
                    EGL14.eglSwapInterval(eglDisplay, 0);
                }
                for (Secondary s : secs) {
                    if (s.eglSurface == EGL14.EGL_NO_SURFACE) {
                        s.eglSurface = EGL14.eglCreateWindowSurface(
                                eglDisplay, eglConfig, s.surface, new int[]{EGL14.EGL_NONE}, 0);
                        if (s.eglSurface != EGL14.EGL_NO_SURFACE
                                && EGL14.eglMakeCurrent(eglDisplay, s.eglSurface, s.eglSurface, eglContext)) {
                            EGL14.eglSwapInterval(eglDisplay, 0);
                        }
                    }
                }
                lastSecondaryBlitNs = 0L;
                display.setSurface(inputSurface);
                UniLog.i(LogTags.NAV, "共享导航纹理镜像已启动", "width", w, "height", h, "secondaries", secs.size());
            } catch (Throwable error) {
                UniLog.w(LogTags.NAV, "共享导航纹理镜像启动失败，回退直连", error);
                try { display.setSurface(prim); } catch (Throwable ignored) {}
            }
        });
        return true;
    }

    private static void stopMirrorLocked(boolean restorePrimary) {
        if (restorePrimary && activeDisplay != null && primarySurface != null) {
            try { activeDisplay.setSurface(primarySurface); } catch (Throwable ignored) {}
        }
        final Handler h = glHandler;
        final HandlerThread t = glThread;
        glHandler = null;
        glThread = null;
        if (h != null) {
            h.post(() -> {
                releaseGlLocked();
                if (t != null) t.quitSafely();
            });
        }
    }

    private static boolean initEglLocked(int w, int h) {
        if (eglDisplay != EGL14.EGL_NO_DISPLAY && inputTexture != null) {
            inputTexture.setDefaultBufferSize(w, h);
            return true;
        }
        try {
            eglDisplay = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY);
            if (eglDisplay == EGL14.EGL_NO_DISPLAY) return false;
            int[] ver = new int[2];
            if (!EGL14.eglInitialize(eglDisplay, ver, 0, ver, 1)) return false;
            int[] attribs = {
                    EGL14.EGL_RED_SIZE, 8,
                    EGL14.EGL_GREEN_SIZE, 8,
                    EGL14.EGL_BLUE_SIZE, 8,
                    EGL14.EGL_ALPHA_SIZE, 8,
                    EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT,
                    EGL14.EGL_NONE
            };
            EGLConfig[] cfgs = new EGLConfig[1];
            int[] num = new int[1];
            if (!EGL14.eglChooseConfig(eglDisplay, attribs, 0, cfgs, 0, 1, num, 0) || num[0] < 1) {
                return false;
            }
            eglConfig = cfgs[0];
            eglContext = EGL14.eglCreateContext(eglDisplay, eglConfig, EGL14.EGL_NO_CONTEXT,
                    new int[]{EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE}, 0);
            if (eglContext == EGL14.EGL_NO_CONTEXT) return false;
            pbufferSurface = EGL14.eglCreatePbufferSurface(eglDisplay, eglConfig,
                    new int[]{EGL14.EGL_WIDTH, 1, EGL14.EGL_HEIGHT, 1, EGL14.EGL_NONE}, 0);
            if (!EGL14.eglMakeCurrent(eglDisplay, pbufferSurface, pbufferSurface, eglContext)) return false;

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
            inputTexture.setDefaultBufferSize(w, h);
            inputTexture.setOnFrameAvailableListener(st -> onFrameLocked(), glHandler);
            inputSurface = new Surface(inputTexture);
            return true;
        } catch (Throwable error) {
            UniLog.w(LogTags.NAV, "共享导航 GL 初始化失败", error);
            releaseGlLocked();
            return false;
        }
    }

    private static void onFrameLocked() {
        if (inputTexture == null || eglDisplay == EGL14.EGL_NO_DISPLAY) return;
        try {
            // Bind primary surface directly (avoids an extra pbuffer eglMakeCurrent stall
            // per frame on Adreno 530) and always deliver desktop frames at full rate.
            EGLSurface updateTarget = primaryEglSurface != EGL14.EGL_NO_SURFACE
                    ? primaryEglSurface : pbufferSurface;
            if (!EGL14.eglMakeCurrent(eglDisplay, updateTarget, updateTarget, eglContext)) return;
            inputTexture.updateTexImage();
            inputTexture.getTransformMatrix(ST_MATRIX);
            if (primaryEglSurface != EGL14.EGL_NO_SURFACE) {
                drawBoundLocked(primaryEglSurface, sourceWidth, sourceHeight);
            }
            long nowNs = System.nanoTime();
            if (lastSecondaryBlitNs != 0L && (nowNs - lastSecondaryBlitNs) < SECONDARY_BLIT_INTERVAL_NS) {
                return;
            }
            Secondary[] secs = secondarySnapshot;
            if (secs.length == 0) return;
            lastSecondaryBlitNs = nowNs;
            for (Secondary s : secs) {
                if (s.eglSurface != EGL14.EGL_NO_SURFACE) {
                    if (EGL14.eglMakeCurrent(eglDisplay, s.eglSurface, s.eglSurface, eglContext)) {
                        drawBoundLocked(s.eglSurface, s.width, s.height);
                    }
                }
            }
        } catch (Throwable ignored) {
        }
    }

    private static void drawBoundLocked(EGLSurface target, int w, int h) {
        GLES20.glViewport(0, 0, w, h);
        GLES20.glUseProgram(program);
        GLES20.glActiveTexture(GLES20.GL_TEXTURE0);
        GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, oesTexId);
        GLES20.glUniformMatrix4fv(uTexMatrixLoc, 1, false, ST_MATRIX, 0);
        posBuf.position(0);
        GLES20.glVertexAttribPointer(aPosLoc, 2, GLES20.GL_FLOAT, false, 0, posBuf);
        GLES20.glEnableVertexAttribArray(aPosLoc);
        texBuf.position(0);
        GLES20.glVertexAttribPointer(aTexLoc, 2, GLES20.GL_FLOAT, false, 0, texBuf);
        GLES20.glEnableVertexAttribArray(aTexLoc);
        GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4);
        EGL14.eglSwapBuffers(eglDisplay, target);
    }

    private static void releaseGlLocked() {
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
                if (oesTexId != 0) { GLES20.glDeleteTextures(1, new int[]{oesTexId}, 0); oesTexId = 0; }
                if (program != 0) { GLES20.glDeleteProgram(program); program = 0; }
                EGL14.eglMakeCurrent(eglDisplay, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT);
                if (primaryEglSurface != EGL14.EGL_NO_SURFACE) EGL14.eglDestroySurface(eglDisplay, primaryEglSurface);
                if (pbufferSurface != EGL14.EGL_NO_SURFACE) EGL14.eglDestroySurface(eglDisplay, pbufferSurface);
                if (eglContext != EGL14.EGL_NO_CONTEXT) EGL14.eglDestroyContext(eglDisplay, eglContext);
                EGL14.eglTerminate(eglDisplay);
            } catch (Throwable ignored) {}
        }
        primaryEglSurface = EGL14.EGL_NO_SURFACE;
        pbufferSurface = EGL14.EGL_NO_SURFACE;
        eglContext = EGL14.EGL_NO_CONTEXT;
        eglDisplay = EGL14.EGL_NO_DISPLAY;
    }

    private static int buildProgram(String vs, String fs) {
        int v = compile(GLES20.GL_VERTEX_SHADER, vs);
        int f = compile(GLES20.GL_FRAGMENT_SHADER, fs);
        if (v == 0 || f == 0) return 0;
        int p = GLES20.glCreateProgram();
        GLES20.glAttachShader(p, v);
        GLES20.glAttachShader(p, f);
        GLES20.glLinkProgram(p);
        int[] ok = new int[1];
        GLES20.glGetProgramiv(p, GLES20.GL_LINK_STATUS, ok, 0);
        GLES20.glDeleteShader(v);
        GLES20.glDeleteShader(f);
        if (ok[0] == 0) { GLES20.glDeleteProgram(p); return 0; }
        return p;
    }

    private static int compile(int type, String src) {
        int s = GLES20.glCreateShader(type);
        GLES20.glShaderSource(s, src);
        GLES20.glCompileShader(s);
        int[] ok = new int[1];
        GLES20.glGetShaderiv(s, GLES20.GL_COMPILE_STATUS, ok, 0);
        if (ok[0] == 0) { GLES20.glDeleteShader(s); return 0; }
        return s;
    }
}
