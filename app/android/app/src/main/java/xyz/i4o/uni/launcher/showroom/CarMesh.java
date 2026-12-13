package xyz.i4o.uni.launcher.showroom;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.zip.GZIPInputStream;

/**
 * 车模网格：由 tools/showroom/build_car_mesh.py 从白模离线生成。
 *
 * <p>格式（gzip 后小端）：{@code "LNK1"}、版本、包围盒中心与半长（各 3×f32）、
 * 部件数；每个部件为材质号、顶点数、索引数，接着是交错顶点（int16 x/y/z/0 归一化坐标 +
 * int8 法线 x/y/z/0，共 12 字节）与 uint16 索引（按 4 字节对齐）。没有贴图，
 * 材质全部在着色器里按材质号程序化生成。
 */
final class CarMesh {
    static final int PAINT = 0, GLASS = 1, TRIM = 2, CHROME = 3, TIRE = 4, RIM = 5,
            HEADLIGHT = 6, TAILLIGHT = 7, GLOSS = 8, INTERIOR = 9, LENS = 10;
    static final int GROUP_BODY = 0, GROUP_LF_DOOR = 1, GROUP_RF_DOOR = 2,
            GROUP_LB_DOOR = 3, GROUP_RB_DOOR = 4, GROUP_TRUNK = 5;
    static final int GROUP_COUNT = 6;
    static final int AXIS_NONE = 0, AXIS_X = 1, AXIS_Y = 2;
    static final int STRIDE = 12;

    static final class Pivot {
        float px, py, pz;
        int axis;
        float maxDeg;
    }

    static final class Part {
        int material, group, vertexCount, indexCount;
        float minX, minY, minZ, maxX, maxY, maxZ;
        ByteBuffer vertices, indices;
    }

    final float[] center = new float[3], half = new float[3];
    final Pivot[] pivots;
    final Part[] parts;
    final int triangles;

    private CarMesh(Pivot[] pivots, Part[] parts, int triangles) {
        this.pivots = pivots;
        this.parts = parts;
        this.triangles = triangles;
    }

    static CarMesh load(InputStream raw) throws IOException {
        ByteArrayOutputStream out = new ByteArrayOutputStream(2 << 20);
        try (InputStream in = new GZIPInputStream(raw, 1 << 16)) {
            byte[] chunk = new byte[1 << 16];
            for (int n; (n = in.read(chunk)) > 0; ) out.write(chunk, 0, n);
        }
        ByteBuffer data = ByteBuffer.wrap(out.toByteArray()).order(ByteOrder.LITTLE_ENDIAN);
        if (data.remaining() < 36 || data.get() != 'L' || data.get() != 'N' || data.get() != 'K' || data.get() != '1')
            throw new IOException("Invalid car mesh");
        int version = data.getInt();
        if (version != 1 && version != 2) throw new IOException("Unsupported car mesh version: " + version);
        float[] center = new float[3], half = new float[3];
        for (int i = 0; i < 3; i++) center[i] = data.getFloat();
        for (int i = 0; i < 3; i++) half[i] = data.getFloat();
        Pivot[] pivots = new Pivot[GROUP_COUNT];
        for (int i = 0; i < GROUP_COUNT; i++) pivots[i] = new Pivot();
        if (version >= 2) {
            int pivotCount = data.getInt();
            if (pivotCount < 0 || pivotCount > 32) throw new IOException("Invalid pivot count");
            for (int i = 0; i < pivotCount; i++) {
                float px = data.getFloat();
                float py = data.getFloat();
                float pz = data.getFloat();
                int axis = data.get() & 0xff;
                data.position(data.position() + 3);
                float maxDeg = data.getFloat();
                if (i < GROUP_COUNT) {
                    pivots[i].px = px;
                    pivots[i].py = py;
                    pivots[i].pz = pz;
                    pivots[i].axis = axis;
                    pivots[i].maxDeg = maxDeg;
                }
            }
        }
        int count = data.getInt();
        if (count < 1 || count > 256) throw new IOException("Invalid part count");
        Part[] parts = new Part[count];
        int triangles = 0;
        for (int i = 0; i < count; i++) {
            Part part = new Part();
            part.material = data.get() & 0xff;
            part.group = version >= 2 ? (data.get() & 0xff) : GROUP_BODY;
            if (part.group >= GROUP_COUNT) part.group = GROUP_BODY;
            data.position(data.position() + 2);
            part.vertexCount = data.getInt();
            part.indexCount = data.getInt();
            if (part.vertexCount < 1 || part.vertexCount > 65535 || part.indexCount < 3
                    || part.indexCount % 3 != 0)
                throw new IOException("Invalid part");
            part.vertices = slice(data, part.vertexCount * STRIDE);
            part.indices = slice(data, part.indexCount * 2);
            if ((part.indexCount & 1) == 1) data.position(data.position() + 2);
            triangles += part.indexCount / 3;
            parts[i] = part;
        }
        CarMesh mesh = new CarMesh(pivots, parts, triangles);
        System.arraycopy(center, 0, mesh.center, 0, 3);
        System.arraycopy(half, 0, mesh.half, 0, 3);
        for (Part part : parts) {
            part.minX = Float.POSITIVE_INFINITY;
            part.minY = Float.POSITIVE_INFINITY;
            part.minZ = Float.POSITIVE_INFINITY;
            part.maxX = Float.NEGATIVE_INFINITY;
            part.maxY = Float.NEGATIVE_INFINITY;
            part.maxZ = Float.NEGATIVE_INFINITY;
            for (int v = 0; v < part.vertexCount; v++) {
                int base = v * STRIDE;
                float x = center[0] + decodeShortNorm(part.vertices.getShort(base)) * half[0];
                float y = center[1] + decodeShortNorm(part.vertices.getShort(base + 2)) * half[1];
                float z = center[2] + decodeShortNorm(part.vertices.getShort(base + 4)) * half[2];
                if (x < part.minX) part.minX = x;
                if (y < part.minY) part.minY = y;
                if (z < part.minZ) part.minZ = z;
                if (x > part.maxX) part.maxX = x;
                if (y > part.maxY) part.maxY = y;
                if (z > part.maxZ) part.maxZ = z;
            }
        }
        return mesh;
    }

    static float decodeShortNorm(short s) {
        float v = s / 32767f;
        return v < -1f ? -1f : v;
    }

    void vertexPosition(Part part, int vertexIndex, float[] out) {
        int base = vertexIndex * STRIDE;
        out[0] = center[0] + decodeShortNorm(part.vertices.getShort(base)) * half[0];
        out[1] = center[1] + decodeShortNorm(part.vertices.getShort(base + 2)) * half[1];
        out[2] = center[2] + decodeShortNorm(part.vertices.getShort(base + 4)) * half[2];
    }

    private static ByteBuffer slice(ByteBuffer data, int length) throws IOException {
        if (length > data.remaining()) throw new IOException("Truncated car mesh");
        ByteBuffer direct = ByteBuffer.allocateDirect(length).order(ByteOrder.nativeOrder());
        ByteBuffer view = data.duplicate();
        view.limit(view.position() + length);
        direct.put(view);
        direct.position(0);
        data.position(data.position() + length);
        return direct;
    }
}
