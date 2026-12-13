package xyz.i4o.uni.launcher.showroom;

import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertTrue;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.zip.GZIPOutputStream;
import org.junit.Test;

public class ShowroomHitTestTest {
    private static byte[] buildBoxMesh() throws Exception {
        ByteBuffer raw = ByteBuffer.allocate(512).order(ByteOrder.LITTLE_ENDIAN);
        raw.put((byte) 'L').put((byte) 'N').put((byte) 'K').put((byte) '1');
        raw.putInt(2); // version
        // center (0, 0.5, 0), half (1, 0.5, 2)
        raw.putFloat(0f).putFloat(0.5f).putFloat(0f);
        raw.putFloat(1f).putFloat(0.5f).putFloat(2f);
        raw.putInt(0); // pivotCount
        raw.putInt(1); // partCount
        raw.put((byte) CarMesh.PAINT);
        raw.put((byte) CarMesh.GROUP_BODY);
        raw.putShort((short) 0);
        raw.putInt(4); // vertexCount: front quad in z = 0 plane
        raw.putInt(6); // indexCount
        // vertices: (-1,-1,0), (1,-1,0), (1,1,0), (-1,1,0)
        short[][] coords = {
            {-32767, -32767, 0},
            { 32767, -32767, 0},
            { 32767,  32767, 0},
            {-32767,  32767, 0},
        };
        for (short[] c : coords) {
            raw.putShort(c[0]).putShort(c[1]).putShort(c[2]).putShort((short) 0);
            raw.putInt(0); // normal
        }
        raw.putShort((short) 0).putShort((short) 1).putShort((short) 2);
        raw.putShort((short) 0).putShort((short) 2).putShort((short) 3);

        ByteArrayOutputStream gz = new ByteArrayOutputStream();
        try (GZIPOutputStream out = new GZIPOutputStream(gz)) {
            out.write(raw.array(), 0, raw.position());
        }
        return gz.toByteArray();
    }

    private static float[] identity4x4() {
        return new float[] {
            1, 0, 0, 0,
            0, 1, 0, 0,
            0, 0, 1, 0,
            0, 0, 0, 1,
        };
    }

    /** Perspective projection with camera at (0, 0.5, 5) looking at (0, 0.5, 0). */
    private static float[] cameraViewProj() {
        // Simple frustum: aspect = 2, fovY = 30 deg, camera translated by (0, -0.5, -5)
        float f = (float) (1.0 / Math.tan(Math.toRadians(15.0)));
        float aspect = 2f;
        float near = 1f, far = 20f;
        float[] proj = new float[] {
            f / aspect, 0, 0, 0,
            0, f, 0, 0,
            0, 0, (far + near) / (near - far), -1,
            0, 0, (2f * far * near) / (near - far), 0,
        };
        float[] view = new float[] {
            1, 0, 0, 0,
            0, 1, 0, 0,
            0, 0, 1, 0,
            0, -0.5f, -5f, 1,
        };
        return mul4x4(proj, view);
    }

    private static float[] mul4x4(float[] a, float[] b) {
        float[] r = new float[16];
        for (int col = 0; col < 4; col++) {
            for (int row = 0; row < 4; row++) {
                r[col * 4 + row] =
                        a[0 * 4 + row] * b[col * 4 + 0]
                                + a[1 * 4 + row] * b[col * 4 + 1]
                                + a[2 * 4 + row] * b[col * 4 + 2]
                                + a[3 * 4 + row] * b[col * 4 + 3];
            }
        }
        return r;
    }

    @Test
    public void hitTestDetectsModelAndRejectsEmptySpace() throws Exception {
        CarMesh mesh = CarMesh.load(new ByteArrayInputStream(buildBoxMesh()));
        float[] vp = cameraViewProj();
        float[][] partModels = new float[CarMesh.GROUP_COUNT][];
        for (int g = 0; g < CarMesh.GROUP_COUNT; g++) {
            partModels[g] = identity4x4();
        }

        // Center hits the mesh quad; outer corners miss into empty studio backdrop.
        assertTrue(ShowroomHitTest.hitTest(vp, partModels, mesh, 0.5f, 0.5f));
        assertFalse(ShowroomHitTest.hitTest(vp, partModels, mesh, 0.05f, 0.05f));
        assertFalse(ShowroomHitTest.hitTest(vp, partModels, mesh, 0.95f, 0.95f));
        assertFalse(ShowroomHitTest.hitTest(vp, partModels, mesh, -0.1f, 0.5f));
    }

    @Test
    public void realCarAssetPrecomputesPartAabbsAndRespondsToRaycast() throws Exception {
        File asset = new File("app/src/main/assets/showroom/lynk_co_05.lnk1");
        if (!asset.exists()) {
            asset = new File("lynk-launcher/app/src/main/assets/showroom/lynk_co_05.lnk1");
        }
        if (!asset.exists()) return;

        CarMesh mesh;
        try (FileInputStream in = new FileInputStream(asset)) {
            mesh = CarMesh.load(in);
        }
        assertTrue(mesh.parts.length > 0);
        for (CarMesh.Part p : mesh.parts) {
            assertTrue(p.maxX >= p.minX);
            assertTrue(p.maxY >= p.minY);
            assertTrue(p.maxZ >= p.minZ);
        }

        float[] vp = cameraViewProj();
        float[][] partModels = new float[CarMesh.GROUP_COUNT][];
        for (int g = 0; g < CarMesh.GROUP_COUNT; g++) {
            partModels[g] = identity4x4();
        }
        // Center ray hits the car body; top-left corner hits empty sky/studio backdrop.
        assertTrue(ShowroomHitTest.hitTest(vp, partModels, mesh, 0.5f, 0.5f));
        assertFalse(ShowroomHitTest.hitTest(vp, partModels, mesh, 0.02f, 0.02f));
    }
}
