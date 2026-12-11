#!/usr/bin/env python3
"""将白模 GLB + 人工标注配置 (lynkco01_config.json) 离线过滤、减面并量化打包成 CarMesh (.lnk1)。

用法:
  python3 tools/showroom/build_car_mesh.py lynk__co_01.glb \
      app/android/app/src/main/assets/showroom/lynk_co_01.lnk1 \
      lynkco01_config.json
"""
import gzip
import json
import os
import re
import struct
import sys
from collections import defaultdict

try:
    import fast_simplification
except ImportError:
    fast_simplification = None
import numpy as np

from glb import Glb

# 与 CarMesh.java 常量一一对应
PAINT = 0
GLASS = 1
TRIM = 2
CHROME = 3
TIRE = 4
RIM = 5
HEADLIGHT = 6
TAILLIGHT = 7
GLOSS = 8
INTERIOR = 9
LENS = 10

GROUP_NAMES = ["Body", "LFDoor", "RFDoor", "LBDoor", "RBDoor", "Trunk"]
GROUP_IDS = {name: i for i, name in enumerate(GROUP_NAMES)}
AXIS_IDS = {"none": 0, "x": 1, "y": 2}

TAG_TO_MAT = {
    "paint": PAINT,
    "glass": GLASS,
    "trim_matte": TRIM,
    "chrome": CHROME,
    "tire": TIRE,
    "rim": RIM,
    "light_front": HEADLIGHT,
    "light_rear": TAILLIGHT,
    "trim_gloss": GLOSS,
    "interior": INTERIOR,
}

MAT_NAMES = {
    PAINT: "PAINT",
    GLASS: "GLASS",
    TRIM: "TRIM",
    CHROME: "CHROME",
    TIRE: "TIRE",
    RIM: "RIM",
    HEADLIGHT: "HEADLIGHT",
    TAILLIGHT: "TAILLIGHT",
    GLOSS: "GLOSS",
    INTERIOR: "INTERIOR",
    LENS: "LENS",
}

# 过滤 gr02 与 hide 件后的各材质保留比例（外观高保真，内饰轻量化）
TARGET_RATIO = {
    PAINT: 0.72,
    GLASS: 0.90,
    TRIM: 0.45,
    CHROME: 0.65,
    TIRE: 0.65,
    RIM: 0.42,
    HEADLIGHT: 0.75,
    TAILLIGHT: 0.75,
    GLOSS: 0.55,
    INTERIOR: 0.12,
}


def sanitize_three_name(name: str) -> str:
    """对齐 Three.js PropertyBinding.sanitizeNodeName 规则。"""
    return re.sub(r"[\.\[\]:/]", "", name or "unnamed").replace(" ", "_")


def classify(base: str, pos: np.ndarray, idx: np.ndarray) -> int:
    """按部件名与几何包围盒判断程序化材质号。"""
    tris = len(idx)
    mn = pos.min(axis=0)
    mx = pos.max(axis=0)

    if base.startswith("Int"):
        return INTERIOR

    if base.startswith("light"):
        return HEADLIGHT

    if base.startswith("Sunproof"):
        return GLASS if base in ("Sunproof_01", "Sunproof_02", "Sunproof_03") else TRIM

    if base.startswith(("BTires", "FTires")):
        # 外径约 0.58m 的是橡胶轮胎，内侧轮毂/辐条/刹车盘归为 RIM
        if mx[1] > 0.55 and mn[1] < 0.03:
            return TIRE
        return RIM

    if base.startswith("Trunk"):
        if base in ("Trunk_04",):
            return GLASS
        if base in ("Trunk_06", "Trunk_02"):
            return PAINT
        # 尾灯能量晶体灯带（z < -1.75, y 在 0.75~0.95 之间）
        if mn[1] >= 0.74 and mx[1] <= 0.96 and mx[2] <= -1.75:
            if base == "Trunk_25":
                return CHROME
            return TAILLIGHT
        if base in ("Trunk_01", "Trunk_03", "Trunk_08"):
            return GLOSS
        return TRIM

    if base.startswith(("LFDoor", "RFDoor", "LBDoor", "RBDoor")):
        # 车窗玻璃（40~60 面，y > 0.85）
        if 35 <= tris <= 70 and mn[1] > 0.84 and mx[1] > 1.25:
            return GLASS
        # 外门板主蒙皮
        if base.endswith("_08"):
            return PAINT
        # 后视镜外壳（最外侧 |x| > 0.88）
        if max(abs(mn[0]), abs(mx[0])) > 0.85:
            return PAINT if base.endswith("_03") else GLOSS
        # 门把手
        if 0.82 <= mn[1] <= 0.92 and mx[1] - mn[1] < 0.08 and max(abs(mn[0]), abs(mx[0])) > 0.72:
            return CHROME
        # 车门下防擦条
        if mx[1] < 0.34:
            return TRIM
        if mn[1] > 0.85:
            return GLOSS
        return TRIM

    if base.startswith("Ext"):
        # 前挡风玻璃
        if base == "Ext_12":
            return GLASS
        # 车身主蒙皮、引擎盖、车顶、鲨鱼鳍
        if base in ("Ext_08", "Ext_09", "Ext_01", "Ext_02", "Ext_04"):
            return PAINT
        # 前格栅/后尾灯饰条/镀铬饰件
        if base in ("Ext_25", "Ext_38", "Ext_54"):
            return CHROME
        # 尾灯两侧外延
        if mn[1] >= 0.66 and mx[1] <= 0.95 and mx[2] <= -1.55:
            return TAILLIGHT
        # 前大灯内腔
        if mn[1] >= 0.54 and mx[1] <= 0.92 and mn[2] >= 1.25:
            if base in ("Ext_17", "Ext_18", "Ext_20"):
                return HEADLIGHT
            return GLOSS
        if base in ("Ext_06", "Ext_39", "Ext_10"):
            return TRIM
        return GLOSS

    return TRIM


