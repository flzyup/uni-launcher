package xyz.i4o.uni.launcher.integration.display;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RectF;
import android.graphics.Typeface;
import android.os.SystemClock;
import android.view.View;

import org.json.JSONArray;
import org.json.JSONObject;

import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * Top-centered, enlarged traffic-light countdown pill for the instrument cluster.
 *
 * <p>Deliberately carries NO clock, date or weather — only directional arrow badges and tabular
 * countdown numerals inside the same desktop-matched translucent glass card and synced corner
 * radius as the bottom pure-lyrics panel. When no live signal is present, the service hides this
 * window completely so the cluster top stays 100% open.
 */
public final class ClusterTrafficLightView extends View {
    private static final int COLOR_RED = 0xFFFF6B6B;
    private static final int COLOR_GREEN = 0xFF3BE29A;
    private static final int COLOR_AMBER = 0xFFFFBD59;
    private static final int COLOR_MINT_GLOW = 0xFF3BE2C0;

    private static final class Signal {
        final String direction;
        final String lamp;
        final int seconds; // -1 if unknown

        Signal(String direction, String lamp, int seconds) {
            this.direction = direction;
            this.lamp = lamp;
            this.seconds = seconds;
        }
    }

    private final Paint fillPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint strokePaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint badgePaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint arrowPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint numPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint divPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Path arrowPath = new Path();
    private final RectF cardRect = new RectF();

    private ClusterThemePalette.Theme theme =
            ClusterThemePalette.resolve(ClusterThemePalette.SKIN_NOCTURNE, "mint", "",
                    ClusterThemePalette.DEFAULT_RADIUS);
    private float density = 1f;
    private float scaleFactor = 1f;
    private boolean frameless;
    private boolean nightDim;

    private List<Signal> signals = Collections.emptyList();
    private long sampleElapsedMs;

    public ClusterTrafficLightView(Context context) {
        super(context);
        numPaint.setTypeface(Typeface.create("sans-serif-medium", Typeface.BOLD));
        numPaint.setFontFeatureSettings("tnum");
        numPaint.setTextAlign(Paint.Align.LEFT);

        arrowPaint.setStyle(Paint.Style.STROKE);
        arrowPaint.setStrokeCap(Paint.Cap.ROUND);
        arrowPaint.setStrokeJoin(Paint.Join.ROUND);

        divPaint.setColor(0x29FFFFFF);
        divPaint.setStrokeWidth(1.2f);
        setWillNotDraw(false);
    }

    public void configure(ClusterThemePalette.Theme theme, float density,
                          String sizePreset, boolean frameless, boolean nightDim) {
        this.theme = theme != null ? theme : this.theme;
        this.density = density > 0f ? density : 1f;
        this.scaleFactor = ClusterPanelGeometry.trafficScaleFactor(sizePreset);
        this.frameless = frameless;
        this.nightDim = nightDim;
        updateMetrics();
        requestLayout();
        invalidate();
    }

    /**
     * Ingest the raw JSON snapshot from {@code AmapTrafficLightAdapter.snapshot()}.
     *
     * @return true if the visible light list changed or became empty/non-empty
     */
    public boolean updateSnapshot(JSONObject snapshot) {
        List<Signal> next = parseSignals(snapshot);
        long ageMs = snapshot == null ? 0L : Math.max(0L, snapshot.optLong("ageMs", 0L));
        sampleElapsedMs = SystemClock.elapsedRealtime() - ageMs;
        boolean changed = !sameSignals(signals, next);
        signals = next;
        if (changed) {
            requestLayout();
        }
        invalidate();
        return changed;
    }

    public boolean hasVisibleLights() {
        return !signals.isEmpty();
    }

    public int lightCount() {
        return signals.size();
    }

    /** Compute desired pill pixel size for WindowManager layout params. */
    public int[] desiredSize() {
        int count = Math.max(1, signals.size());
        float s = density * scaleFactor;
        float padX = 20f * s;
        float padY = 9f * s;
        float badge = 28f * s;
        float numSize = 29f * s;
        float itemGap = 7f * s;
        float sepGap = 18f * s;
        numPaint.setTextSize(numSize);
        float numW = numPaint.measureText("88");
        float itemW = badge + itemGap + numW;
        int w = Math.round(padX * 2f + itemW * count + sepGap * (count - 1));
        int h = Math.round(padY * 2f + Math.max(badge, numSize * 1.05f));
        return new int[]{Math.max(1, w), Math.max(1, h)};
    }

