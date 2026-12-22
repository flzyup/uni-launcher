package xyz.i4o.uni.launcher.platform;

import static org.junit.Assert.assertArrayEquals;
import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;

import java.util.Map;
import org.junit.Test;

public class SharedNavMirrorTest {
    @Test
    public void fitsSecondaryMapBoundsWithoutUpscaling() {
        // 1920x1080 desktop map scaled down into 1920x720 cluster backdrop
        assertArrayEquals(new int[]{1280, 720},
                SharedNavMirror.fitBounds(1920, 1080, 1920, 720));
        // Inset mini-map window fits inside 800x540
        assertArrayEquals(new int[]{800, 450},
                SharedNavMirror.fitBounds(1920, 1080, 800, 540));
        // Small map surface is never upscaled
        assertArrayEquals(new int[]{480, 320},
                SharedNavMirror.fitBounds(480, 320, 800, 540));
        // Degenerate dimensions clamp safely
        assertArrayEquals(new int[]{2, 2},
                SharedNavMirror.fitBounds(0, -10, 800, 540));
    }

    @Test
    public void reportsIdleDiagnosticsWhenNoConsumersAttached() {
        Map<String, Object> diag = SharedNavMirror.diagnostics();
        assertFalse(Boolean.TRUE.equals(diag.get("primaryBound")));
        assertEquals(0, diag.get("secondaries"));
        assertFalse(Boolean.TRUE.equals(diag.get("mirrorActive")));
    }
}