def compute_normals(verts: np.ndarray, faces: np.ndarray) -> np.ndarray:
    """面积加权顶点法线。"""
    v0 = verts[faces[:, 0]]
    v1 = verts[faces[:, 1]]
    v2 = verts[faces[:, 2]]
    fn = np.cross(v1 - v0, v2 - v0)
    nrm = np.zeros_like(verts, dtype=np.float64)
    np.add.at(nrm, faces[:, 0], fn)
    np.add.at(nrm, faces[:, 1], fn)
    np.add.at(nrm, faces[:, 2], fn)
    lens = np.linalg.norm(nrm, axis=1, keepdims=True)
    nrm = np.where(lens > 1e-12, nrm / np.maximum(lens, 1e-12), np.array([0.0, 1.0, 0.0]))
    return nrm.astype(np.float32)


def simplify_mesh(verts: np.ndarray, faces: np.ndarray, keep_ratio: float):
    """焊接重合顶点后做 QEM 减面，保持外观轮廓清晰。"""
    if len(faces) < 80 or keep_ratio >= 0.95:
        return verts.astype(np.float32), faces.astype(np.int32)

    # 量化到 0.2mm 焊接重复顶点，避免减面撕裂接缝
    q = np.round(verts * 5000.0).astype(np.int64)
    _, inv, counts = np.unique(q, axis=0, return_inverse=True, return_counts=True)
    w_verts = np.zeros((len(counts), 3), dtype=np.float64)
    np.add.at(w_verts, inv, verts)
    w_verts /= counts[:, None]
    w_faces = inv[faces]
    # 剔除退化三角形
    valid = (w_faces[:, 0] != w_faces[:, 1]) & (w_faces[:, 1] != w_faces[:, 2]) & (w_faces[:, 0] != w_faces[:, 2])
    w_faces = w_faces[valid]
    if len(w_faces) < 40:
        return w_verts.astype(np.float32), w_faces.astype(np.int32)

    if fast_simplification is not None:
        reduction = max(0.0, min(0.96, 1.0 - keep_ratio))
        try:
            out_v, out_f = fast_simplification.simplify(
                w_verts.astype(np.float32), w_faces.astype(np.int32), target_reduction=reduction
            )
            if len(out_f) >= 4:
                return out_v.astype(np.float32), out_f.astype(np.int32)
        except Exception:
            pass
        return w_verts.astype(np.float32), w_faces.astype(np.int32)

    # 无 fast_simplification 时的纯 numpy 体素聚类减面（内饰强减面，外观件高保真）
    if keep_ratio >= 0.40:
        return w_verts.astype(np.float32), w_faces.astype(np.int32)
    cell = 0.022 if keep_ratio <= 0.15 else 0.008
    vq = np.floor(w_verts / cell).astype(np.int64)
    _, vinv, vcnt = np.unique(vq, axis=0, return_inverse=True, return_counts=True)
    nv = np.zeros((len(vcnt), 3), dtype=np.float64)
    np.add.at(nv, vinv, w_verts)
    nv /= vcnt[:, None]
    nf = vinv[w_faces]
    ok = (nf[:, 0] != nf[:, 1]) & (nf[:, 1] != nf[:, 2]) & (nf[:, 0] != nf[:, 2])
    nf = nf[ok]
    if len(nf) < 4:
        return w_verts.astype(np.float32), w_faces.astype(np.int32)
    used, remap = np.unique(nf.ravel(), return_inverse=True)
    return nv[used].astype(np.float32), remap.reshape(-1, 3).astype(np.int32)


