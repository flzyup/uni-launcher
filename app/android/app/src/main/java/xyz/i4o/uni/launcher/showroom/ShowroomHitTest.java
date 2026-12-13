package xyz.i4o.uni.launcher.showroom;

/**
 * Pure-Java 3D raycast hit-testing against {@link CarMesh} parts using the
 * live OpenGL camera ({@code viewProj}) and per-group hinge matrices
 * ({@code partModels}). Keeps long-press picking exact without reading pixels
 * back from the GPU.
 */
final class ShowroomHitTest {
    private static final float EPS = 1e-6f;

    private ShowroomHitTest() {}

    /**
     * Tests whether normalized screen point {@code (normX, normY)} in
     * {@code [0, 1] x [0, 1]} (top-left origin, matching Flutter local coordinates)
     * intersects any triangle of {@code mesh}.
     */
    static boolean hitTest(float[] viewProj, float[][] partModels, CarMesh mesh, float normX, float normY) {
        if (viewProj == null || viewProj.length < 16 || partModels == null || mesh == null) return false;
        if (normX < 0f || normX > 1f || normY < 0f || normY > 1f) return false;

        float[] invVp = new float[16];
        if (!invert4x4(viewProj, invVp)) return false;

        float ndcX = normX * 2f - 1f;
        float ndcY = 1f - normY * 2f;
        float[] nearWorld = new float[3];
        float[] farWorld = new float[3];
        if (!unproject(invVp, ndcX, ndcY, -1f, nearWorld)) return false;
        if (!unproject(invVp, ndcX, ndcY, 1f, farWorld)) return false;

        float dirX = farWorld[0] - nearWorld[0];
        float dirY = farWorld[1] - nearWorld[1];
        float dirZ = farWorld[2] - nearWorld[2];
        float len = (float) Math.sqrt(dirX * dirX + dirY * dirY + dirZ * dirZ);
        if (len < EPS) return false;
        dirX /= len;
        dirY /= len;
        dirZ /= len;

        int groups = Math.min(partModels.length, CarMesh.GROUP_COUNT);
        float[][] localOrigins = new float[groups][];
        float[][] localDirs = new float[groups][];
        float[] invModel = new float[16];

        float[] v0 = new float[3];
        float[] v1 = new float[3];
        float[] v2 = new float[3];

        for (CarMesh.Part part : mesh.parts) {
            int g = part.group;
            if (g < 0 || g >= groups || partModels[g] == null || partModels[g].length < 16) continue;
            if (localOrigins[g] == null) {
                if (!invert4x4(partModels[g], invModel)) {
                    localOrigins[g] = new float[0];
                    continue;
                }
                float[] lo = new float[3];
                float[] ld = new float[3];
                transformPoint(invModel, nearWorld[0], nearWorld[1], nearWorld[2], lo);
                transformVector(invModel, dirX, dirY, dirZ, ld);
                localOrigins[g] = lo;
                localDirs[g] = ld;
            }
            if (localOrigins[g].length == 0) continue;

            float[] lo = localOrigins[g];
            float[] ld = localDirs[g];
            if (!intersectsAabb(lo[0], lo[1], lo[2], ld[0], ld[1], ld[2],
                    part.minX, part.minY, part.minZ, part.maxX, part.maxY, part.maxZ)) {
                continue;
            }
            for (int idx = 0; idx + 2 < part.indexCount; idx += 3) {
                int i0 = part.indices.getShort(idx * 2) & 0xFFFF;
                int i1 = part.indices.getShort((idx + 1) * 2) & 0xFFFF;
                int i2 = part.indices.getShort((idx + 2) * 2) & 0xFFFF;
                if (i0 >= part.vertexCount || i1 >= part.vertexCount || i2 >= part.vertexCount) continue;
                mesh.vertexPosition(part, i0, v0);
                mesh.vertexPosition(part, i1, v1);
                mesh.vertexPosition(part, i2, v2);
                if (intersectsTriangle(lo[0], lo[1], lo[2], ld[0], ld[1], ld[2], v0, v1, v2)) {
                    return true;
                }
            }
        }
        return false;
    }

    static boolean intersectsAabb(
            float ox, float oy, float oz,
            float dx, float dy, float dz,
            float minX, float minY, float minZ,
            float maxX, float maxY, float maxZ) {
        float tMin = 0f;
        float tMax = Float.POSITIVE_INFINITY;

        if (Math.abs(dx) < EPS) {
            if (ox < minX || ox > maxX) return false;
        } else {
            float inv = 1f / dx;
            float t1 = (minX - ox) * inv;
            float t2 = (maxX - ox) * inv;
            if (t1 > t2) { float tmp = t1; t1 = t2; t2 = tmp; }
            tMin = Math.max(tMin, t1);
            tMax = Math.min(tMax, t2);
            if (tMin > tMax) return false;
        }

        if (Math.abs(dy) < EPS) {
            if (oy < minY || oy > maxY) return false;
        } else {
            float inv = 1f / dy;
            float t1 = (minY - oy) * inv;
            float t2 = (maxY - oy) * inv;
            if (t1 > t2) { float tmp = t1; t1 = t2; t2 = tmp; }
            tMin = Math.max(tMin, t1);
            tMax = Math.min(tMax, t2);
            if (tMin > tMax) return false;
        }

        if (Math.abs(dz) < EPS) {
            if (oz < minZ || oz > maxZ) return false;
        } else {
            float inv = 1f / dz;
            float t1 = (minZ - oz) * inv;
            float t2 = (maxZ - oz) * inv;
            if (t1 > t2) { float tmp = t1; t1 = t2; t2 = tmp; }
            tMin = Math.max(tMin, t1);
            tMax = Math.min(tMax, t2);
            if (tMin > tMax) return false;
        }
        return tMax >= tMin;
    }

