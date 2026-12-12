#!/usr/bin/env python3
"""将本地 11 个官方展厅分件 GLB + 官方材质映射表离线打包为 CarMesh (.lnk1 v2)。

用法:
  # 2023+ 焕新Pro版（页面现行）
  python3 tools/showroom/build_showroom_car.py \
      --models tools/showroom/models/lynk01 \
      --out app/android/app/src/main/assets/showroom/lynk_co_01.lnk1

  # 2017-2021 老款 01（2021 款实车）
  python3 tools/showroom/build_showroom_car.py \
      --models tools/showroom/models/lynk01_2021 --variant Lynkco01 \
      --out app/android/app/src/main/assets/showroom/lynk_co_01.lnk1
"""
import argparse
import gzip
import json
import os
import re
import struct
import sys
from collections import defaultdict

import numpy as np

from build_car_mesh import (
    CHROME,
    GLASS,
    GLOSS,
    GROUP_NAMES,
    HEADLIGHT,
    INTERIOR,
    LENS,
    MAT_NAMES,
    PAINT,
    RIM,
    TAILLIGHT,
    TIRE,
    TRIM,
    compute_normals,
    compute_voxel_ao,
    split_chunks,
)
from glb import Glb

PART_TO_GROUP = {
    "EXT": 0,
    "Int": 0,
    "Int_TP": 0,
    "Sunproof": 0,
    "FTires": 0,
    "BTires": 0,
    "LFDoor": 1,
    "RFDoor": 2,
    "LBDoor": 3,
    "RBDoor": 4,
    "Trunk": 5,
}

# 与实车门板 Paint01 前缘精确对齐的铰链枢轴（不含后视镜外扩偏移）
# 格式: (px, py, pz, axis[0=none,1=X,2=Y], maxDeg)
OFFICIAL_PIVOTS = {
    "Body": (0.0, 0.0, 0.0, 0, 0.0),
    "LFDoor": (0.752, 0.763, 0.725, 2, -62.0),
    "RFDoor": (-0.754, 0.763, 0.725, 2, 62.0),
    "LBDoor": (0.752, 0.763, -0.168, 2, -56.0),
    "RBDoor": (-0.754, 0.763, -0.168, 2, 56.0),
    "Trunk": (0.0, 1.325, -1.275, 1, 70.0),
}

# 2021 款老 01 的车门/尾门枢轴：按各分件包围盒前缘推算（车头 +Z）。
# 老款整车约 3.74 m，前门前缘 z≈0.661、后门前缘 z≈-0.203、尾门顶 y≈1.311。
PIVOTS_2021 = {
    "Body": (0.0, 0.0, 0.0, 0, 0.0),
    "LFDoor": (0.730, 0.760, 0.645, 2, -62.0),
    "RFDoor": (-0.730, 0.760, 0.645, 2, 62.0),
    "LBDoor": (0.710, 0.760, -0.205, 2, -56.0),
    "RBDoor": (-0.710, 0.760, -0.205, 2, 56.0),
    "Trunk": (0.0, 1.300, -1.260, 1, 70.0),
}


def map_official_material(mat_name: str, part_name: str) -> int:
    """将官方展厅 124 个材质名精准归类到 CarMesh 的 10 种程序化材质。"""
    m = mat_name.strip()

    # 1. 特殊规则：M_EXT_GLO_BK_00a 在轮组中实为轮胎胎侧（23,800 面）
    if m == "M_EXT_GLO_BK_00a" and part_name in ("FTires", "BTires"):
        return TIRE

    # 2. 内饰透明件分件除玻璃外统一归内饰
    if part_name == "Int_TP":
        return GLASS if m.startswith("Glass_") else INTERIOR

    # 3. 车漆
    if m.startswith("Paint"):
        return PAINT

    # 4. 玻璃（前/后灯罩 Glass_FL / Glass_BL 归清澈透明 LENS；车窗/天窗 Glass_WW 归深熏黑 GLASS）
    if m in ("Glass_FL", "Glass_BL"):
        return LENS
    if m.startswith(("Glass_", "M_EXT_GLA_")):
        return GLASS

    # 5. 轮胎
    if m.startswith("Tire"):
        return TIRE

    # 6. 轮辋 / 刹车盘 / 卡钳（区分官网双色运动轮毂：黑色轮毂底归 GLOSS，银色切削面归 RIM）
    if m.startswith(("Rim", "Brake")):
        if "_BK" in m or "_BU" in m or "_GY" in m:
            return GLOSS
        return RIM

    # 7. 尾灯（需先于 Light_ 判断，区分 Light_01_RD / Light_*_WE）
    if m.startswith("BLight") or m.endswith("_RD") or (m.startswith("Light_") and m.endswith("_WE")):
        return TAILLIGHT

    # 8. 前灯 / 日行灯 / 转向灯
    if m.startswith(("Light_", "FLight")):
        return HEADLIGHT

    # 9. 镀铬 / 金属饰条 / 镜面
    if m.startswith(("Chrome_EXT", "Chrome_WE_EXT", "M_EXT_MET_")) or m == "Mirror":
        return CHROME

    # 10. 钢琴黑 / 亮黑格栅（外观高光黑件）
    if m.startswith(("Piano_EXT", "Piano_01_BK_EXT")) or m == "Grille_02":
        return GLOSS

    # 11. 哑光黑塑 / 密封条 / 格栅 / 牌照板
    if m.startswith(("Plastic_EXT", "Plastic01_WT_EXT", "Rubber_BK_EXT", "Grille", "License")):
        return TRIM

    # 12. 内饰及其他（Leather / Stitch / Interior / Plastic*_INT / Chrome_INT / Piano_BK_INT / Roof / Carpet / Screen 等）
    return INTERIOR


