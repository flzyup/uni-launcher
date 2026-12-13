package xyz.i4o.uni.launcher.showroom;

import java.io.IOException;
import java.io.InputStream;
import java.nio.ByteBuffer;

/** Validated, precomputed RGBM textures in the same format as the generator. */
final class StudioIblAssets {
    static final int SHARP_BYTES = 512 * 256 * 4;
    static final int BLUR_BYTES = 64 * 32 * 4;
    final ByteBuffer sharp, blur;

    private StudioIblAssets(ByteBuffer sharp, ByteBuffer blur) {
        this.sharp = sharp;
        this.blur = blur;
    }

    static StudioIblAssets load(InputStream sharp, InputStream blur) throws IOException {
        return new StudioIblAssets(read(sharp, SHARP_BYTES), read(blur, BLUR_BYTES));
    }

    private static ByteBuffer read(InputStream in, int size) throws IOException {
        ByteBuffer result = ByteBuffer.allocateDirect(size);
        byte[] chunk = new byte[8192];
        int remaining = size;
        while (remaining > 0) {
            int n = in.read(chunk, 0, Math.min(chunk.length, remaining));
            if (n <= 0) throw new IOException("Truncated studio IBL asset");
            result.put(chunk, 0, n);
            remaining -= n;
        }
        if (in.read() != -1) throw new IOException("Oversized studio IBL asset");
        result.position(0);
        return result;
    }
}
