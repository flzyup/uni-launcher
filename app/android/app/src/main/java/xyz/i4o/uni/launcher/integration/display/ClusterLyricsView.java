package xyz.i4o.uni.launcher.integration.display;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.PorterDuff;
import android.graphics.PorterDuffXfermode;
import android.graphics.RectF;
import android.graphics.Shader;
import android.graphics.Typeface;
import android.os.Build;
import android.text.Layout;
import android.text.StaticLayout;
import android.text.TextPaint;
import android.view.View;

import xyz.i4o.uni.launcher.UniCopy;
import xyz.i4o.uni.launcher.integration.lyrics.LyricCast;
import xyz.i4o.uni.launcher.integration.lyrics.LyricTimeline;

/**
 * Pure-lyrics wave overlay view painted on the instrument cluster display.
 *
 * <p>Implements the finalized cluster design:
 * <ul>
 *   <li>NO cover, title, artist or progress bar — 100% width dedicated to centered lyrics;</li>
 *   <li>desktop-matched translucent glass card via {@link ClusterThemePalette} with synced corner
 *       radius (or completely frameless when {@link #STYLE_PLAIN});</li>
 *   <li>strong ~2.27x visual hierarchy: active line at {@code scale = 1.0}, prev/next rows shrunk
 *       smoothly via {@code canvas.scale()} to {@code 0.44x} (zero fontSize jitter);</li>
 *   <li>balanced automatic line wrapping via {@link StaticLayout} — NEVER truncates with ellipsis;</li>
 *   <li>sequential multi-line soft karaoke sweep matching {@code SoftKaraokeLine._wrappedLine}
 *       (-0.35 / +0.65 soft edge, neutral cool-white unsung glyphs at 0.42 alpha);</li>
 *   <li>neutral cool-white distance-faded secondary rows (no muddy accent tint mixing);</li>
 *   <li>dual-layer subtle active glow softened automatically in night anti-glare mode;</li>
 *   <li>20% top &amp; bottom vertical fade mask matching {@code card_content_music.dart}'s
 *       {@code ShaderMask(BlendMode.dstIn)}.</li>
 * </ul>
 */
public final class ClusterLyricsView extends View {
    /** Legacy style constants retained for source compatibility. */
    public static final int STYLE_PLAIN = 0;
    public static final int STYLE_PILL = 1;
    public static final int STYLE_GLOW = 2;

    private static final float EDGE_FEATHER = 0.36f;
    private static final long TRANSITION_MS = 380L;
    private static final float IDLE_SCALE = ClusterPanelGeometry.LYRIC_IDLE_SCALE;
    private static final float LINE_HEIGHT_MULT = ClusterPanelGeometry.LYRIC_WRAP_LINE_HEIGHT;
    private static final int NEUTRAL_RGB = 0x00F4F7FA;
    private static final int UNSUNG_ALPHA = 0x6B; // ~0.42 alpha matching desktop

    private final TextPaint textPaint = new TextPaint(Paint.ANTI_ALIAS_FLAG);
    private final TextPaint accentPaint = new TextPaint(Paint.ANTI_ALIAS_FLAG);
    private final TextPaint glowPaint = new TextPaint(Paint.ANTI_ALIAS_FLAG);
    private final Paint fillPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint strokePaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint dotPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint maskPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final PorterDuffXfermode dstIn = new PorterDuffXfermode(PorterDuff.Mode.DST_IN);
    private final RectF cardRect = new RectF();

    private ClusterThemePalette.Theme theme =
            ClusterThemePalette.resolve(ClusterThemePalette.SKIN_NOCTURNE, "mint", "",
                    ClusterThemePalette.DEFAULT_RADIUS);
    private float density = 1f;
    private LyricCast.State state = LyricCast.State.EMPTY;
    private long nowMs;
    private float textSizePx = 38f;
    private int rows = ClusterPanelGeometry.DEFAULT_ROWS;
    private int accent = ClusterThemePalette.DEFAULT_ACCENT;
    private int style = STYLE_PILL;
    private int motion = ClusterPanelGeometry.MOTION_FLOW;
    private boolean frameless;
    private boolean nightDim;
    private boolean navCompact;