def map_2021_material(mat_name: str, part_name: str, node_name: str = "") -> int:
    """2021 款（Lynkco01_*）材质名 -> CarMesh 材质号。

    老款用的是完全不同的另一套命名（69 个材质名），与焕新款的 124 个不通用：
    `Plastic01_BK_EXT` / `Piano_BK_EXT` / `Grille01` / `Rim_BK_01` / `FlightGlass` …
    直接套 `map_official_material` 会把近 4.5 万面外观件误判成内饰。
    """
    m = (mat_name or "").strip()
    if not m:
        return INTERIOR
    # 仅将格栅大灯内部透镜反光碗（Ext_Flight1）归入 HEADLIGHT；
    # Ext_Flight0 是外层透明灯罩，保持 LENS 避免整块灯罩泛白成纸片。
    if part_name in ("EXT", "Ext") and node_name == "Ext_Flight1":
        return HEADLIGHT
    if m.startswith("Paint"):
        return PAINT
    # 2021 款老款 01 中灯罩叫 FlightGlass/FlightGlass2/BlightGlass；
    # Glass_WW(前挡/前门)、Glass_SR(天窗)、Glass_FL(后门窗)、Glass_BL(后挡风) 全是车窗玻璃。
    if m.startswith("Glass_"):
        return GLASS
    # FlightGlass2 是车头最上方标志性「北极之光」LED 日行灯导光条（2410 面），
    # 归入 HEADLIGHT 使其在近光/远光时亮起；FlightGlass / BlightGlass 为外层透明灯罩。
    if m == "FlightGlass2":
        return HEADLIGHT
    if m in ("FlightGlass", "BlightGlass"):
        return LENS
    if m == "Tire":
        return TIRE
    if m.startswith(("Rim", "Brake")):
        # 黑/蓝/金轮毂底归亮黑，银色切削面归轮辋
        return GLOSS if ("_BK" in m or "_BU" in m or "_GD" in m) else RIM
    if m.startswith(("BLight", "Blight")):
        return TAILLIGHT
    if m.startswith(("FLight", "Foglight")):
        return HEADLIGHT
    if m.startswith("Chrome") or m == "Mirror":
        return CHROME
    if m.startswith("Piano"):
        return GLOSS
    if m.startswith(("Plastic", "Grille", "License", "Rubber")):
        # 外观哑光塑料 / 格栅 / 牌照板，与内饰塑料分开
        return TRIM if ("_EXT" in m or m.startswith(("Grille", "License"))) else INTERIOR
    # Leather / Carpet / Roof / Dashboard / Speaker / Screen / Icon / Stitch / Interior* …
    return INTERIOR


# 领克 05 / 05+ 的车门/尾门枢轴：按各分件包围盒前缘推算（车头 +Z，总长 3.81 m）。
# 前门前缘 z≈0.739（含后视镜）、后门前缘 z≈-0.128、尾门顶前缘 y≈1.261, z≈-1.041。
PIVOTS_05 = {
    "Body": (0.0, 0.0, 0.0, 0, 0.0),
    "LFDoor": (0.745, 0.760, 0.710, 2, -62.0),
    "RFDoor": (-0.745, 0.760, 0.710, 2, 62.0),
    "LBDoor": (0.740, 0.760, -0.155, 2, -56.0),
    "RBDoor": (-0.740, 0.760, -0.155, 2, 56.0),
    "Trunk": (0.0, 1.255, -1.080, 1, 70.0),
}


