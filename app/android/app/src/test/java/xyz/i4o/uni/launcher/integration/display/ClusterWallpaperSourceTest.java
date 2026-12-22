package xyz.i4o.uni.launcher.integration.display;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;

import org.junit.Test;

public final class ClusterWallpaperSourceTest {
    @Test
    public void presetIdsMapToFlutterAssets() {
        ClusterWallpaperSource.Spec spec = ClusterWallpaperSource.fromSavedDesignJson(
                "{\"preferences\":{\"wallpaper\":\"graphite\"}}", false);
        assertEquals("flutter_assets/assets/wallpapers/graphite-night.jpg", spec.assetPath);
        assertEquals("", spec.filePath);
    }

    @Test
    public void customPathWinsAndVideoUsesPoster() {
        ClusterWallpaperSource.Spec spec = ClusterWallpaperSource.fromSavedDesignJson(
                "{\"preferences\":{\"wallpaper\":\"custom\",\"wallpaperPath\":\"/sdcard/video-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.mp4\"}}",
                false);
        assertTrue(spec.filePath.endsWith(".video.jpg"));
    }

    @Test
    public void nightSlotIsUsedWhenDualWallpaperIsOn() {
        ClusterWallpaperSource.Spec spec = ClusterWallpaperSource.fromSavedDesignJson(
                "{\"preferences\":{\"wallpaper\":\"dawn\",\"dualWallpaper\":true,\"nightWallpaper\":\"neon\"}}",
                true);
        assertEquals("flutter_assets/assets/wallpapers/neon-horizon.jpg", spec.assetPath);
    }

    @Test
    public void liveWallpapersMapToStillAssets() {
        ClusterWallpaperSource.Spec spec = ClusterWallpaperSource.fromSavedDesignJson(
                "{\"preferences\":{\"wallpaper\":\"live_starrails\",\"wallpaperPath\":\"/sdcard/old-custom.jpg\"}}",
                false);
        assertEquals("flutter_assets/assets/wallpapers/live_starrails.jpg", spec.assetPath);
        assertEquals("", spec.filePath);
        assertNull(ClusterWallpaperSource.assetForPreset("gradient"));
    }

    @Test
    public void leftoverCustomPathIsIgnoredForPresets() {
        ClusterWallpaperSource.Spec spec = ClusterWallpaperSource.fromSavedDesignJson(
                "{\"preferences\":{\"wallpaper\":\"graphite\",\"wallpaperPath\":\"/sdcard/cartoon.jpg\"}}",
                false);
        assertEquals("flutter_assets/assets/wallpapers/graphite-night.jpg", spec.assetPath);
        assertEquals("", spec.filePath);
    }
}