def split_chunks(verts: np.ndarray, nrms: np.ndarray, faces: np.ndarray, max_verts: int = 60000):
    """保证每个 Part 顶点数 <= 65535（uint16 索引限制）。"""
    if len(verts) <= max_verts:
        return [(verts, nrms, faces)]
    chunks = []
    # 按面分批，每批重新紧凑索引
    batch = max(1000, max_verts // 2)
    for start in range(0, len(faces), batch):
        sub_f = faces[start:start + batch]
        uniq, inv = np.unique(sub_f.ravel(), return_inverse=True)
        chunks.append((verts[uniq], nrms[uniq], inv.reshape(-1, 3)))
    return chunks


def _resolve_group(ancestors) -> int:
    for name in reversed(ancestors):
        if name in GROUP_IDS and name != "Body":
            return GROUP_IDS[name]
    return 0


def _resolve_grades(ancestors) -> set:
    grades = set()
    for name in ancestors:
        for m in re.findall(r"gr\d+", name, re.I):
            grades.add(m.lower())
    return grades


def compute_voxel_ao(all_verts: np.ndarray, all_nrms: np.ndarray, gmin: np.ndarray, gmax: np.ndarray) -> np.ndarray:
    """离线 3D 体素锥形环境光遮蔽（Voxel Cone AO）：
    将整车网格光栅化进 3D 占据体素网格，再沿每个顶点法线半球多尺度采样遮蔽度，
    自动压暗轮拱内侧、格栅凹槽、门缝、轮毂辐条深处与车底。纯 numpy 向量化实现。
    """
    cell = 0.045  # 4.5cm 体素分辨率
    pad = 0.25
    origin = gmin - pad
    dims = np.ceil((gmax - gmin + 2 * pad) / cell).astype(np.int32)
    nx, ny, nz = int(dims[0]), int(dims[1]), int(dims[2])

    # 1. 构建 3D 占据体素场（含地面 y <= 0 占据，自然产生车底/轮下暗角）
    grid = np.zeros((nx, ny, nz), dtype=np.float32)
    idx = np.floor((all_verts - origin) / cell).astype(np.int32)
    idx[:, 0] = np.clip(idx[:, 0], 0, nx - 1)
    idx[:, 1] = np.clip(idx[:, 1], 0, ny - 1)
    idx[:, 2] = np.clip(idx[:, 2], 0, nz - 1)
    grid[idx[:, 0], idx[:, 1], idx[:, 2]] = 1.0

    # 地面体素（y < 0.02m）设为半实心，产生自然接地遮蔽
    ground_y = int(np.clip(np.floor((0.01 - origin[1]) / cell), 0, ny - 1))
    grid[:, : ground_y + 1, :] = np.maximum(grid[:, : ground_y + 1, :], 0.85)

    def box_blur3d(arr: np.ndarray) -> np.ndarray:
        out = arr.copy()
        for axis in (0, 1, 2):
            p = np.pad(out, [(1, 1) if a == axis else (0, 0) for a in range(3)], mode="edge")
            sl0 = [slice(0, -2) if a == axis else slice(None) for a in range(3)]
            sl1 = [slice(1, -1) if a == axis else slice(None) for a in range(3)]
            sl2 = [slice(2, None) if a == axis else slice(None) for a in range(3)]
            out = (p[tuple(sl0)] + p[tuple(sl1)] + p[tuple(sl2)]) / 3.0
        return out

    # 多尺度模糊体素场（近场抓门缝/格栅/辐条，远场抓轮拱/底盘/车身大遮挡）
    mip1 = box_blur3d(grid)
    mip2 = box_blur3d(box_blur3d(mip1))
    mip3 = box_blur3d(box_blur3d(mip2))

    def sample(field: np.ndarray, pts: np.ndarray) -> np.ndarray:
        f = (pts - origin) / cell
        ix = np.clip(np.round(f[:, 0]).astype(np.int32), 0, nx - 1)
        iy = np.clip(np.round(f[:, 1]).astype(np.int32), 0, ny - 1)
        iz = np.clip(np.round(f[:, 2]).astype(np.int32), 0, nz - 1)
        return field[ix, iy, iz]

    # 2. 沿法线与偏上方向多步锥形采样遮蔽
    up = np.array([0.0, 1.0, 0.0], dtype=np.float32)
    n_up = all_nrms + up * 0.45
    n_up /= np.maximum(np.linalg.norm(n_up, axis=1, keepdims=True), 1e-6)

    occ = np.zeros(len(all_verts), dtype=np.float32)
    occ += sample(mip1, all_verts + all_nrms * 0.07) * 0.42
    occ += sample(mip2, all_verts + all_nrms * 0.14) * 0.36
    occ += sample(mip2, all_verts + n_up * 0.22) * 0.28
    occ += sample(mip3, all_verts + n_up * 0.38) * 0.24

    # 叠加车底高度衰减（轮胎内侧与底盘边缘自然压暗）
    height_ao = np.clip((all_verts[:, 1] - 0.02) / 0.42, 0.0, 1.0)
    sky_bias = np.clip(all_nrms[:, 1] * 0.35 + 0.65, 0.25, 1.0)
    ao = np.clip(1.0 - occ * 1.15, 0.14, 1.0)
    ao = ao * (0.48 + 0.52 * height_ao) * (0.76 + 0.24 * sky_bias)
    return np.clip(ao, 0.14, 1.0).astype(np.float32)


def build(src_glb: str, dst_gz: str, config_path=None):
    cfg = None
    if config_path and os.path.exists(config_path):
        with open(config_path, "r", encoding="utf-8") as f:
            cfg = json.load(f)

    target_grade = cfg.get("grade", "all").lower() if cfg else "all"
    car_offset = np.array(cfg.get("carOffset", [0.0, 0.0, 0.0]), dtype=np.float64) if cfg else np.zeros(3)
    tags = cfg.get("tags", {}) if cfg else {}
    pivots_cfg = cfg.get("pivots", {}) if cfg else {}

    g = Glb(src_glb)
    # key: (group_id, mat_id) -> list of (p, idx)
    buckets = defaultdict(list)
    all_mins = []
    all_maxs = []
    orig_tris = 0
    seen_names = defaultdict(int)
    skipped_grade = 0
    skipped_hide = 0
    fallback_untagged = []

    for node_name, mesh_name, ancestors, p, n, idx in g.instances_with_path():
        if len(idx) == 0:
            continue

        grades = _resolve_grades(ancestors)
        if target_grade != "all" and grades and target_grade not in grades:
            skipped_grade += 1
            continue

        # 对齐 Three.js 的命名与重复后缀规则
        san_node = sanitize_three_name(node_name)
        dup = seen_names[san_node]
        seen_names[san_node] += 1
        lookup_node = f"{san_node}__dup{dup}" if dup > 0 else san_node
        san_mesh = sanitize_three_name(mesh_name)

        tag = None
        if cfg is not None:
            tag = (
                tags.get(lookup_node)
                or tags.get(san_node)
                or tags.get(node_name)
                or tags.get(san_mesh)
                or tags.get(mesh_name)
            )
            if tag == "hide":
                skipped_hide += 1
                continue

        # 将顶点平移到与 car_tagger.html 的 pivots 相同的 carRoot 空间
        p_shifted = p + car_offset
        group_id = _resolve_group(ancestors)

        if tag in TAG_TO_MAT:
            mat = TAG_TO_MAT[tag]
        else:
            if cfg is not None:
                fallback_untagged.append(lookup_node)
            base = re.sub(r"_default.*", "", mesh_name)
            mat = classify(base, p_shifted, idx)

        buckets[(group_id, mat)].append((p_shifted, idx))
        all_mins.append(p_shifted.min(axis=0))
        all_maxs.append(p_shifted.max(axis=0))
        orig_tris += len(idx)

    gmin = np.min(all_mins, axis=0)
    gmax = np.max(all_maxs, axis=0)
    center = ((gmin + gmax) * 0.5).astype(np.float32)
    half = np.maximum((gmax - gmin) * 0.5, 1e-4).astype(np.float32)

    parts = []
    total_tris = 0
    total_verts = 0
    mat_stats = defaultdict(lambda: [0, 0])

    for (group_id, mat) in sorted(buckets.keys()):
        ratio = TARGET_RATIO[mat]
        v_list = []
        f_list = []
        v_off = 0
        for p, idx in buckets[(group_id, mat)]:
            mat_stats[mat][0] += len(idx)
            sv, sf = simplify_mesh(p, idx, ratio)
            if len(sf) == 0:
                continue
            v_list.append(sv)
            f_list.append(sf + v_off)
            v_off += len(sv)
        if not v_list:
            continue
        verts = np.vstack(v_list)
        faces = np.vstack(f_list)
        nrms = compute_normals(verts, faces)
        mat_stats[mat][1] += len(faces)
        for cv, cn, cf in split_chunks(verts, nrms, faces):
            parts.append((mat, group_id, cv, cn, cf))
            total_tris += len(cf)
            total_verts += len(cv)

    for mat in sorted(mat_stats.keys()):
        o, t = mat_stats[mat]
        print(f"  {MAT_NAMES[mat]:10s}: {o:6d} -> {t:6d} tris")

    # 离线计算整车 3D 体素环境光遮蔽 (AO)，写入每个顶点第 11 字节 (aNrm.w)，零体积增量
    all_v = np.vstack([p[2] for p in parts])
    all_n = np.vstack([p[3] for p in parts])
    all_ao = compute_voxel_ao(all_v, all_n, gmin, gmax)
    print(f"  Baked 3D Voxel AO: min={all_ao.min():.2f}, mean={all_ao.mean():.2f}, max={all_ao.max():.2f}")

    # LNK1 v2: Header + Pivot 表(6 组动件) + Parts(带 group_id)
    buf = bytearray()
    buf += b"LNK1"
    buf += struct.pack("<I", 2)
    buf += struct.pack("<3f", *center.tolist())
    buf += struct.pack("<3f", *half.tolist())
    buf += struct.pack("<I", len(GROUP_NAMES))
    for gname in GROUP_NAMES:
        pdef = pivots_cfg.get(gname)
        if pdef:
            px, py, pz = pdef["pivot"]
            axis = AXIS_IDS.get(str(pdef.get("axis", "none")).lower(), 0)
            max_deg = float(pdef.get("maxDeg", 0.0))
            buf += struct.pack("<3fB3xf", px, py, pz, axis, max_deg)
        else:
            buf += struct.pack("<3fB3xf", 0.0, 0.0, 0.0, 0, 0.0)

    buf += struct.pack("<I", len(parts))

    ao_cursor = 0
    for mat, group_id, cv, cn, cf in parts:
        vcount = len(cv)
        icount = len(cf) * 3
        part_ao = all_ao[ao_cursor : ao_cursor + vcount]
        ao_cursor += vcount
        buf += struct.pack("<BB2xII", mat, group_id, vcount, icount)

        # 交错顶点: int16(x,y,z,0) + int8(nx,ny,nz,ao) = 12 bytes
        norm_p = np.clip((cv - center) / half, -1.0, 1.0)
        qpos = np.round(norm_p * 32767.0).astype("<i2")
        qnrm = np.round(np.clip(cn, -1.0, 1.0) * 127.0).astype("i1")
        qao = np.round(np.clip(part_ao, 0.0, 1.0) * 127.0).astype("i1")

        interleaved = np.zeros((vcount, 12), dtype=np.uint8)
        interleaved[:, 0:6] = qpos.view(np.uint8).reshape(vcount, 6)
        interleaved[:, 8:11] = qnrm.view(np.uint8).reshape(vcount, 3)
        interleaved[:, 11] = qao.view(np.uint8)
        buf += interleaved.tobytes()

        qidx = cf.astype("<u2").ravel()
        buf += qidx.tobytes()
        if icount & 1:
            buf += b"\x00\x00"

    os.makedirs(os.path.dirname(dst_gz), exist_ok=True)
    with gzip.open(dst_gz, "wb", compresslevel=9) as f:
        f.write(buf)

    raw_kb = len(buf) / 1024
    gz_kb = os.path.getsize(dst_gz) / 1024
    print(
        f"Config: grade={target_grade}, skipped_grade={skipped_grade}, "
        f"skipped_hide={skipped_hide}, fallback_untagged={len(fallback_untagged)}"
    )
    if fallback_untagged:
        print(f"  untagged sample: {fallback_untagged[:10]}")
    print(f"Bounds: min={gmin.round(3).tolist()}, max={gmax.round(3).tolist()}")
    print(f"Done: {orig_tris} -> {total_tris} tris ({total_verts} verts, {len(parts)} parts)")
    print(f"Size: raw {raw_kb:.1f} KB, gzip {gz_kb:.1f} KB ({gz_kb/1024:.2f} MB) -> {dst_gz}")


if __name__ == "__main__":
    src = sys.argv[1] if len(sys.argv) > 1 else "lynk__co_01.glb"
    dst = sys.argv[2] if len(sys.argv) > 2 else "app/android/app/src/main/assets/showroom/lynk_co_01.lnk1"
    cfg = sys.argv[3] if len(sys.argv) > 3 else ("lynkco01_config.json" if os.path.exists("lynkco01_config.json") else None)
    build(src, dst, cfg)