    // Continuous wave scroll state (single-axis smooth advance, no wrap jump).
    private long lastLineKey = Long.MIN_VALUE;
    private long transitionStartMs = Long.MIN_VALUE;
    private String prevFrom = "";
    private String activeFrom = "";
    private String nextFrom = "";
    private String lastPrev = "";
    private String lastActive = "";
    private String lastNext = "";

    // Cached wrapped layouts (cleared whenever width or text size changes).
    private int cachedWidth = -1;
    private float cachedTextSize = -1f;
    private String cachedActiveText = "";
    private StaticLayout cachedActiveLayout;
    private String cachedPrevText = "";
    private StaticLayout cachedPrevLayout;
    private String cachedNextText = "";
    private StaticLayout cachedNextLayout;

    // Cached vertical fade mask shader.
    private int maskHeight = -1;
    private Shader maskShader;

    public ClusterLyricsView(Context context) {
        super(context);
        Typeface typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL);
        textPaint.setTypeface(typeface);
        accentPaint.setTypeface(typeface);
        glowPaint.setTypeface(typeface);
        textPaint.setTextAlign(Paint.Align.LEFT);
        accentPaint.setTextAlign(Paint.Align.LEFT);
        glowPaint.setTextAlign(Paint.Align.LEFT);
        maskPaint.setXfermode(dstIn);
        setWillNotDraw(false);
    }

    /** Primary unified configuration matching the approved desktop-parity cluster design. */
    public void configureUnified(ClusterThemePalette.Theme theme, float density,
                                 float textSizePx, int accent, boolean frameless,
                                 int motion, boolean nightDim, boolean navCompact) {
        this.theme = theme != null ? theme : this.theme;
        this.density = density > 0f ? density : 1f;
        float nextSize = Math.max(14f, textSizePx);
        if (Math.abs(nextSize - this.textSizePx) > 0.5f) {
            this.textSizePx = nextSize;
            clearLayoutCache();
        }
        this.accent = accent;
        this.frameless = frameless;
        this.style = frameless ? STYLE_PLAIN : STYLE_PILL;
        this.motion = motion == ClusterPanelGeometry.MOTION_FLOW
                ? ClusterPanelGeometry.MOTION_FLOW
                : ClusterPanelGeometry.MOTION_NONE;
        this.nightDim = nightDim;
        this.navCompact = navCompact;
        if (this.motion == ClusterPanelGeometry.MOTION_NONE) {
            transitionStartMs = Long.MIN_VALUE;
        }
        requestLayout();
        invalidate();
    }

    /** Legacy configuration overload retained for source compatibility. */
    public void configure(float textSizePx, int rows, int accent, int muted, int background,
                          int style, int motion) {
        this.rows = ClusterPanelGeometry.rows(rows);
        boolean plain = style == STYLE_PLAIN || (background >>> 24) == 0;
        configureUnified(theme, density, textSizePx, accent, plain, motion, false, false);
    }

    public void configure(float textSizePx, int rows, int accent, int muted, int background,
                          int style) {
        configure(textSizePx, rows, accent, muted, background, style,
                ClusterPanelGeometry.MOTION_NONE);
    }

    public boolean animates() {
        return motion == ClusterPanelGeometry.MOTION_FLOW;
    }

    public void setState(LyricCast.State next, long nowMs) {
        this.state = next == null ? LyricCast.State.EMPTY : next;
        this.nowMs = nowMs;
    }

    public float rowHeightPx() {
        return textSizePx * LINE_HEIGHT_MULT;
    }

    @Override
    protected void onMeasure(int widthMeasureSpec, int heightMeasureSpec) {
        int width = MeasureSpec.getSize(widthMeasureSpec);
        int height = MeasureSpec.getMode(heightMeasureSpec) == MeasureSpec.EXACTLY
                ? MeasureSpec.getSize(heightMeasureSpec)
                : Math.max(1, Math.round(textSizePx * (navCompact ? 2.55f : 3.25f)));
        setMeasuredDimension(Math.max(1, width), Math.max(1, height));
    }

    @Override
    protected void onDraw(Canvas canvas) {
        int width = getWidth();
        int height = getHeight();
        if (width <= 0 || height <= 0) return;

        // 1. Desktop-matched translucent glass plate (or pure transparent if frameless)
        cardRect.set(0f, 0f, width, height);
        if (!frameless) {
            float radius = theme.radiusPx(density);
            ClusterThemePalette.drawGlassCard(canvas, cardRect, radius, theme,
                    accent, nightDim, fillPaint, strokePaint);
        }

        // 2. Dynamic hero font size sized generously inside the compact strip
        float heroSize = computeHeroSize(height);
        float padX = Math.max(14f, Math.min(width * 0.045f, 26f * density));
        int contentWidth = Math.max(16, Math.round(width - padX * 2f));
        if (contentWidth != cachedWidth || Math.abs(heroSize - cachedTextSize) > 0.5f) {
            cachedWidth = contentWidth;
            cachedTextSize = heroSize;
            clearLayoutCache();
        }
        textPaint.setTextSize(heroSize);
        accentPaint.setTextSize(heroSize);
        glowPaint.setTextSize(heroSize);

        // Apply night anti-glare overall alpha on text stage only
        int layerCount = canvas.saveLayer(0f, 0f, width, height, null);
        try {
            LyricCast.State snapshot = state;
            if (!snapshot.hasTimeline()) {
                lastLineKey = Long.MIN_VALUE;
                transitionStartMs = Long.MIN_VALUE;
                String reason;
                if (snapshot.title.isEmpty()) reason = UniCopy.t(getContext(), "等待播放");
                else if (snapshot.playing) reason = UniCopy.t(getContext(), "正在获取歌词");
                else reason = UniCopy.t(getContext(), "当前音源未提供歌词");
                drawCenteredLine(canvas, reason, contentWidth, width / 2f, height / 2f,
                        0.76f, 0.56f, null, false, heroSize);
            } else {
                drawLyricStage(canvas, snapshot, width, height, contentWidth, heroSize);
            }

            // 3. Music-card identical vertical fade mask (20% top & 20% bottom via DST_IN)
            drawVerticalFadeMask(canvas, width, height);
        } finally {
            canvas.restoreToCount(layerCount);
        }
    }

    private void drawLyricStage(Canvas canvas, LyricCast.State snapshot,
                                int width, int height, int contentWidth, float heroSize) {
        LyricTimeline.Cursor cursor = snapshot.cursorAt(nowMs);
        boolean effects = motion == ClusterPanelGeometry.MOTION_FLOW;
        long key = lineKey(cursor);
        float centerX = width / 2f;
        float centerY = height / 2f;

        if (cursor.interlude) {
            String prev = !cursor.previous.isEmpty() ? cursor.previous : cursor.text;
            String next = cursor.next;
            float idleH = heroSize * IDLE_SCALE * LINE_HEIGHT_MULT;
            float gap = Math.max(idleH * 1.45f, height * 0.28f);
            if (prev != null && !prev.isEmpty()) {
                drawCenteredLine(canvas, prev, contentWidth, centerX, centerY - gap,
                        IDLE_SCALE, 0.36f, null, false, heroSize);
            }
            drawInterludeDots(canvas, centerX, centerY, heroSize);
            if (next != null && !next.isEmpty()) {
                drawCenteredLine(canvas, next, contentWidth, centerX, centerY + gap,
                        IDLE_SCALE, 0.40f, null, false, heroSize);
            }
            return;
        }

        String prev = cursor.previous == null ? "" : cursor.previous;
        String active = cursor.text == null ? "" : cursor.text;
        String next = cursor.next != null && !cursor.next.isEmpty()
                ? cursor.next
                : (cursor.translation == null ? "" : cursor.translation);

        if (key != lastLineKey) {
            if (effects && lastLineKey != Long.MIN_VALUE) {
                transitionStartMs = nowMs;
                prevFrom = lastPrev;
                activeFrom = lastActive;
                nextFrom = lastNext;
            }
            lastLineKey = key;
        }
        lastPrev = prev;
        lastActive = active;
        lastNext = next;

        float eased = 1f;
        if (effects && transitionStartMs != Long.MIN_VALUE) {
            float progress = Math.max(0f, Math.min(1f, (nowMs - transitionStartMs) / (float) TRANSITION_MS));
            eased = easeInOutCubic(progress);
            if (progress >= 1f) transitionStartMs = Long.MIN_VALUE;
        }

        StaticLayout activeLayout = activeLayout(active, contentWidth);
        float activeH = Math.max(heroSize * LINE_HEIGHT_MULT, activeLayout.getHeight());
        float idleH = heroSize * IDLE_SCALE * LINE_HEIGHT_MULT;
        float breathing = navCompact ? 5f * density : 7f * density;
        float gap = (activeH + idleH) * 0.52f + breathing;

        if (eased < 1f) {
            // Smooth wave transition matching LyricsView._miniWindow:
            // Outgoing active line shrinks from 1.0 -> 0.44 and glides upward into prev slot;
            // incoming line rises from next slot while swelling from 0.44 -> 1.0!
            float outScale = IDLE_SCALE + (1f - IDLE_SCALE) * waveFactor(eased);
            float outY = centerY - eased * gap;
            float outAlpha = 0.85f * (1f - eased) + 0.40f * eased;
            if (!activeFrom.isEmpty()) {
                drawCenteredLine(canvas, activeFrom, contentWidth, centerX, outY,
                        outScale, outAlpha, null, false, heroSize);
            }

            float inDist = 1f - eased;
            float inScale = IDLE_SCALE + (1f - IDLE_SCALE) * waveFactor(inDist);
            float inY = centerY + inDist * gap;
            float inEmphasis = Math.max(0f, 1f - inDist);
            drawActiveWrapped(canvas, activeLayout, active, centerX, inY, inScale,
                    inEmphasis, effects && cursor.wordTimed ? cursor : null, heroSize);

            if (!next.isEmpty()) {
                float nextY = centerY + gap + inDist * (idleH + breathing);
                drawCenteredLine(canvas, next, contentWidth, centerX, nextY,
                        IDLE_SCALE, 0.42f * eased, null, false, heroSize);
            }
            if (!prevFrom.isEmpty()) {
                float oldPrevY = centerY - gap - eased * (idleH + breathing);
                drawCenteredLine(canvas, prevFrom, contentWidth, centerX, oldPrevY,
                        IDLE_SCALE, 0.36f * (1f - eased), null, false, heroSize);
            }
            return;
        }

        // Steady state: prev (shrunk, neutral cool-white) / active (hero, auto-wrapped, sweep) / next (shrunk)
        if (!prev.isEmpty()) {
            drawStaticScaled(canvas, prevLayout(prev, contentWidth), centerX, centerY - gap,
                    IDLE_SCALE, 0.40f);
        }
        drawActiveWrapped(canvas, activeLayout, active, centerX, centerY, 1f, 1f,
                effects && cursor.wordTimed ? cursor : null, heroSize);
        if (!next.isEmpty()) {
            drawStaticScaled(canvas, nextLayout(next, contentWidth), centerX, centerY + gap,
                    IDLE_SCALE, 0.42f);
        }
    }

    /** Compute hero text size so the active line pops ~2.27x larger while staying airy inside the compact bar. */
    private float computeHeroSize(int height) {
        float ratio = navCompact ? 0.315f : 0.295f;
        float byHeight = height * ratio;
        float byUser = textSizePx;
        // Let user fontSp preference nudge size subtly while keeping compact card readable.
        float blended = byHeight * 0.72f + byUser * 0.28f;
        return Math.max(15f * density, Math.min(height * 0.36f, blended));
    }

    /**
     * Draw the active wrapped line with dual-layer soft glow and sequential multi-line soft
     * karaoke wipe matching {@code SoftKaraokeLine._wrappedLine}.
     */
    private void drawActiveWrapped(Canvas canvas, StaticLayout layout, String fullText,
                                   float centerX, float centerY, float scale, float emphasis,
                                   LyricTimeline.Cursor cursor, float heroSize) {
        if (layout == null || fullText.isEmpty()) return;
        float glowMul = nightDim ? 0.65f : 1.0f;
        int dimMul = nightDim ? 228 : 255;
        float lh = layout.getHeight();
        float topY = centerY - lh / 2f;
        float leftX = centerX - layout.getWidth() / 2f;

        canvas.save();
        canvas.translate(centerX, centerY);
        canvas.scale(scale, scale);
        canvas.translate(-centerX, -centerY);

        boolean wordSweep = cursor != null && cursor.wordTimed;
        int baseAlpha = scaleAlpha(wordSweep ? UNSUNG_ALPHA : 255, dimMul);
        int baseColor = wordSweep
                ? (baseAlpha << 24) | NEUTRAL_RGB
                : (baseAlpha << 24) | (accent & 0x00FFFFFF);

        // Draw base text (unsung cool-white 0.42 for word-timed, full accent for plain LRC)
        textPaint.setColor(baseColor);
        if (!wordSweep && emphasis > 0.2f) {
            applyActiveDualGlow(textPaint, heroSize, emphasis * glowMul);
        } else if (frameless) {
            textPaint.setShadowLayer(Math.max(2f, heroSize * 0.14f), 0f, 1.5f, 0xB8000000);
        } else {
            textPaint.clearShadowLayer();
        }
        canvas.save();
        canvas.translate(leftX, topY);
        layout.draw(canvas);
        canvas.restore();
        textPaint.clearShadowLayer();

        if (wordSweep) {
            float sungChars = continuousSungCharPos(cursor, fullText);
            if (sungChars > 0.01f) {
                int lineCount = layout.getLineCount();
                int sungAlpha = scaleAlpha(Math.round(255f * Math.max(0.45f, emphasis)), dimMul);
                int solidAccent = (sungAlpha << 24) | (accent & 0x00FFFFFF);
                int fadeEdge = accent & 0x00FFFFFF;

                for (int line = 0; line < lineCount; line++) {
                    int lStart = layout.getLineStart(line);
                    int lEnd = layout.getLineEnd(line);
                    if (sungChars <= lStart) break;

                    float lLeft = leftX + layout.getLineLeft(line);
                    float lRight = leftX + layout.getLineRight(line);
                    float lTop = topY + layout.getLineTop(line) - 2f;
                    float lBottom = topY + layout.getLineBottom(line) + 2f;
                    float lBaseline = topY + layout.getLineBaseline(line);

                    float lineProgress;
                    if (sungChars >= lEnd) {
                        lineProgress = 1f;
                    } else {
                        int wholeEnd = Math.min(lEnd, Math.max(lStart, (int) Math.floor(sungChars)));
                        float frac = sungChars - wholeEnd;
                        String donePart = fullText.substring(lStart, wholeEnd);
                        float doneW = textPaint.measureText(donePart);
                        float charW = 0f;
                        if (wholeEnd < lEnd) {
                            charW = textPaint.measureText(fullText.substring(wholeEnd, Math.min(lEnd, wholeEnd + 1)));
                        }
                        float lw = Math.max(1f, lRight - lLeft);
                        lineProgress = Math.max(0f, Math.min(1f, (doneW + charW * frac) / lw));
                    }

                    String lineStr = fullText.substring(lStart, lEnd);
                    float lw = Math.max(1f, lRight - lLeft);
                    float wipeX = lLeft + lw * lineProgress;

                    if (lineProgress >= 0.999f) {
                        accentPaint.setShader(null);
                        accentPaint.setColor(solidAccent);
                        applyActiveDualGlow(accentPaint, heroSize, emphasis * glowMul);
                        canvas.drawText(lineStr, lLeft, lBaseline, accentPaint);
                    } else {
                        float feather = Math.max(8f, heroSize * EDGE_FEATHER);
                        float s0 = Math.max(lLeft, wipeX - feather * 0.35f);
                        float s1 = Math.min(lRight + feather * 0.4f, wipeX + feather * 0.65f);
                        if (s1 <= s0 + 1f) s1 = s0 + 1f;
                        accentPaint.setColor(solidAccent);
                        accentPaint.setShader(new LinearGradient(
                                s0, 0f, s1, 0f, solidAccent, fadeEdge, Shader.TileMode.CLAMP));
                        applyActiveDualGlow(accentPaint, heroSize, emphasis * glowMul);
                        canvas.save();
                        canvas.clipRect(lLeft - 2f, lTop, s1, lBottom);
                        canvas.drawText(lineStr, lLeft, lBaseline, accentPaint);
                        canvas.restore();
                        accentPaint.setShader(null);
                    }
                    accentPaint.clearShadowLayer();
                }
            }
        }
        canvas.restore();
    }

    /** Dual-layer subtle glow approximating desktop's accent@0.38 r=22 + accent@0.14 r=5. */
    private void applyActiveDualGlow(TextPaint paint, float heroSize, float strength) {
        if (strength <= 0.05f) {
            paint.clearShadowLayer();
            return;
        }
        int alpha = Math.max(0, Math.min(255, Math.round(255f * 0.38f * strength)));
        float radius = Math.max(3f, heroSize * 0.48f);
        paint.setShadowLayer(radius, 0f, 0f, (alpha << 24) | (accent & 0x00FFFFFF));
    }

    private void drawStaticScaled(Canvas canvas, StaticLayout layout, float centerX, float centerY,
                                  float scale, float alpha01) {
        if (layout == null) return;
        int dimMul = nightDim ? 226 : 255;
        int a = scaleAlpha(Math.round(255f * Math.max(0f, Math.min(1f, alpha01))), dimMul);
        textPaint.clearShadowLayer();
        textPaint.setColor((a << 24) | NEUTRAL_RGB);
        if (frameless) {
            textPaint.setShadowLayer(2.5f, 0f, 1f, 0x99000000);
        }
        canvas.save();
        canvas.translate(centerX, centerY);
        canvas.scale(scale, scale);
        canvas.translate(-layout.getWidth() / 2f, -layout.getHeight() / 2f);
        layout.draw(canvas);
        canvas.restore();
        textPaint.clearShadowLayer();
    }

    private void drawCenteredLine(Canvas canvas, String text, int maxWidth, float centerX, float centerY,
                                  float scale, float alpha01, LyricTimeline.Cursor cursor,
                                  boolean unused, float heroSize) {
        if (text == null || text.isEmpty()) return;
        StaticLayout layout = buildBalancedLayout(text, maxWidth, 2);
        drawStaticScaled(canvas, layout, centerX, centerY, scale, alpha01);
    }

    private void drawInterludeDots(Canvas canvas, float centerX, float centerY, float heroSize) {
        float radius = Math.max(3f, heroSize * 0.12f);
        float gap = radius * 3.8f;
        float startX = centerX - gap;
        double phase = (nowMs % 1400L) / 1400.0;
        int rgb = accent & 0x00FFFFFF;
        for (int i = 0; i < 3; i++) {
            double offset = (phase + i * 0.18) % 1.0;
            float pulse = (float) (0.40 + 0.60 * Math.abs(Math.sin(offset * Math.PI)));
            dotPaint.setColor((Math.round(90 + 165 * pulse) << 24) | rgb);
            canvas.drawCircle(startX + gap * i, centerY, radius * (0.78f + 0.32f * pulse), dotPaint);
        }
    }

    /** Exact DST_IN vertical fade mask matching {@code card_content_music.dart:544-559}. */
    private void drawVerticalFadeMask(Canvas canvas, int width, int height) {
        if (height <= 0) return;
        if (maskShader == null || maskHeight != height) {
            maskHeight = height;
            float edge = Math.min(ClusterPanelGeometry.LYRIC_FADE_EDGE_MAX,
                    Math.max(0.14f, (20f * density) / height));
            maskShader = new LinearGradient(
                    0f, 0f, 0f, height,
                    new int[]{0x00FFFFFF, 0xFFFFFFFF, 0xFFFFFFFF, 0x00FFFFFF},
                    new float[]{0f, edge, 1f - edge, 1f},
                    Shader.TileMode.CLAMP);
            maskPaint.setShader(maskShader);
        }
        canvas.drawRect(0f, 0f, width, height, maskPaint);
    }

    // ---- balanced multi-line auto-wrap (ZERO ellipsis) ----

    private StaticLayout activeLayout(String text, int width) {
        if (cachedActiveLayout != null && text.equals(cachedActiveText)) return cachedActiveLayout;
        cachedActiveText = text;
        cachedActiveLayout = buildBalancedLayout(text, width, 2);
        return cachedActiveLayout;
    }

    private StaticLayout prevLayout(String text, int width) {
        if (cachedPrevLayout != null && text.equals(cachedPrevText)) return cachedPrevLayout;
        cachedPrevText = text;
        // Scale width up inversely so shrunk 0.44x lines span full card cleanly on 1 line when possible.
        cachedPrevLayout = buildBalancedLayout(text, Math.round(width / IDLE_SCALE), 2);
        return cachedPrevLayout;
    }

    private StaticLayout nextLayout(String text, int width) {
        if (cachedNextLayout != null && text.equals(cachedNextText)) return cachedNextLayout;
        cachedNextText = text;
        cachedNextLayout = buildBalancedLayout(text, Math.round(width / IDLE_SCALE), 2);
        return cachedNextLayout;
    }

    @SuppressWarnings("deprecation")
    private StaticLayout buildBalancedLayout(String text, int maxWidth, int maxLines) {
        int safeWidth = Math.max(16, maxWidth);
        float fullW = textPaint.measureText(text);
        int targetWidth = safeWidth;
        if (fullW > safeWidth && maxLines >= 2) {
            // Mirror LyricsView._miniWindow balanced two-line wrap width.
            float balanced = fullW / 2f + textPaint.getTextSize() * 0.85f + 4f;
            float minBalanced = Math.min(safeWidth, textPaint.getTextSize() * 4.5f);
            targetWidth = Math.round(Math.max(minBalanced, Math.min(safeWidth, balanced)));
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            return StaticLayout.Builder.obtain(text, 0, text.length(), textPaint, targetWidth)
                    .setAlignment(Layout.Alignment.ALIGN_CENTER)
                    .setLineSpacing(0f, LINE_HEIGHT_MULT)
                    .setIncludePad(false)
                    .setMaxLines(maxLines)
                    .build();
        }
        return new StaticLayout(text, textPaint, targetWidth,
                Layout.Alignment.ALIGN_CENTER, LINE_HEIGHT_MULT, 0f, false);
    }

    private void clearLayoutCache() {
        cachedActiveLayout = null;
        cachedPrevLayout = null;
        cachedNextLayout = null;
        cachedActiveText = "";
        cachedPrevText = "";
        cachedNextText = "";
    }

    private static float continuousSungCharPos(LyricTimeline.Cursor cursor, String fullText) {
        String completed = cursor.completed == null ? "" : cursor.completed;
        String word = cursor.currentWord == null ? "" : cursor.currentWord;
        float progress = cursor.trailingWord
                ? 1f
                : Math.max(0f, Math.min(1f, cursor.wordProgressPermille / 1000f));
        float pos = completed.length() + word.length() * progress;
        return Math.max(0f, Math.min(fullText.length(), pos));
    }

    private static long lineKey(LyricTimeline.Cursor cursor) {
        if (cursor == null) return Long.MIN_VALUE;
        long key = cursor.lineStartMs * 31L + (cursor.text == null ? 0 : cursor.text.hashCode());
        return cursor.interlude ? key * 17L - 1L : key;
    }

    private static float easeInOutCubic(float p) {
        float x = Math.max(0f, Math.min(1f, p));
        return x < 0.5f ? 4f * x * x * x : 1f - (float) Math.pow(-2f * x + 2f, 3) / 2f;
    }

    private static float waveFactor(float d) {
        if (d <= 1f) return 1f - 0.82f * d;
        if (d >= 2.2f) return 0f;
        float t = (d - 1f) / 1.2f;
        return 0.18f * (1f + (float) Math.cos(Math.PI * t)) / 2f;
    }

    private static int scaleAlpha(int base, int mul255) {
        return Math.max(0, Math.min(255, (base * mul255) / 255));
    }

    public String describe() {
        LyricCast.State snapshot = state;
        return "px=" + Math.round(textSizePx)
                + " track=" + snapshot.title + " hasTimeline=" + snapshot.hasTimeline();
    }
}
