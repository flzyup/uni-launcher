package xyz.i4o.uni.launcher;

import static org.junit.Assert.assertArrayEquals;
import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;

import java.util.Map;
import org.junit.Test;

public class SharedWallpaperVideoTest {
    @Test
    public void fitsVideoBoundsWithoutUpscaling() {
        // 1080p desktop keeps native resolution
        assertArrayEquals(new int[]{1920, 1080},
                SharedWallpaperVideo.fitBounds(1920, 1080, 1920, 1080));
        // 1080p video downscales cleanly inside 1920x720 cluster display
        assertArrayEquals(new int[]{1280, 720},
                SharedWallpaperVideo.fitBounds(1920, 1080, 1920, 720));
        // Small video is not upscaled beyond its source size
        assertArrayEquals(new int[]{854, 480},
                SharedWallpaperVideo.fitBounds(854, 480, 1920, 720));
        // Degenerate dimensions clamp safely
        assertArrayEquals(new int[]{2, 2},
                SharedWallpaperVideo.fitBounds(0, -10, 1920, 720));
    }

    @Test
    public void reportsIdleDiagnosticsWhenNoConsumersAttached() {
        Map<String, Object> diag = SharedWallpaperVideo.diagnostics();
        assertEquals(0, diag.get("consumers"));
        assertFalse(Boolean.TRUE.equals(diag.get("decoderActive")));
    }
}
