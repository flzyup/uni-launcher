package xyz.i4o.uni.launcher;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Color;
import android.media.MediaExtractor;
import android.media.MediaFormat;
import android.media.MediaMetadataRetriever;
import android.util.AtomicFile;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Comparator;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import org.json.JSONObject;

/** Private media catalog shared by the picker and the LAN receiver. */
public final class WallpaperMediaStore {
    private static final Object COMMIT_LOCK = new Object();
    private static final String VIDEO_SUFFIX = ".video.jpg";
    private final File directory;

    public WallpaperMediaStore(Context context) {
        directory = new File(context.getFilesDir(), "wallpapers");
    }

    public static boolean isVideo(String name) {
        return name.toLowerCase(Locale.ROOT).endsWith(".mp4");
    }

    public static boolean supports(String name) {
        String lower = name.toLowerCase(Locale.ROOT);
        return isVideo(lower) || lower.endsWith(".jpg") || lower.endsWith(".jpeg")
                || lower.endsWith(".png") || lower.endsWith(".webp");
    }

    public Map<String, Object> importMedia(InputStream input, String name) throws Exception {
        if (!supports(name)) throw new IOException("请选择 JPG、PNG、WebP 图片或 MP4 视频");
        if (!directory.mkdirs() && !directory.isDirectory()) throw new IOException("无法创建壁纸目录");
        File staged = File.createTempFile(".import-", ".part", directory);
        try {
            MessageDigest digest = MessageDigest.getInstance("SHA-256");
            try (FileOutputStream out = new FileOutputStream(staged)) {
                byte[] buffer = new byte[128 * 1024];
                long total = 0;
                for (int read; (read = input.read(buffer)) != -1;) {
                    total += read;
                    if (total > Integer.MAX_VALUE) throw new IOException("文件超过 2 GB");
                    digest.update(buffer, 0, read);
                    out.write(buffer, 0, read);
                }
                if (total == 0) throw new IOException("文件为空");
            }
            StringBuilder id = new StringBuilder();
            for (byte value : digest.digest()) id.append(String.format(Locale.ROOT, "%02x", value & 0xff));
            return importStaged(staged, name, id.toString());
        } finally {
            staged.delete();
        }
    }

    private Map<String, Object> importStaged(File staged, String name, String id) throws Exception {
        boolean video = isVideo(name);
        String key = (video ? "video-" : "image-") + id;
        File metadata = new File(directory, key + ".json");
        Map<String, Object> existing = readEntry(metadata);
        if (existing != null) return existing;
        File cover = new File(directory, key + (video ? VIDEO_SUFFIX : ".jpg"));
        File clip = new File(directory, key + ".mp4");
        long duration = video ? validateVideo(staged) : 0;
        Bitmap bitmap;
        try {
            bitmap = video ? videoCover(staged) : decodeImage(staged);
        } catch (RuntimeException e) {
            throw new IOException(video ? "此设备无法解码该视频，请使用 H.264 MP4" : "无法读取这张图片", e);
        }
        File stagedCover = null;
        try {
            stagedCover = File.createTempFile(".cover-", ".part", directory);
            try (FileOutputStream out = new FileOutputStream(stagedCover)) {
                if (!bitmap.compress(Bitmap.CompressFormat.JPEG, 90, out)) throw new IOException("无法生成壁纸封面");
            }
            JSONObject entry = new JSONObject();
            entry.put("path", cover.getAbsolutePath());
            entry.put("name", name);
            entry.put("luminance", luminance(bitmap));
            entry.put("durationMs", duration);
            synchronized (COMMIT_LOCK) {
                existing = readEntry(metadata);
                if (existing != null) return existing;
                AtomicFile record = new AtomicFile(metadata);
                try {
                    if (!stagedCover.renameTo(cover) || (video && !staged.renameTo(clip))) {
                        throw new IOException("无法保存壁纸，请检查存储空间");
                    }
                    FileOutputStream out = record.startWrite();
                    try {
                        out.write(entry.toString().getBytes(StandardCharsets.UTF_8));
                        record.finishWrite(out);
                    } catch (IOException e) {
                        record.failWrite(out);
                        throw e;
                    }
                } catch (Exception e) {
                    cover.delete();
                    if (video) clip.delete();
                    record.delete();
                    throw e;
                }
                return toMap(entry);
            }
        } finally {
            bitmap.recycle();
            if (stagedCover != null) stagedCover.delete();
        }
    }

