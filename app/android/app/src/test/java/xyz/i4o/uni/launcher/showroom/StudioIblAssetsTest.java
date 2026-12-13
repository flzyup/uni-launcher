package xyz.i4o.uni.launcher.showroom;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertTrue;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import org.junit.Test;

public class StudioIblAssetsTest {
    @Test public void loadsExactRgbmBytesIntoDirectBuffers() throws Exception {
        byte[] sharp = new byte[StudioIblAssets.SHARP_BYTES];
        byte[] blur = new byte[StudioIblAssets.BLUR_BYTES];
        sharp[0] = 23;
        blur[blur.length - 1] = 51;
        StudioIblAssets assets = StudioIblAssets.load(
                new ByteArrayInputStream(sharp), new ByteArrayInputStream(blur));
        assertTrue(assets.sharp.isDirect());
        assertEquals(sharp.length, assets.sharp.remaining());
        assertEquals(23, assets.sharp.get(0));
        assertEquals(51, assets.blur.get(blur.length - 1));
    }

    @Test(expected = IOException.class) public void rejectsTruncatedAsset() throws Exception {
        StudioIblAssets.load(new ByteArrayInputStream(new byte[1]),
                new ByteArrayInputStream(new byte[StudioIblAssets.BLUR_BYTES]));
    }

    @Test(expected = IOException.class) public void rejectsOversizedAsset() throws Exception {
        StudioIblAssets.load(new ByteArrayInputStream(new byte[StudioIblAssets.SHARP_BYTES]),
                new ByteArrayInputStream(new byte[StudioIblAssets.BLUR_BYTES + 1]));
    }
}
