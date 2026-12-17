package xyz.i4o.uni.launcher;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.media.MediaExtractor;
import android.media.MediaFormat;
import android.media.MediaMetadataRetriever;
import android.os.Build;
import android.os.Environment;
import android.util.LruCache;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Comparator;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;

/** Scans local storage for wallpaper media and derives display metadata. */
final class WallpaperPickerMedia {
    private static final int MAX_ITEMS = 60;
    private static final int THUMB_WIDTH = 640;
    private static final int THUMB_HEIGHT = 360;
    private static final LruCache<String, Bitmap> THUMBS = new LruCache<String, Bitmap>(18 * 1024 * 1024) {
        @Override protected int sizeOf(String key, Bitmap value) {
            return value.getByteCount();
        }
    };

    static final class Item {
        final String path;
        final String videoPath;
        final String name;
        final long bytes;
        final long modified;
        final boolean video;
        final boolean fromStore;
        final long storedDurationMs;

        int width;
        int height;
        double fps;
        long durationMs;
        String codec = "";
        String format = "";
        String problem = "";
        boolean analyzed;

        Item(String path, String videoPath, String name, long bytes, long modified,
                boolean video, boolean fromStore, long storedDurationMs) {
            this.path = path;
            this.videoPath = videoPath;
            this.name = name;
            this.bytes = bytes;
            this.modified = modified;
            this.video = video;
            this.fromStore = fromStore;
            this.storedDurationMs = storedDurationMs;
            this.durationMs = storedDurationMs;
        }

        String playablePath() {
            return videoPath != null ? videoPath : path;
        }

        boolean compliant() {
            return problem.isEmpty();
        }

        String resolutionLabel() {
            return width > 0 && height > 0 ? width + " × " + height : "—";
        }

        String ratioLabel() {
            if (width <= 0 || height <= 0) return "—";
            int a = width, b = height;
            while (b != 0) {
                int t = a % b;
                a = b;
                b = t;
            }
            int divisor = Math.max(1, a);
            return (width / divisor) + " : " + (height / divisor);
        }
    }

    private WallpaperPickerMedia() {}

    static File[] localDirectories() {
        File root = Environment.getExternalStorageDirectory();
        return new File[]{
                new File(root, Environment.DIRECTORY_DOWNLOADS),
                new File(root, Environment.DIRECTORY_PICTURES),
                new File(root, Environment.DIRECTORY_MOVIES),
                new File(root, Environment.DIRECTORY_DCIM),
                new File(root, Environment.DIRECTORY_DCIM + "/Camera"),
                new File(root, Environment.DIRECTORY_PICTURES + "/Screenshots"),
                root
        };
    }

    static List<Item> scanLocal() {
        List<Item> found = new ArrayList<>();
        Set<String> seen = new HashSet<>();
        int images = 0;
        int videos = 0;
        for (File directory : localDirectories()) {
            if (Thread.currentThread().isInterrupted() || (images >= MAX_ITEMS && videos >= MAX_ITEMS)) break;
            File[] files = directory.listFiles();
            if (files == null) continue;
            for (File file : files) {
                if (Thread.currentThread().isInterrupted() || (images >= MAX_ITEMS && videos >= MAX_ITEMS)) break;
                if (!file.isFile() || file.length() <= 0) continue;
                String name = file.getName();
                if (name.startsWith(".") || name.endsWith(".json") || name.endsWith(".part")) {
                    continue;
                }
                boolean video = WallpaperMediaStore.isVideo(name);
                if (!WallpaperMediaStore.supports(name) || (video ? videos : images) >= MAX_ITEMS) {
                    continue;
                }
                try {
                    String canonical = file.getCanonicalPath();
                    if (!seen.add(canonical)) continue;
                    found.add(new Item(canonical, video ? canonical : null, name, file.length(),
                            file.lastModified(), video, false, 0));
                    if (video) videos++;
                    else images++;
                } catch (IOException ignored) {
                    // A path that cannot be canonicalized cannot be opened later either.
                }
            }
        }
        found.sort(Comparator.comparingLong((Item item) -> item.modified).reversed());
        return found;
    }

    static List<Item> transferred(Context context) {
        List<Item> items = new ArrayList<>();
        WallpaperMediaStore store = new WallpaperMediaStore(context);
        for (Map<String, Object> entry : store.entries()) {
            Object rawPath = entry.get("path");
            Object rawName = entry.get("name");
            if (!(rawPath instanceof String) || !(rawName instanceof String)) continue;
            String cover = (String) rawPath;
            String name = (String) rawName;
            File coverFile = new File(cover);
            boolean video = WallpaperMediaStore.isVideo(name);
            String videoPath = null;
            long bytes = coverFile.length();
            if (video) {
                try {
                    File clip = store.videoForCover(cover);
                    if (clip == null) continue;
                    videoPath = clip.getCanonicalPath();
                    bytes = clip.length();
                } catch (IOException ignored) {
                    continue;
                }
            }
            long duration = entry.get("durationMs") instanceof Number
                    ? ((Number) entry.get("durationMs")).longValue() : 0;
            items.add(new Item(cover, videoPath, name, bytes, coverFile.lastModified(),
                    video, true, duration));
        }
        return items;
    }

