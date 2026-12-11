#!/usr/bin/env python3
"""CarMesh (.lnk1) 离线预览：纯 numpy + Pillow 软件光栅化，无需车机 / OpenGL。

用法:
  python3 tools/showroom/preview_lnk1.py \
      app/android/app/src/main/assets/showroom/lynk_co_01.lnk1 \
      --out /tmp/car_preview.png [--yaw -0.64] [--paint 0x505050]

默认机位与 ShowroomRenderer 的首帧一致（yaw=-0.64, pitch=0.088, zoom=1.32），
用画家算法（按三角形重心深度从远到近）+ Lambert 光照 + 烘焙 AO 出图，
用来在没有车机时检查车体轮廓、分件缺失、轮毂 z-fighting、车漆覆盖与开门枢轴。
"""
import argparse
import gzip
import math
import os
import struct

import numpy as np
from PIL import Image, ImageDraw

STRIDE = 12
GROUP_COUNT = 6
GROUP_NAMES = ["Body", "LFDoor", "RFDoor", "LBDoor", "RBDoor", "Trunk"]

# 与 ShowroomRenderer.material() 的基色近似（sRGB 观感值，非线性光）
BASE_COLORS = {
    0: (0.32, 0.37, 0.33),   # PAINT  (由 --paint 覆盖)
    1: (0.06, 0.07, 0.09),   # GLASS  深熏黑隐私玻璃
    2: (0.10, 0.10, 0.11),   # TRIM   哑光黑塑
    3: (0.72, 0.75, 0.80),   # CHROME 镀铬
    4: (0.06, 0.06, 0.07),   # TIRE   轮胎
    5: (0.56, 0.59, 0.63),   # RIM    轮辋
    6: (0.58, 0.63, 0.70),   # HEADLIGHT
    7: (0.38, 0.05, 0.05),   # TAILLIGHT
    8: (0.04, 0.045, 0.055), # GLOSS  钢琴黑
    9: (0.13, 0.13, 0.14),   # INTERIOR
    10: (0.26, 0.31, 0.36),  # LENS
}


def load_mesh(path):
    raw = gzip.open(path, "rb").read()
    off = 0
    assert raw[:4] == b"LNK1", "not a LNK1"
    off = 4
    version = struct.unpack_from("<I", raw, off)[0]
    off += 4
    center = np.array(struct.unpack_from("<3f", raw, off), dtype=np.float64)
    off += 12
    half = np.array(struct.unpack_from("<3f", raw, off), dtype=np.float64)
    off += 12
    pivots = []
    if version >= 2:
        pc = struct.unpack_from("<I", raw, off)[0]
        off += 4
        for _ in range(pc):
            px, py, pz = struct.unpack_from("<3f", raw, off)
            off += 12
            axis = raw[off]
            off += 4
            max_deg = struct.unpack_from("<f", raw, off)[0]
            off += 4
            pivots.append((px, py, pz, axis, max_deg))
    n = struct.unpack_from("<I", raw, off)[0]
    off += 4
    parts = []
    for _ in range(n):
        mat, group = struct.unpack_from("<BB", raw, off)
        off += 4
        vc, ic = struct.unpack_from("<II", raw, off)
        off += 8
        vbytes = raw[off: off + vc * STRIDE]
        off += vc * STRIDE
        ibytes = raw[off: off + ic * 2]
        off += ic * 2
        if ic & 1:
            off += 2
        interleaved = np.frombuffer(vbytes, dtype=np.uint8).reshape(vc, STRIDE)
        qpos = interleaved[:, 0:6].copy().view("<i2").reshape(vc, 3).astype(np.float64)
        verts = center + qpos / 32767.0 * half
        nrms = interleaved[:, 8:11].copy().view("i1").astype(np.float64) / 127.0
        ao = interleaved[:, 11].copy().view("i1").astype(np.float64).clip(0, 127) / 127.0
        faces = np.frombuffer(ibytes, dtype="<u2").reshape(-1, 3).astype(np.int64)
        parts.append(dict(mat=mat, group=group, verts=verts, nrms=nrms, ao=ao, faces=faces))
    return dict(center=center, half=half, pivots=pivots, parts=parts)


def rotate_y(v, deg):
    a = math.radians(deg)
    c, s = math.cos(a), math.sin(a)
    r = np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]])
    return v @ r.T