    public List<Map<String, Object>> entries() {
        List<Map<String, Object>> entries = new ArrayList<>();
        File[] files = directory.listFiles((dir, name) -> name.endsWith(".json"));
        if (files == null) return entries;
        Arrays.sort(files, Comparator.comparingLong(File::lastModified).reversed());
        for (File file : files) {
            Map<String, Object> entry = readEntry(file);
            if (entry != null) entries.add(entry);
        }
        return entries;
    }

    /** The catalog record for a path handed back by the picker, or null for a new file. */
    public Map<String, Object> findByPath(String path) {
        if (path == null || path.isEmpty()) return null;
        try {
            File wanted = new File(path).getCanonicalFile();
            for (Map<String, Object> entry : entries()) {
                Object stored = entry.get("path");
                if (!(stored instanceof String)) continue;
                if (wanted.equals(new File((String) stored).getCanonicalFile())) return entry;
            }
        } catch (IOException | RuntimeException ignored) {
            // A path that cannot be canonicalized is simply not a stored wallpaper.
        }
        return null;
    }

    private Map<String, Object> readEntry(File file) {
        try {
            JSONObject entry = new JSONObject(new String(new AtomicFile(file).readFully(), StandardCharsets.UTF_8));
            String path = entry.getString("path");
            if (!new File(path).isFile() || (path.endsWith(VIDEO_SUFFIX) && videoForCover(path) == null)) return null;
            return toMap(entry);
        } catch (Exception e) {
            return null;
        }
    }

    private static Map<String, Object> toMap(JSONObject entry) throws Exception {
        Map<String, Object> values = new HashMap<>();
        values.put("path", entry.getString("path"));
        values.put("name", entry.getString("name"));
        values.put("luminance", entry.getDouble("luminance"));
        values.put("durationMs", entry.getLong("durationMs"));
        return values;
    }

    File videoForCover(String path) throws IOException {
        File cover = new File(path).getCanonicalFile();
        String name = cover.getName();
        if (!directory.getCanonicalFile().equals(cover.getParentFile())
                || !name.matches("video-[a-f0-9]{64}[.]video[.]jpg")) return null;
        File clip = new File(directory, name.substring(0, name.length() - VIDEO_SUFFIX.length()) + ".mp4");
        return clip.isFile() ? clip : null;
    }

    private static long validateVideo(File file) throws IOException {
        MediaExtractor extractor = new MediaExtractor();
        try {
            extractor.setDataSource(file.getAbsolutePath());
            long durationMs = 0;
            for (int i = 0; i < extractor.getTrackCount(); i++) {
                MediaFormat track = extractor.getTrackFormat(i);
                String mime = track.getString(MediaFormat.KEY_MIME);
                if (mime == null || !mime.startsWith("video/")) continue;
                if (durationMs > 0) throw new IOException("请选择只有一条视频轨道的 MP4");
                if (!"video/avc".equals(mime) && !"video/hevc".equals(mime)) {
                    throw new IOException("仅支持 H.264 或 HEVC 编码的 MP4 视频");
                }
                int width = track.getInteger(MediaFormat.KEY_WIDTH);
                int height = track.getInteger(MediaFormat.KEY_HEIGHT);
                if (width <= 0 || height <= 0 || Math.max(width, height) > 1920 || Math.min(width, height) > 1080) {
                    throw new IOException("视频分辨率上限为 1920×1080");
                }
                long durationUs = track.getLong(MediaFormat.KEY_DURATION);
                extractor.selectTrack(i);
                long[] timestamps = new long[1024];
                int size = 0;
                do {
                    long pts = extractor.getSampleTime();
                    if (pts < 0) break;
                    if (size == timestamps.length) timestamps = Arrays.copyOf(timestamps, size * 2);
                    timestamps[size++] = pts;
                } while (extractor.advance());
                extractor.unselectTrack(i);
                if (size == 0 || durationUs <= 0) throw new IOException("视频没有可播放的画面");
                if (size * 1_000_000.0 / durationUs > 30.001) throw new IOException("视频帧率上限为 30 fps");
                // MP4 decode order can differ from presentation order. Sort to check local rate too.
                Arrays.sort(timestamps, 0, size);
                for (int end = 30; end < size; end++) {
                    if (timestamps[end] - timestamps[end - 30] < 999_998) {
                        throw new IOException("视频帧率上限为 30 fps");
                    }
                }
                durationMs = Math.max(1, durationUs / 1000);
            }
            if (durationMs == 0) throw new IOException("文件没有视频轨道");
            return durationMs;
        } catch (RuntimeException e) {
            throw new IOException("无法读取 MP4 视频规格", e);
        } finally {
            extractor.release();
        }
    }

