package xyz.i4o.uni.launcher;

import android.content.Context;
import android.media.AudioAttributes;
import android.media.MediaPlayer;
import android.os.Handler;
import android.os.Looper;
import android.view.Surface;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.view.TextureRegistry;
import java.io.File;
import java.util.HashMap;
import java.util.Map;
import xyz.i4o.uni.launcher.log.LogTags;
import xyz.i4o.uni.launcher.log.UniLog;

/** One decoder, attached to the main Flutter engine and released on backgrounding. */
final class WallpaperVideoPlayer {
    private final WallpaperMediaStore store;
    private final TextureRegistry registry;
    private final MethodChannel events;
    private int owner;
    private final Handler handler = new Handler(Looper.getMainLooper());
    private MediaPlayer player;
    private TextureRegistry.SurfaceTextureEntry texture;
    private Surface surface;
    private MethodChannel.Result pending;
    private boolean visible;
    private final Runnable timeout = this::stop;

    WallpaperVideoPlayer(Context context, TextureRegistry registry, MethodChannel events) {
        store = new WallpaperMediaStore(context);
        this.registry = registry;
        this.events = events;
    }

    void setVisible(boolean value) {
        visible = value;
        if (!value) stop();
    }

    void play(String cover, int token, MethodChannel.Result result) {
        stop();
        owner = token;
        pending = result;
        try {
            File file = visible ? store.videoForCover(cover) : null;
            if (file == null) {
                stop();
                return;
            }
            texture = registry.createSurfaceTexture();
            surface = new Surface(texture.surfaceTexture());
            MediaPlayer next = new MediaPlayer();
            player = next;
            next.setAudioAttributes(new AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA).build());
            next.setVolume(0, 0);
            next.setSurface(surface);
            next.setDataSource(file.getAbsolutePath());
            next.setOnErrorListener((media, what, extra) -> {
                if (media == player) {
                    UniLog.w(LogTags.WALLPAPER, "视频壁纸播放失败", "what", what, "extra", extra);
                    stop();
                }
                return true;
            });
            next.setOnPreparedListener(media -> {
                if (media != player) return;
                try {
                    int audio = media.getSelectedTrack(MediaPlayer.TrackInfo.MEDIA_TRACK_TYPE_AUDIO);
                    if (audio >= 0) media.deselectTrack(audio);
                } catch (RuntimeException ignored) {
                    // Some OEM players do not allow deselecting the only audio track.
                    // Volume remains zero and this player does not request audio focus.
                }
                try {
                    media.setLooping(true);
                    media.start();
                } catch (RuntimeException e) {
                    UniLog.w(LogTags.WALLPAPER, "无法启动视频壁纸", e);
                    stop();
                }
            });
            next.setOnInfoListener((media, what, extra) -> {
                if (media != player || what != MediaPlayer.MEDIA_INFO_VIDEO_RENDERING_START || pending == null) return false;
                handler.removeCallbacks(timeout);
                Map<String, Object> frame = new HashMap<>();
                frame.put("id", texture.id());
                frame.put("width", Math.max(1, media.getVideoWidth()));
                frame.put("height", Math.max(1, media.getVideoHeight()));
                pending.success(frame);
                pending = null;
                UniLog.i(LogTags.WALLPAPER, "视频壁纸首帧", "width", frame.get("width"), "height", frame.get("height"));
                return true;
            });
            handler.postDelayed(timeout, 8000);
            next.prepareAsync();
        } catch (Exception e) {
            UniLog.w(LogTags.WALLPAPER, "无法打开视频壁纸", e);
            stop();
        }
    }

    void stop(int token) {
        if (owner == token) stop();
    }

    void setPlaying(int token, boolean playing) {
        if (owner != token || player == null || pending != null) return;
        try {
            if (playing) player.start();
            else player.pause();
        } catch (RuntimeException e) {
            UniLog.w(LogTags.WALLPAPER, "无法切换视频壁纸播放状态", e);
            stop();
        }
    }

    private void stop() {
        handler.removeCallbacks(timeout);
        if (player != null) {
            MediaPlayer old = player;
            player = null;
            old.release();
            UniLog.i(LogTags.WALLPAPER, "视频壁纸解码器已释放");
        }
        if (surface != null) {
            surface.release();
            surface = null;
        }
        if (texture != null) {
            if (pending == null) events.invokeMethod("released", owner);
            texture.release();
            texture = null;
        }
        if (pending != null) {
            pending.success(null);
            pending = null;
        }
    }
}