def hinge_rotate(v, pivot, axis, deg):
    a = math.radians(deg)
    c, s = math.cos(a), math.sin(a)
    p = np.asarray(pivot, dtype=np.float64)
    d = v - p
    if axis == 1:  # X
        d = np.stack([d[:, 0], c * d[:, 1] - s * d[:, 2], s * d[:, 1] + c * d[:, 2]], axis=1)
    elif axis == 2:  # Y
        d = np.stack([c * d[:, 0] + s * d[:, 2], d[:, 1], -s * d[:, 0] + c * d[:, 2]], axis=1)
    return d + p


def look_at(eye, target, up=(0.0, 1.0, 0.0)):
    f = np.asarray(target) - np.asarray(eye)
    f /= np.linalg.norm(f)
    u = np.asarray(up, dtype=np.float64)
    s = np.cross(f, u)
    s /= np.linalg.norm(s)
    u = np.cross(s, f)
    m = np.eye(4)
    m[0, :3] = s
    m[1, :3] = u
    m[2, :3] = -f
    m[:3, 3] = -np.array([np.dot(s, eye), np.dot(u, eye), np.dot(-f, eye)])
    return m


def perspective(fov_y, aspect, near, far):
    t = 1.0 / math.tan(math.radians(fov_y) / 2)
    m = np.zeros((4, 4))
    m[0, 0] = t / aspect
    m[1, 1] = t
    m[2, 2] = (far + near) / (near - far)
    m[2, 3] = 2 * far * near / (near - far)
    m[3, 2] = -1
    return m