    private static Bitmap videoCover(File file) throws Exception {
        MediaMetadataRetriever retriever = new MediaMetadataRetriever();
        try {
            retriever.setDataSource(file.getAbsolutePath());
            if (!"video/mp4".equals(retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_MIMETYPE))) {
                throw new IOException("请选择 MP4 视频文件");
            }
            Bitmap bitmap = retriever.getFrameAtTime(0, MediaMetadataRetriever.OPTION_CLOSEST_SYNC);
            if (bitmap == null) throw new IOException("此设备无法解码该视频，请使用 H.264 MP4");
            return bitmap;
        } finally {
            retriever.release();
        }
    }

    private static double luminance(Bitmap bitmap) {
        Bitmap sample = Bitmap.createScaledBitmap(bitmap, 32, 18, true);
        double sum = 0;
        for (int y = 0; y < 18; y++) for (int x = 0; x < 32; x++) {
            int color = sample.getPixel(x, y);
            sum += (.2126 * Color.red(color) + .7152 * Color.green(color) + .0722 * Color.blue(color)) / 255;
        }
        if (sample != bitmap) sample.recycle();
        return sum / (32 * 18);
    }

    private static Bitmap decodeImage(File file)throws Exception{
        final int targetW=1920,targetH=1080;
        BitmapFactory.Options bounds=new BitmapFactory.Options();bounds.inJustDecodeBounds=true;
        try(InputStream in=new FileInputStream(file)){BitmapFactory.decodeStream(in,null,bounds);}
        if(bounds.outWidth<=0||bounds.outHeight<=0)throw new IOException("无法读取这张图片");
        final int W=bounds.outWidth,H=bounds.outHeight;
        // 中心裁剪区域（源图坐标）：只解码需要的部分，长图不再放大成超大中间位图。
        float cropScale=Math.max(targetW/(float)W,targetH/(float)H);
        int regionW=Math.max(1,Math.min(W,Math.round(targetW/cropScale)));
        int regionH=Math.max(1,Math.min(H,Math.round(targetH/cropScale)));
        int regionX=(W-regionW)/2,regionY=(H-regionH)/2;
        Bitmap source=null;android.graphics.Rect srcRect=null;
        try(InputStream in=new FileInputStream(file)){
            try{
                int sample=1;while(regionW/sample>targetW*2||regionH/sample>targetH*2)sample*=2;
                BitmapFactory.Options opts=new BitmapFactory.Options();opts.inSampleSize=sample;opts.inPreferredConfig=Bitmap.Config.ARGB_8888;
                android.graphics.BitmapRegionDecoder decoder=android.graphics.BitmapRegionDecoder.newInstance(in,false);
                try{source=decoder.decodeRegion(new android.graphics.Rect(regionX,regionY,regionX+regionW,regionY+regionH),opts);}
                finally{decoder.recycle();}
                if(source!=null)srcRect=new android.graphics.Rect(0,0,source.getWidth(),source.getHeight());
            }catch(Exception regionUnsupported){source=null;}
        }
        if(source==null){
            // 兜底：限制整图解码面积后，再中心裁剪绘制。
            int sample=1;while(W/sample>4096||H/sample>4096)sample*=2;
            BitmapFactory.Options opts=new BitmapFactory.Options();opts.inSampleSize=sample;opts.inPreferredConfig=Bitmap.Config.ARGB_8888;
            try(InputStream in=new FileInputStream(file)){source=BitmapFactory.decodeStream(in,null,opts);}
            if(source==null)throw new IOException("无法读取这张图片");
            float scale=Math.max(targetW/(float)source.getWidth(),targetH/(float)source.getHeight());
            int srcW=Math.max(1,Math.round(targetW/scale)),srcH=Math.max(1,Math.round(targetH/scale));
            int srcX=(source.getWidth()-srcW)/2,srcY=(source.getHeight()-srcH)/2;
            srcRect=new android.graphics.Rect(srcX,srcY,srcX+srcW,srcY+srcH);
        }
        // 直接把源图所需区域绘制到固定 1920×1080 目标位图，不产生中间放大位图。
        Bitmap cropped=Bitmap.createBitmap(targetW,targetH,Bitmap.Config.ARGB_8888);
        new android.graphics.Canvas(cropped).drawBitmap(source,srcRect,new android.graphics.Rect(0,0,targetW,targetH),null);
        source.recycle();
        return cropped;
    }
}
