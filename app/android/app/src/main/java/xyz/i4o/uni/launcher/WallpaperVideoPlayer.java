package xyz.i4o.uni.launcher;

import android.content.Context;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.view.TextureRegistry;

/**
 * Thin per-engine handle delegating to {@link SharedWallpaperVideo} so desktop
 * and UNI特色屏 share a single hardware decoder via GLES 2.0 dual-Surface blit.
 */
final class WallpaperVideoPlayer {
    private final SharedWallpaperVideo.Client client;

    WallpaperVideoPlayer(Context context, TextureRegistry registry, MethodChannel events) {
        this.client = SharedWallpaperVideo.attach(context, registry, events, 1920, 1080);
    }

    void setVisible(boolean value) {
        client.setVisible(value);
    }

    void play(String cover, int token, MethodChannel.Result result) {
        client.play(cover, token, result);
    }

    void stop(int token) {
        client.stop(token);
    }

    void setPlaying(int token, boolean playing) {
        client.setPlaying(token, playing);
    }

    void close() {
        client.close();
    }
}
