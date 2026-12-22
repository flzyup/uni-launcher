package xyz.i4o.uni.launcher.integration.display;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;

import org.json.JSONObject;

import java.io.File;
import java.io.InputStream;

/**
 * Resolves the launcher's current desktop wallpaper into a cluster-sized bitmap.
 *
 * <p>The instrument overlay cannot host a second Flutter engine, so live shaders and looping
 * videos fall back to a still: the preset artwork, the imported poster, or a theme gradient
 * colour when no bitmap exists. A leftover {@code wallpaperPath} from a previous custom
 * picture is ignored unless the active slot is still {@code custom}.
 */
public final class ClusterWallpaperSource {
    public static final class Spec {
        public final String key;
        public final String filePath;
        public final String assetPath;
        public final int fallbackColor;

        Spec(String key, String filePath, String assetPath, int fallbackColor) {
            this.key = key;
            this.filePath = filePath;
            this.assetPath = assetPath;
            this.fallbackColor = fallbackColor;
        }
    }

    private ClusterWallpaperSource() {
    }

    public static Spec fromContext(Context context, boolean night) {
        String raw = "";
        try {
            raw = context.getSharedPreferences("launcher", Context.MODE_PRIVATE)
                    .getString("savedDesign", "");
        } catch (RuntimeException ignored) {
        }
        return fromSavedDesignJson(raw, night);
    }

    public static Spec fromSavedDesignJson(String raw, boolean night) {
        String wallpaper = "along_coast";
        String wallpaperPath = "";
        String nightWallpaper = "along_coast";
        String nightWallpaperPath = "";
        boolean dual = false;
        try {
            if (raw != null && !raw.isEmpty()) {
                JSONObject root = new JSONObject(raw);
                JSONObject prefs = root.optJSONObject("preferences");
                if (prefs == null) prefs = root;
                wallpaper = prefs.optString("wallpaper", wallpaper);
                wallpaperPath = prefs.optString("wallpaperPath", "");
                nightWallpaper = prefs.optString("nightWallpaper", wallpaper);
                nightWallpaperPath = prefs.optString("nightWallpaperPath", "");
                dual = prefs.optBoolean("dualWallpaper", false);
            }
        } catch (Exception ignored) {
        }
        String id = dual && night ? nightWallpaper : wallpaper;
        String path = dual && night ? nightWallpaperPath : wallpaperPath;
        // Desktop only paints wallpaperPath when the slot id is custom. Preset
        // and live wallpapers keep the previous custom path in savedDesign.
        String file = "custom".equals(id) ? stillPath(path) : "";
        String asset = assetForPreset(id);
        String key = id + "|" + file + "|" + (night ? "n" : "d");
        return new Spec(key, file, asset, 0xFF101820);
    }

    static String stillPath(String path) {
        if (path == null || path.isEmpty()) return "";
        String lower = path.toLowerCase();
        if (lower.endsWith(".mp4")) {
            return path.substring(0, path.length() - 4) + ".video.jpg";
        }
        return path;
    }

    static String assetForPreset(String id) {
        if (id == null) return null;
        switch (id) {
            case "along_coast":
                return "flutter_assets/assets/wallpapers/along-coast.webp";
            case "coastal":
                return "flutter_assets/assets/wallpapers/coastal-mist.jpg";
            case "graphite":
                return "flutter_assets/assets/wallpapers/graphite-night.jpg";
            case "dawn":
                return "flutter_assets/assets/wallpapers/warm-dawn.jpg";
            case "neon":
                return "flutter_assets/assets/wallpapers/neon-horizon.jpg";
            case "precision":
                return "flutter_assets/assets/wallpapers/precision-grid.jpg";
            case "terrain":
                return "flutter_assets/assets/wallpapers/digital-terrain.jpg";
            case "aurora":
                return "flutter_assets/assets/wallpapers/aurora-arctic.jpg";
            case "cyber":
                return "flutter_assets/assets/wallpapers/cyber-skyline.jpg";
            case "nebula":
                return "flutter_assets/assets/wallpapers/deep-nebula.jpg";
            case "alpine":
                return "flutter_assets/assets/wallpapers/alpine-sunlight.jpg";
            case "live_solaris":
                return "flutter_assets/assets/wallpapers/live_solaris.jpg";
            case "live_horizon":
                return "flutter_assets/assets/wallpapers/live_horizon.jpg";
            case "live_prism_tide":
                return "flutter_assets/assets/wallpapers/live_prism_tide.jpg";
            case "live_aurora":
                return "flutter_assets/assets/wallpapers/live_aurora.jpg";
            case "live_alpine":
                return "flutter_assets/assets/wallpapers/live_alpine.jpg";
            case "live_prism":
                return "flutter_assets/assets/wallpapers/live_prism.jpg";
            case "live_starrails":
                return "flutter_assets/assets/wallpapers/live_starrails.jpg";
            case "live_velvet":
                return "flutter_assets/assets/wallpapers/live_velvet.jpg";
            default:
                return null;
        }
    }

    public static Bitmap decode(Context context, Spec spec, int reqWidth, int reqHeight) {
        if (spec == null) return null;
        Bitmap bitmap = decodeFile(spec.filePath, reqWidth, reqHeight);
        if (bitmap != null) return bitmap;
        return decodeAsset(context, spec.assetPath, reqWidth, reqHeight);
    }

    private static Bitmap decodeFile(String path, int reqWidth, int reqHeight) {
        if (path == null || path.isEmpty()) return null;
        File file = new File(path);
        if (!file.isFile()) return null;
        BitmapFactory.Options bounds = new BitmapFactory.Options();
        bounds.inJustDecodeBounds = true;
        BitmapFactory.decodeFile(path, bounds);
        BitmapFactory.Options opts = new BitmapFactory.Options();
        opts.inSampleSize = sampleSize(bounds.outWidth, bounds.outHeight, reqWidth, reqHeight);
        opts.inPreferredConfig = Bitmap.Config.RGB_565;
        try {
            return BitmapFactory.decodeFile(path, opts);
        } catch (Throwable ignored) {
            return null;
        }
    }

    private static Bitmap decodeAsset(Context context, String asset, int reqWidth, int reqHeight) {
        if (context == null || asset == null || asset.isEmpty()) return null;
        BitmapFactory.Options bounds = new BitmapFactory.Options();
        bounds.inJustDecodeBounds = true;
        try (InputStream in = context.getAssets().open(asset)) {
            BitmapFactory.decodeStream(in, null, bounds);
        } catch (Throwable ignored) {
            return null;
        }
        BitmapFactory.Options opts = new BitmapFactory.Options();
        opts.inSampleSize = sampleSize(bounds.outWidth, bounds.outHeight, reqWidth, reqHeight);
        opts.inPreferredConfig = Bitmap.Config.RGB_565;
        try (InputStream in = context.getAssets().open(asset)) {
            return BitmapFactory.decodeStream(in, null, opts);
        } catch (Throwable ignored) {
            return null;
        }
    }

    static int sampleSize(int width, int height, int reqWidth, int reqHeight) {
        int sample = 1;
        int w = Math.max(1, width);
        int h = Math.max(1, height);
        int rw = Math.max(1, reqWidth);
        int rh = Math.max(1, reqHeight);
        while (w / (sample * 2) >= rw && h / (sample * 2) >= rh) {
            sample *= 2;
        }
        return sample;
    }
}