def map_lynk05_material(mat_name: str, part_name: str, z_center: float = 0.0) -> int:
    """领克 05 / 05+（Lynkco05_*）126 个材质名 -> CarMesh 材质号。"""
    m = (mat_name or "").strip()
    if not m:
        return INTERIOR
    if part_name == "Int_TP":
        if m.startswith("Glass_"):
            return GLASS
        if m == "Mirror":
            return CHROME
        return INTERIOR
    if m.startswith("Paint"):
        return PAINT
    if m in ("Glass_FL", "Glass_BL"):
        return LENS
    if m.startswith("Glass_"):
        return GLASS
    if m.startswith("Tire"):
        return TIRE
    if m.startswith(("Rim", "Brake")):
        return GLOSS if "_BK" in m else RIM
    if m.startswith("Light"):
        if part_name == "Trunk" or (part_name in ("EXT", "Ext") and z_center < 0.0):
            return TAILLIGHT
        return HEADLIGHT
    if m.startswith(("Chrome_EXT", "Metal01_GY_EXT", "Metal02_GY_EXT", "Logo_SR")) or m == "Mirror":
        return CHROME
    if m.startswith(("Piano01_BK_EXT", "Piano02_BK_EXT")) or m == "Logo_BK":
        return GLOSS
    if m.startswith(("Plastic", "Grille", "License")):
        return TRIM if ("_EXT" in m or m.startswith(("Grille", "License"))) else INTERIOR
    return INTERIOR


VARIANTS = {
    # 2023+ 焕新Pro版：页面现行，11 个分件叫 NEWLynkco01_*，按 gr02 换材质/轮辋
    "NEWLynkco01": dict(ext_part="EXT", grade="gr02", map_func=map_official_material,
                        pivots=OFFICIAL_PIVOTS, wheel_set="grade", prefix="lynk01"),
    # 2017–2021 老款：车身分件叫 Lynkco01_Ext，无 gr 换色表；
    # gr01 是基础配置（银色多辐轮毂 FWheel_LG0..6），gr05 是深色双色轮毂（polySurface*）
    "Lynkco01": dict(ext_part="Ext", grade="gr01", map_func=map_2021_material,
                     pivots=PIVOTS_2021, wheel_set="lg01", prefix="lynk01"),
    # 领克 05 / 05+：11 个分件叫 Lynkco05_*，gr06 对应 05+ 探索版
    "Lynkco05": dict(ext_part="Ext", grade="gr06", map_func=map_lynk05_material,
                     pivots=PIVOTS_05, wheel_set="grade", prefix="lynk05"),
}


def voxel_simplify(verts: np.ndarray, faces: np.ndarray, cell: float):
    """纯 numpy 3D 体素顶点聚类减面（主要用于高面数内饰瘦身）。"""
    if cell <= 0 or len(faces) < 40:
        return verts.astype(np.float32), faces.astype(np.int32)
    q = np.floor(verts / cell).astype(np.int64)
    _, inv, counts = np.unique(q, axis=0, return_inverse=True, return_counts=True)
    nv = np.zeros((len(counts), 3), dtype=np.float64)
    np.add.at(nv, inv, verts)
    nv /= counts[:, None]
    nf = inv[faces]
    ok = (nf[:, 0] != nf[:, 1]) & (nf[:, 1] != nf[:, 2]) & (nf[:, 0] != nf[:, 2])
    nf = nf[ok]
    if len(nf) < 4:
        return verts.astype(np.float32), faces.astype(np.int32)
    used, remap = np.unique(nf.ravel(), return_inverse=True)
    return nv[used].astype(np.float32), remap.reshape(-1, 3).astype(np.int32)


def _ancestor_grades(ancestors) -> set:
    grades = set()
    for name in ancestors:
        for g in re.findall(r"gr\d+", name, re.I):
            grades.add(g.lower())
    return grades