    /** Reads the dimensions, codec and frame rate needed by the inspector and the import gate. */
    static void inspect(Item item) {
        if (item.analyzed) return;
        item.analyzed = true;
        if (item.video) inspectVideo(item);
        else inspectImage(item);
    }

    private static void inspectImage(Item item) {
        BitmapFactory.Options bounds = new BitmapFactory.Options();
        bounds.inJustDecodeBounds = true;
        try (InputStream in = new FileInputStream(item.path)) {
            BitmapFactory.decodeStream(in, null, bounds);
        } catch (Exception e) {
            item.problem = "无法读取这张图片";
            return;
        }
        item.width = bounds.outWidth;
        item.height = bounds.outHeight;
        item.format = imageFormat(item.name);
        if (item.width <= 0 || item.height <= 0) item.problem = "无法读取这张图片";
    }

    private static void inspectVideo(Item item) {
        String path = item.playablePath();
        MediaMetadataRetriever retriever = new MediaMetadataRetriever();
        MediaExtractor extractor = new MediaExtractor();
        try {
            retriever.setDataSource(path);
            item.width = number(retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH));
            item.height = number(retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT));
            long duration = number(retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION));
            if (duration > 0) item.durationMs = duration;
            String captureRate = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_CAPTURE_FRAMERATE);

            extractor.setDataSource(path);
            for (int i = 0; i < extractor.getTrackCount(); i++) {
                MediaFormat track = extractor.getTrackFormat(i);
                String mime = track.getString(MediaFormat.KEY_MIME);
                if (mime == null || !mime.startsWith("video/")) continue;
                if (item.width <= 0 && track.containsKey(MediaFormat.KEY_WIDTH)) {
                    item.width = track.getInteger(MediaFormat.KEY_WIDTH);
                }
                if (item.height <= 0 && track.containsKey(MediaFormat.KEY_HEIGHT)) {
                    item.height = track.getInteger(MediaFormat.KEY_HEIGHT);
                }
                if (track.containsKey(MediaFormat.KEY_FRAME_RATE)) {
                    item.fps = track.getInteger(MediaFormat.KEY_FRAME_RATE);
                }
                item.codec = videoCodec(mime);
                if (!"video/avc".equals(mime) && !"video/hevc".equals(mime)) {
                    item.problem = "仅支持 H.264 或 HEVC 编码的 MP4";
                }
                break;
            }
            if (item.fps <= 0 && captureRate != null) item.fps = parseDouble(captureRate);
            if (item.width <= 0 || item.height <= 0) item.problem = "无法读取视频分辨率";
            else if (Math.max(item.width, item.height) > 1920 || Math.min(item.width, item.height) > 1080) {
                item.problem = "视频分辨率上限为 1920×1080";
            } else if (item.fps > 30.001) {
                item.problem = "视频帧率上限为 30 fps";
            }
            if (!"MP4".equals(item.format)) item.format = "MP4";
        } catch (Exception e) {
            item.problem = "无法读取 MP4 视频规格";
        } finally {
            try { retriever.release(); } catch (Exception ignored) {}
            try { extractor.release(); } catch (Exception ignored) {}
        }
    }

    static Bitmap thumbnail(Context context, Item item) throws IOException {
        return thumbnail(context, item, THUMB_WIDTH, THUMB_HEIGHT);
    }

    /** Decodes at the size the caller actually draws, so a grid of cards stays cheap. */
    static Bitmap thumbnail(Context context, Item item, int width, int height) throws IOException {
        String key = item.path + "@" + item.modified + "@" + width + "x" + height;
        Bitmap cached = THUMBS.get(key);
        if (cached != null) return cached;
        Bitmap bitmap;
        if (item.video) {
            if (item.path.toLowerCase(Locale.ROOT).endsWith(".video.jpg")) {
                bitmap = decodeFile(item.path, width, height);
            } else {
                bitmap = videoThumbnail(context, item, width, height);
            }
        } else {
            bitmap = decodeFile(item.path, width, height);
        }
        if (bitmap == null) throw new IOException("无法读取缩略图");
        THUMBS.put(key, bitmap);
        return bitmap;
    }

    private static Bitmap videoThumbnail(Context context, Item item, int width, int height) throws IOException {
        File folder = new File(context.getCacheDir(), "wallpaper-picker-thumbs");
        if (!folder.isDirectory() && !folder.mkdirs()) throw new IOException("无法创建缩略图目录");
        File cached = new File(folder, Integer.toHexString(item.playablePath().hashCode())
                + "-" + item.modified + "-" + width + "x" + height + ".jpg");
        if (cached.isFile()) {
            Bitmap bitmap = BitmapFactory.decodeFile(cached.getAbsolutePath());
            if (bitmap != null) return bitmap;
        }
        MediaMetadataRetriever retriever = new MediaMetadataRetriever();
        Bitmap frame;
        try {
            retriever.setDataSource(item.playablePath());
            if (Build.VERSION.SDK_INT >= 27) {
                frame = retriever.getScaledFrameAtTime(0, MediaMetadataRetriever.OPTION_CLOSEST_SYNC,
                        width, height);
            } else {
                frame = retriever.getFrameAtTime(0, MediaMetadataRetriever.OPTION_CLOSEST_SYNC);
            }
        } catch (RuntimeException e) {
            throw new IOException("无法解码视频封面", e);
        } finally {
            try { retriever.release(); } catch (Exception ignored) {}
        }
        if (frame == null) throw new IOException("无法解码视频封面");
        Bitmap scaled = fit(frame, width, height);
        try (FileOutputStream out = new FileOutputStream(cached)) {
            scaled.compress(Bitmap.CompressFormat.JPEG, 84, out);
        } catch (IOException ignored) {
            // The thumbnail still renders; a cache write failure only costs a re-extract next time.
        }
        if (scaled != frame) frame.recycle();
        return scaled;
    }

    private static Bitmap decodeFile(String path, int width, int height) throws IOException {
        BitmapFactory.Options bounds = new BitmapFactory.Options();
        bounds.inJustDecodeBounds = true;
        try (InputStream in = new FileInputStream(path)) {
            BitmapFactory.decodeStream(in, null, bounds);
        }
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) throw new IOException("无法读取图片");
        int sample = 1;
        while (bounds.outWidth / (sample * 2) >= width && bounds.outHeight / (sample * 2) >= height) {
            sample *= 2;
        }
        BitmapFactory.Options options = new BitmapFactory.Options();
        options.inSampleSize = sample;
        Bitmap decoded;
        try (InputStream in = new FileInputStream(path)) {
            decoded = BitmapFactory.decodeStream(in, null, options);
        }
        if (decoded == null) throw new IOException("无法读取图片");
        Bitmap fitted = fit(decoded, width, height);
        if (fitted != decoded) decoded.recycle();
        return fitted;
    }

    /** Center-crops to the 16:9 thumbnail box without upscaling small images. */
    private static Bitmap fit(Bitmap source, int width, int height) {
        float scale = Math.max(width / (float) source.getWidth(), height / (float) source.getHeight());
        int drawW = Math.round(source.getWidth() * scale);
        int drawH = Math.round(source.getHeight() * scale);
        int left = Math.max(0, (drawW - width) / 2);
        int top = Math.max(0, (drawH - height) / 2);
        Bitmap target = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888);
        android.graphics.Canvas canvas = new android.graphics.Canvas(target);
        canvas.drawBitmap(source, new android.graphics.Rect(0, 0, source.getWidth(), source.getHeight()),
                new android.graphics.Rect(-left, -top, drawW - left, drawH - top), null);
        return target;
    }

    private static String imageFormat(String name) {
        String lower = name.toLowerCase(Locale.ROOT);
        if (lower.endsWith(".png")) return "PNG";
        if (lower.endsWith(".webp")) return "WebP";
        if (lower.endsWith(".jpeg")) return "JPEG";
        return "JPG";
    }

    private static String videoCodec(String mime) {
        if ("video/avc".equals(mime)) return "H.264";
        if ("video/hevc".equals(mime)) return "H.265";
        int slash = mime.indexOf('/');
        return slash >= 0 ? mime.substring(slash + 1).toUpperCase(Locale.ROOT) : mime;
    }

    private static int number(String value) {
        if (value == null) return 0;
        try { return Integer.parseInt(value); } catch (NumberFormatException e) { return 0; }
    }

    private static double parseDouble(String value) {
        try { return Double.parseDouble(value); } catch (Exception e) { return 0; }
    }

    private static double mediaNumber(Object value) {
        return value instanceof Number ? ((Number) value).doubleValue() : parseDouble(String.valueOf(value));
    }

    static void clearCache() {
        THUMBS.evictAll();
    }
}