def render(mesh, width=1000, height=560, yaw=-0.64, pitch=0.088, zoom=1.32,
           paint_hex=0x505050, open_groups=(), exposure=1.7):
    center, half = mesh["center"], mesh["half"]
    floor_y = center[1] - half[1]
    car_height = half[1] * 2
    foot_l = half[2]

    fov_y = 26.0
    tan_y = math.tan(math.radians(fov_y / 2))
    aspect = width / height
    need_y = car_height * 1.05
    need_x = foot_l * 2.35
    dist = max(need_y / tan_y, need_x / (tan_y * aspect)) / zoom
    cy = car_height * 0.34
    eye = np.array([0.0, cy + math.sin(pitch) * dist, math.cos(pitch) * dist])
    pan_x = -0.48 / zoom
    shift_x = pan_x
    look_y = cy * 0.96
    view = look_at(eye + np.array([shift_x, 0, 0]), (shift_x, look_y, 0))
    proj = perspective(fov_y, aspect, max(1.2, dist - 3.6), dist + 4.2)
    vp = proj @ view

    colors = dict(BASE_COLORS)
    colors[0] = ((paint_hex >> 16 & 255) / 255.0,
                 (paint_hex >> 8 & 255) / 255.0,
                 (paint_hex & 255) / 255.0)
    light = np.array([-0.45, 0.8, 0.4])
    light /= np.linalg.norm(light)

    img = Image.new("RGB", (width, height), (18, 20, 24))
    draw = ImageDraw.Draw(img)

    tris = []  # (depth, polygon_points, rgb)
    for part in mesh["parts"]:
        v = part["verts"].copy()
        n = part["nrms"].copy()
        g = part["group"]
        if g in open_groups and g < len(mesh["pivots"]):
            px, py, pz, axis, max_deg = mesh["pivots"][g]
            v = hinge_rotate(v, (px, py, pz), axis, max_deg)
            n = hinge_rotate(n, (0, 0, 0), axis, max_deg) if axis else n
        # 模型变换：先平移到地面居中，再绕 Y 转（与 ShowroomRenderer 一致）
        v = rotate_y(v - np.array([center[0], floor_y, center[2]]), math.degrees(yaw))
        n = rotate_y(n, math.degrees(yaw))
        f = part["faces"]
        p0, p1, p2 = v[f[:, 0]], v[f[:, 1]], v[f[:, 2]]
        # 背面剔除（视空间）
        face_n = np.cross(p1 - p0, p2 - p0)
        centroid = (p0 + p1 + p2) / 3.0
        facing = np.einsum("ij,ij->i", face_n, eye - centroid)
        keep = facing > 0
        p0, p1, p2, f = p0[keep], p1[keep], p2[keep], f[keep]
        if len(f) == 0:
            continue
        # 投影
        def project(pts):
            h = np.concatenate([pts, np.ones((len(pts), 1))], axis=1) @ vp.T
            w = h[:, 3]
            ok = w > 1e-6
            ndc = np.zeros_like(h[:, :3])
            ndc[ok] = h[ok, :3] / w[ok, None]
            sx = (ndc[:, 0] + 1) * 0.5 * width
            sy = (1 - ndc[:, 1]) * 0.5 * height
            return np.stack([sx, sy, w], axis=1), ok
        s0, ok0 = project(p0)
        s1, ok1 = project(p1)
        s2, ok2 = project(p2)
        valid = ok0 & ok1 & ok2
        # 屏幕外粗剔除
        valid &= ~((s0[:, 0] < -50) & (s1[:, 0] < -50) & (s2[:, 0] < -50))
        valid &= ~((s0[:, 0] > width + 50) & (s1[:, 0] > width + 50) & (s2[:, 0] > width + 50))
        valid &= ~((s0[:, 1] < -50) & (s1[:, 1] < -50) & (s2[:, 1] < -50))
        valid &= ~((s0[:, 1] > height + 50) & (s1[:, 1] > height + 50) & (s2[:, 1] > height + 50))
        s0, s1, s2, f = s0[valid], s1[valid], s2[valid], f[valid]
        p0, p1, p2 = p0[valid], p1[valid], p2[valid]
        if len(f) == 0:
            continue
        # 光照：顶点法线平均 + AO
        vn = (n[f[:, 0]] + n[f[:, 1]] + n[f[:, 2]]) / 3.0
        vn /= np.maximum(np.linalg.norm(vn, axis=1, keepdims=True), 1e-9)
        lam = 0.28 + 0.72 * np.clip(vn @ light, 0, 1)
        ao = (part["ao"][f[:, 0]] + part["ao"][f[:, 1]] + part["ao"][f[:, 2]]) / 3.0
        base = np.array(colors[part["mat"]], dtype=np.float64)
        shade = (0.45 + 0.55 * ao)[:, None] * lam[:, None]
        # 车机端有 HDR 棚拍 IBL + uExposure，离线预览补一档曝光才看得清深色漆与轮毂
        rgb = np.clip(base[None, :] * shade * exposure, 0, 1)
        # 玻璃/灯罩轻微提亮以便看清轮廓
        if part["mat"] in (1, 10):
            rgb = np.clip(rgb + 0.06, 0, 1)
        depth = (p0[:, 2] * 0 + (s0[:, 2] + s1[:, 2] + s2[:, 2]) / 3.0)
        poly = np.stack([s0[:, :2], s1[:, :2], s2[:, :2]], axis=1)
        for i in range(len(f)):
            area = abs((poly[i, 1, 0] - poly[i, 0, 0]) * (poly[i, 2, 1] - poly[i, 0, 1])
                       - (poly[i, 2, 0] - poly[i, 0, 0]) * (poly[i, 1, 1] - poly[i, 0, 1]))
            if area < 0.35:
                continue
            c = tuple(int(round(x * 255)) for x in rgb[i])
            tris.append((float(depth[i]), [tuple(poly[i, 0]), tuple(poly[i, 1]), tuple(poly[i, 2])], c))

    tris.sort(key=lambda t: -t[0])  # 远 -> 近
    for _, pts, c in tris:
        draw.polygon(pts, fill=c)
    return img, len(tris)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("mesh", nargs="?", default="app/android/app/src/main/assets/showroom/lynk_co_01.lnk1")
    ap.add_argument("--out", default="/tmp/lnk1_preview.png")
    ap.add_argument("--width", type=int, default=1100)
    ap.add_argument("--height", type=int, default=620)
    ap.add_argument("--yaw", type=float, default=-0.64)
    ap.add_argument("--pitch", type=float, default=0.088)
    ap.add_argument("--zoom", type=float, default=1.32)
    ap.add_argument("--paint", default="0x505050")
    ap.add_argument("--open-groups", default="", help="逗号分隔，如 LFDoor,Trunk")
    ap.add_argument("--exposure", type=float, default=1.7, help="离线补光，对齐车机 HDR 观感")
    args = ap.parse_args()
    mesh = load_mesh(args.mesh)
    opens = []
    for name in filter(None, args.open_groups.split(",")):
        if name in GROUP_NAMES:
            opens.append(GROUP_NAMES.index(name))
    img, count = render(mesh, args.width, args.height, args.yaw, args.pitch, args.zoom,
                        int(args.paint, 0), opens, args.exposure)
    os.makedirs(os.path.dirname(args.out) or ".", exist_ok=True)
    img.save(args.out)
    print(f"{args.out}: {args.width}x{args.height}, {count} tris drawn, "
          f"triangles={sum(len(p['faces']) for p in mesh['parts'])}")


if __name__ == "__main__":
    main()