    static boolean intersectsTriangle(
            float ox, float oy, float oz,
            float dx, float dy, float dz,
            float[] v0, float[] v1, float[] v2) {
        float e1x = v1[0] - v0[0], e1y = v1[1] - v0[1], e1z = v1[2] - v0[2];
        float e2x = v2[0] - v0[0], e2y = v2[1] - v0[1], e2z = v2[2] - v0[2];

        // h = dir x edge2
        float hx = dy * e2z - dz * e2y;
        float hy = dz * e2x - dx * e2z;
        float hz = dx * e2y - dy * e2x;
        float a = e1x * hx + e1y * hy + e1z * hz;
        if (Math.abs(a) < EPS) return false;

        float f = 1f / a;
        float sx = ox - v0[0], sy = oy - v0[1], sz = oz - v0[2];
        float u = f * (sx * hx + sy * hy + sz * hz);
        if (u < 0f || u > 1f) return false;

        // q = s x edge1
        float qx = sy * e1z - sz * e1y;
        float qy = sz * e1x - sx * e1z;
        float qz = sx * e1y - sy * e1x;
        float v = f * (dx * qx + dy * qy + dz * qz);
        if (v < 0f || u + v > 1f) return false;

        float t = f * (e2x * qx + e2y * qy + e2z * qz);
        return t > EPS;
    }

    private static boolean unproject(float[] invVp, float ndcX, float ndcY, float ndcZ, float[] out) {
        float x = invVp[0] * ndcX + invVp[4] * ndcY + invVp[8] * ndcZ + invVp[12];
        float y = invVp[1] * ndcX + invVp[5] * ndcY + invVp[9] * ndcZ + invVp[13];
        float z = invVp[2] * ndcX + invVp[6] * ndcY + invVp[10] * ndcZ + invVp[14];
        float w = invVp[3] * ndcX + invVp[7] * ndcY + invVp[11] * ndcZ + invVp[15];
        if (Math.abs(w) < 1e-7f) return false;
        float invW = 1f / w;
        out[0] = x * invW;
        out[1] = y * invW;
        out[2] = z * invW;
        return true;
    }

    private static void transformPoint(float[] m, float px, float py, float pz, float[] out) {
        out[0] = m[0] * px + m[4] * py + m[8] * pz + m[12];
        out[1] = m[1] * px + m[5] * py + m[9] * pz + m[13];
        out[2] = m[2] * px + m[6] * py + m[10] * pz + m[14];
    }

    private static void transformVector(float[] m, float vx, float vy, float vz, float[] out) {
        out[0] = m[0] * vx + m[4] * vy + m[8] * vz;
        out[1] = m[1] * vx + m[5] * vy + m[9] * vz;
        out[2] = m[2] * vx + m[6] * vy + m[10] * vz;
    }

    /** Inverts a column-major 4x4 matrix; returns false if singular. */
    static boolean invert4x4(float[] m, float[] inv) {
        float m0 = m[0], m1 = m[1], m2 = m[2], m3 = m[3];
        float m4 = m[4], m5 = m[5], m6 = m[6], m7 = m[7];
        float m8 = m[8], m9 = m[9], m10 = m[10], m11 = m[11];
        float m12 = m[12], m13 = m[13], m14 = m[14], m15 = m[15];

        float b00 = m0 * m5 - m1 * m4;
        float b01 = m0 * m6 - m2 * m4;
        float b02 = m0 * m7 - m3 * m4;
        float b03 = m1 * m6 - m2 * m5;
        float b04 = m1 * m7 - m3 * m5;
        float b05 = m2 * m7 - m3 * m6;
        float b06 = m8 * m13 - m9 * m12;
        float b07 = m8 * m14 - m10 * m12;
        float b08 = m8 * m15 - m11 * m12;
        float b09 = m9 * m14 - m10 * m13;
        float b10 = m9 * m15 - m11 * m13;
        float b11 = m10 * m15 - m11 * m14;

        float det = b00 * b11 - b01 * b10 + b02 * b09 + b03 * b08 - b04 * b07 + b05 * b06;
        if (Math.abs(det) < 1e-12f) return false;
        float invDet = 1f / det;

        inv[0] = (m5 * b11 - m6 * b10 + m7 * b09) * invDet;
        inv[1] = (-m1 * b11 + m2 * b10 - m3 * b09) * invDet;
        inv[2] = (m13 * b05 - m14 * b04 + m15 * b03) * invDet;
        inv[3] = (-m9 * b05 + m10 * b04 - m11 * b03) * invDet;
        inv[4] = (-m4 * b11 + m6 * b08 - m7 * b07) * invDet;
        inv[5] = (m0 * b11 - m2 * b08 + m3 * b07) * invDet;
        inv[6] = (-m12 * b05 + m14 * b02 - m15 * b01) * invDet;
        inv[7] = (m8 * b05 - m10 * b02 + m11 * b01) * invDet;
        inv[8] = (m4 * b10 - m5 * b08 + m7 * b06) * invDet;
        inv[9] = (-m0 * b10 + m1 * b08 - m3 * b06) * invDet;
        inv[10] = (m12 * b04 - m13 * b02 + m15 * b00) * invDet;
        inv[11] = (-m8 * b04 + m9 * b02 - m11 * b00) * invDet;
        inv[12] = (-m4 * b09 + m5 * b07 - m6 * b06) * invDet;
        inv[13] = (m0 * b09 - m1 * b07 + m2 * b06) * invDet;
        inv[14] = (-m12 * b03 + m13 * b01 - m14 * b00) * invDet;
        inv[15] = (m8 * b03 - m9 * b01 + m10 * b00) * invDet;
        return true;
    }
}