def build(models_dir: str, out_path: str, grade: str = None,
          variant: str = "NEWLynkco01", wheel_set: str = None):
    if variant not in VARIANTS:
        raise ValueError(f"Unknown variant {variant}, choose from {list(VARIANTS)}")
    conf = VARIANTS[variant]
    grade = (grade or conf["grade"]).lower()
    wheel_set = wheel_set or conf["wheel_set"]
    map_func = conf["map_func"]
    ext_part = conf["ext_part"]
    if variant == "Lynkco01" and wheel_set == "polySurface" and grade != "gr05":
        print(f"  WARNING: polySurface 轮辋属于 gr05，当前 --grade {grade} 会筛空轮毂；"
              f"请改用 --grade gr05")

    prefix = conf.get("prefix", "lynk01")
    mat_map_path = os.path.join(models_dir, f"{prefix}_material_map.json")
    grade_mat_path = os.path.join(models_dir, f"{prefix}_grade_materials.json")

    with open(mat_map_path, "r", encoding="utf-8") as f:
        mat_map = json.load(f)
    if "parts" in mat_map:
        if mat_map["variant"] != variant:
            raise RuntimeError(
                f"material map variant {mat_map['variant']} != requested {variant}")
        part_mats = mat_map["parts"]
    else:
        # lynk05_material_map.json 直接以分件名为顶层键，值为 [{node, mesh, material, ...}]
        part_mats = {
            ("EXT" if k == ext_part else k): [
                item["material"] if isinstance(item, dict) else item
                for item in items
            ]
            for k, items in mat_map.items()
        }

    grade_overrides = {}
    if os.path.exists(grade_mat_path):
        with open(grade_mat_path, "r", encoding="utf-8") as f:
            for item in json.load(f):
                cfgs = item.get("Configs", {})
                if grade in cfgs:
                    grade_overrides[(item["ModelName"], item["MeshName"])] = cfgs[grade]

    buckets = defaultdict(list)
    all_mins = []
    all_maxs = []
    orig_tris = 0
    kept_meshes = 0
    skipped_grade = 0
    skipped_wheel = 0

    for part_name, group_id in PART_TO_GROUP.items():
        file_part = ext_part if part_name == "EXT" else part_name
        glb_path = os.path.join(models_dir, f"{variant}_{file_part}.glb")
        if not os.path.exists(glb_path):
            raise FileNotFoundError(f"Missing part GLB: {glb_path}")
        mats = part_mats[part_name]
        g = Glb(glb_path)
        instances = list(g.instances_with_path())
        if len(instances) != len(mats):
            raise RuntimeError(
                f"{part_name}: GLB instances ({len(instances)}) != material_map ({len(mats)})"
            )

        model_key = f"{variant}_{file_part}"
        for idx_i, (node_name, mesh_name, ancestors, p, n, idx) in enumerate(instances):
            if len(idx) == 0:
                continue
            grades = _ancestor_grades(ancestors)
            if grades and grade not in grades:
                skipped_grade += 1
                continue

            # 老款轮组把 3 套造型全叠在同一包围盒里，只留一套否则 z-fighting。
            if part_name in ("FTires", "BTires"):
                is_poly = node_name.startswith("polySurface")
                is_tire = "Tires" in node_name
                if wheel_set == "polySurface":
                    if not (is_poly or is_tire):
                        skipped_wheel += 1
                        continue
                elif wheel_set == "lg01":
                    if is_poly:
                        skipped_wheel += 1
                        continue

            raw_mat = (
                grade_overrides.get((model_key, node_name))
                or grade_overrides.get((model_key, mesh_name))
                or mats[idx_i]
            )
            if variant == "Lynkco05":
                z_center = float(0.5 * (p[:, 2].min() + p[:, 2].max()))
                mat_id = map_func(raw_mat, part_name, z_center)
            elif variant == "Lynkco01":
                mat_id = map_func(raw_mat, part_name, node_name)
            else:
                mat_id = map_func(raw_mat, part_name)
            buckets[(group_id, mat_id)].append((p, n, idx))
            all_mins.append(p.min(axis=0))
            all_maxs.append(p.max(axis=0))
            orig_tris += len(idx)
            kept_meshes += 1

    gmin = np.min(all_mins, axis=0)
    gmax = np.max(all_maxs, axis=0)
    center = ((gmin + gmax) * 0.5).astype(np.float32)
    half = np.maximum((gmax - gmin) * 0.5, 1e-4).astype(np.float32)

    parts = []
    total_tris = 0
    total_verts = 0
    mat_stats = defaultdict(lambda: [0, 0])

    # 所有部件（含内饰）100% 保留原始顶点与原始硬边/折痕法线，不做体素减面压缩
    for (group_id, mat_id) in sorted(buckets.keys()):
        v_list = []
        n_list = []
        f_list = []
        v_off = 0
        for p, n, idx in buckets[(group_id, mat_id)]:
            mat_stats[mat_id][0] += len(idx)
            sv, sf = p.astype(np.float32), idx.astype(np.int32)
            if len(sf) == 0:
                continue
            if n is not None and len(n) == len(sv):
                sn = n.astype(np.float32)
            else:
                sn = compute_normals(sv, sf)
            v_list.append(sv)
            n_list.append(sn)
            f_list.append(sf + v_off)
            v_off += len(sv)
        if not v_list:
            continue
        verts = np.vstack(v_list)
        nrms = np.vstack(n_list)
        faces = np.vstack(f_list)
        mat_stats[mat_id][1] += len(faces)
        for cv, cn, cf in split_chunks(verts, nrms, faces):
            parts.append((mat_id, group_id, cv, cn, cf))
            total_tris += len(cf)
            total_verts += len(cv)

    for mat_id in sorted(mat_stats.keys()):
        o, t = mat_stats[mat_id]
        print(f"  {MAT_NAMES[mat_id]:10s}: {o:6d} -> {t:6d} tris")

    # 离线烘焙 3D 体素环境光遮蔽 (AO)，写入每个顶点第 11 字节 (aNrm.w)
    all_v = np.vstack([p[2] for p in parts])
    all_n = np.vstack([p[3] for p in parts])
    all_ao = compute_voxel_ao(all_v, all_n, gmin, gmax)
    print(f"  Baked 3D Voxel AO: min={all_ao.min():.2f}, mean={all_ao.mean():.2f}, max={all_ao.max():.2f}")

    # 写出 LNK1 v2
    buf = bytearray()
    buf += b"LNK1"
    buf += struct.pack("<I", 2)
    buf += struct.pack("<3f", *center.tolist())
    buf += struct.pack("<3f", *half.tolist())
    buf += struct.pack("<I", len(GROUP_NAMES))
    for gname in GROUP_NAMES:
        px, py, pz, axis, max_deg = conf["pivots"][gname]
        buf += struct.pack("<3fB3xf", px, py, pz, axis, max_deg)

    buf += struct.pack("<I", len(parts))

    ao_cursor = 0
    for mat_id, group_id, cv, cn, cf in parts:
        vcount = len(cv)
        icount = len(cf) * 3
        part_ao = all_ao[ao_cursor : ao_cursor + vcount]
        ao_cursor += vcount
        buf += struct.pack("<BB2xII", mat_id, group_id, vcount, icount)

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

    os.makedirs(os.path.dirname(out_path) or ".", exist_ok=True)
    with gzip.open(out_path, "wb", compresslevel=9) as f:
        f.write(buf)

    raw_kb = len(buf) / 1024
    gz_kb = os.path.getsize(out_path) / 1024
    print(f"Official build: variant={variant}, grade={grade}, wheel_set={wheel_set}, "
          f"kept_meshes={kept_meshes}, skipped_grade={skipped_grade}, "
          f"skipped_wheel={skipped_wheel}")
    print(f"Bounds: center={center.round(3).tolist()}, half={half.round(3).tolist()}")
    print(f"Done: {orig_tris} -> {total_tris} tris ({total_verts} verts, {len(parts)} parts)")
    print(f"Size: raw {raw_kb:.1f} KB, gzip {gz_kb:.1f} KB ({gz_kb/1024:.2f} MB) -> {out_path}")


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--models", default="tools/showroom/models/lynk01")
    ap.add_argument("--variant", default="NEWLynkco01", choices=list(VARIANTS),
                    help="NEWLynkco01=2023+ 焕新Pro版；Lynkco01=2017-2021 老款（2021 款实车）")
    ap.add_argument("--grade", default=None, help="默认 NEWLynkco01=gr02 / Lynkco01=gr01")
    ap.add_argument("--wheel-set", default=None,
                    choices=["grade", "polySurface", "lg01"],
                    help="老款轮辋套：lg01（gr01 银色多辐，默认）/ "
                         "polySurface（需同时 --grade gr05，深色双色轮毂）/ grade")
    ap.add_argument("--out", default="app/android/app/src/main/assets/showroom/lynk_co_01.lnk1")
    args = ap.parse_args()
    build(args.models, args.out, args.grade, args.variant, args.wheel_set)