    private void updateMetrics() {
        float s = density * scaleFactor;
        numPaint.setTextSize(29f * s);
        arrowPaint.setStrokeWidth(Math.max(1.8f, 2.5f * s));
    }

    @Override
    protected void onMeasure(int widthMeasureSpec, int heightMeasureSpec) {
        int[] size = desiredSize();
        int w = MeasureSpec.getMode(widthMeasureSpec) == MeasureSpec.EXACTLY
                ? MeasureSpec.getSize(widthMeasureSpec) : size[0];
        int h = MeasureSpec.getMode(heightMeasureSpec) == MeasureSpec.EXACTLY
                ? MeasureSpec.getSize(heightMeasureSpec) : size[1];
        setMeasuredDimension(Math.max(1, w), Math.max(1, h));
    }

    @Override
    protected void onDraw(Canvas canvas) {
        if (signals.isEmpty()) return;
        int width = getWidth();
        int height = getHeight();
        if (width <= 0 || height <= 0) return;

        cardRect.set(0f, 0f, width, height);
        if (!frameless) {
            float radius = theme.radiusPx(density);
            ClusterThemePalette.drawGlassCard(canvas, cardRect, radius, theme,
                    COLOR_MINT_GLOW, nightDim, fillPaint, strokePaint);
        }

        int count = signals.size();
        float s = density * scaleFactor;
        float padX = 20f * s;
        float badge = 28f * s;
        float numSize = 29f * s;
        float itemGap = 7f * s;
        float sepGap = 18f * s;
        numPaint.setTextSize(numSize);
        float numW = numPaint.measureText("88");
        float itemW = badge + itemGap + numW;
        float totalW = itemW * count + sepGap * (count - 1);
        float x = (width - totalW) / 2f;
        float cy = height / 2f;

        Paint.FontMetrics fm = numPaint.getFontMetrics();
        float baseline = cy - (fm.ascent + fm.descent) / 2f;
        long elapsedSec = Math.max(0L, (SystemClock.elapsedRealtime() - sampleElapsedMs) / 1000L);
        int dimAlpha = nightDim ? 226 : 255;

        for (int i = 0; i < count; i++) {
            Signal sig = signals.get(i);
            int remaining = sig.seconds > 0 ? Math.max(0, sig.seconds - (int) elapsedSec) : sig.seconds;
            String lamp = effectiveLamp(sig.lamp, remaining);
            int color = lampColor(lamp);
            int badgeBg = (color & 0x00FFFFFF) | 0x3B000000;

            float bcx = x + badge / 2f;
            badgePaint.setColor(badgeBg);
            badgePaint.setAlpha(nightDim ? 54 : 62);
            canvas.drawCircle(bcx, cy, badge / 2f, badgePaint);

            arrowPaint.setColor(color);
            arrowPaint.setAlpha(dimAlpha);
            drawArrow(canvas, sig.direction, bcx, cy, badge * 0.25f);

            String text = remaining >= 0 ? (remaining < 10 ? "0" + remaining : String.valueOf(remaining)) : "--";
            numPaint.setColor(color);
            numPaint.setAlpha(dimAlpha);
            if (frameless) {
                numPaint.setShadowLayer(Math.max(2f, 4f * s), 0f, 1.5f * s, 0xB8000000);
            } else {
                numPaint.clearShadowLayer();
            }
            float measured = numPaint.measureText(text);
            float tx = x + badge + itemGap + Math.max(0f, (numW - measured) / 2f);
            canvas.drawText(text, tx, baseline, numPaint);

            x += itemW;
            if (i < count - 1) {
                float dx = x + sepGap / 2f;
                float divHalf = Math.min(height * 0.28f, 13f * s);
                divPaint.setColor(0x2BFFFFFF);
                canvas.drawLine(dx, cy - divHalf, dx, cy + divHalf, divPaint);
                x += sepGap;
            }
        }
    }

    private void drawArrow(Canvas canvas, String direction, float cx, float cy, float r) {
        arrowPath.reset();
        if ("left".equals(direction)) {
            arrowPath.moveTo(cx + r, cy);
            arrowPath.lineTo(cx - r, cy);
            arrowPath.moveTo(cx - r * 0.2f, cy - r * 0.72f);
            arrowPath.lineTo(cx - r, cy);
            arrowPath.lineTo(cx - r * 0.2f, cy + r * 0.72f);
        } else if ("right".equals(direction)) {
            arrowPath.moveTo(cx - r, cy);
            arrowPath.lineTo(cx + r, cy);
            arrowPath.moveTo(cx + r * 0.2f, cy - r * 0.72f);
            arrowPath.lineTo(cx + r, cy);
            arrowPath.lineTo(cx + r * 0.2f, cy + r * 0.72f);
        } else if ("uturn".equals(direction)) {
            arrowPath.moveTo(cx + r * 0.65f, cy + r * 0.85f);
            arrowPath.lineTo(cx + r * 0.65f, cy - r * 0.35f);
            arrowPath.quadTo(cx, cy - r * 1.15f, cx - r * 0.65f, cy - r * 0.35f);
            arrowPath.lineTo(cx - r * 0.65f, cy + r * 0.6f);
            arrowPath.moveTo(cx - r * 1.05f, cy + r * 0.15f);
            arrowPath.lineTo(cx - r * 0.65f, cy + r * 0.65f);
            arrowPath.lineTo(cx - r * 0.25f, cy + r * 0.15f);
        } else {
            // Straight (default)
            arrowPath.moveTo(cx, cy + r);
            arrowPath.lineTo(cx, cy - r);
            arrowPath.moveTo(cx - r * 0.72f, cy - r * 0.2f);
            arrowPath.lineTo(cx, cy - r);
            arrowPath.lineTo(cx + r * 0.72f, cy - r * 0.2f);
        }
        canvas.drawPath(arrowPath, arrowPaint);
    }

    private static String effectiveLamp(String lamp, int remaining) {
        if ("green".equals(lamp) && remaining >= 0 && remaining <= 3) return "amber";
        if ("yellow".equals(lamp)) return "amber";
        return lamp;
    }

    private static int lampColor(String lamp) {
        if ("red".equals(lamp)) return COLOR_RED;
        if ("green".equals(lamp)) return COLOR_GREEN;
        if ("amber".equals(lamp)) return COLOR_AMBER;
        return 0xFFE6EDF5;
    }

    private static int directionRank(String dir) {
        if ("left".equals(dir)) return 0;
        if ("straight".equals(dir)) return 1;
        if ("right".equals(dir)) return 2;
        if ("uturn".equals(dir)) return 3;
        return 9;
    }

    private static List<Signal> parseSignals(JSONObject snapshot) {
        if (snapshot == null || !snapshot.optBoolean("available", false)) {
            return Collections.emptyList();
        }
        JSONArray arr = snapshot.optJSONArray("lights");
        if (arr == null || arr.length() == 0) return Collections.emptyList();
        Map<String, Signal> unique = new LinkedHashMap<>();
        for (int i = 0; i < arr.length(); i++) {
            JSONObject item = arr.optJSONObject(i);
            if (item == null) continue;
            String dir = item.optString("direction", "unknown");
            if (unique.containsKey(dir)) continue;
            String lamp = item.optString("lamp", "unknown");
            int sec = item.has("countdownSeconds") && !item.isNull("countdownSeconds")
                    ? item.optInt("countdownSeconds", -1)
                    : -1;
            unique.put(dir, new Signal(dir, lamp, sec));
        }
        List<Signal> out = new ArrayList<>(unique.values());
        Collections.sort(out, new Comparator<Signal>() {
            @Override
            public int compare(Signal a, Signal b) {
                return Integer.compare(directionRank(a.direction), directionRank(b.direction));
            }
        });
        return out.size() > 3 ? out.subList(0, 3) : out;
    }

    private static boolean sameSignals(List<Signal> a, List<Signal> b) {
        if (a.size() != b.size()) return false;
        for (int i = 0; i < a.size(); i++) {
            Signal x = a.get(i), y = b.get(i);
            if (!x.direction.equals(y.direction)
                    || !x.lamp.equals(y.lamp)
                    || x.seconds != y.seconds) {
                return false;
            }
        }
        return true;
    }
}
