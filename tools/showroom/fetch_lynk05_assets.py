#!/usr/bin/env python3
"""下载领克线上展厅（hall.lynkco.com.cn）的领克 05 官方车模分件与材质映射。

展厅是 PlayCanvas 应用，`#/?car=lynk_05jia`（即 05+，`modelIndex: 16`）与 05 / 05 EM-P
共用同一套 `Lynkco05_*` 11 个分件；车模是**纯几何 GLB**，不含材质和贴图——
每个网格用哪个材质记录在 `config.json` 的 `assets[<id>].data.mapping` 里，按网格实例
顺序排列；配色/配置项（gr01..gr08）的材质覆盖表在 `lynk05Mateial.json`。

产物（默认 tools/showroom/models/lynk05/，已在 .gitignore 里）：
  Lynkco05_*.glb              11 个分件
  config.json                 展厅 PlayCanvas 配置（9.7 MB，含 data.mapping）
  lynk05_grade_materials.json 配色/配置材质覆盖表（原样落盘）
  lynk05_material_map.json    分件 -> 每张网格的材质名（按 GLB 遍历顺序）
  manifest.json               分件大小、sha256、三角面数、包围盒、来源 URL

用法（依赖 numpy；本机可用 /opt/miniconda3/envs/pdf_wear/bin/python）:
  python3 tools/showroom/fetch_lynk05_assets.py
  python3 tools/showroom/fetch_lynk05_assets.py --out /tmp/lynk05

⚠️ 官方车模是版权素材，只用于本机分析/构建；不要提交进仓库，也不要随派生模型对外分发。
"""
import argparse
import hashlib
import json
import os
import struct
import time
import urllib.error
import urllib.request

import numpy as np

BASE = "https://hall-cdn.lynkco.com.cn/lynkco-hall-web/v17"
CONFIG_URL = BASE + "/config.json"

# 分件 -> config.json 里的资源 id（05 / 05+ / 05 EM-P 共用）
PARTS = {
    "Ext": "44350607",
    "Int": "44350735",
    "Int_TP": "44350635",
    "LFDoor": "44350665",
    "RFDoor": "44350713",
    "LBDoor": "55876147",
    "RBDoor": "44350687",
    "Trunk": "44350767",
    "Sunproof": "44350709",
    "FTires": "44350582",
    "BTires": "44350593",
}
GRADE_TABLE_ASSET = "38088026"  # lynk05Mateial.json：gr01..gr08 的材质覆盖表

HERE = os.path.dirname(os.path.abspath(__file__))

_COMPONENT = {5120: np.int8, 5121: np.uint8, 5122: np.int16, 5123: np.uint16, 5125: np.uint32, 5126: np.float32}
_WIDTH = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}


def fetch(url, dst):
    """带断点续传的下载：CDN 偶发提前断开，按已下载字节用 Range 续传。"""
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    for attempt in range(8):
        have = os.path.getsize(dst) if os.path.exists(dst) else 0
        req = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0"})
        if have:
            req.add_header("Range", f"bytes={have}-")
        try:
            with urllib.request.urlopen(req, timeout=180) as resp:
                total = int(resp.headers["Content-Range"].rsplit("/", 1)[1]) if resp.status == 206 else \
                    int(resp.headers.get("Content-Length") or 0)
                with open(dst, "ab" if resp.status == 206 else "wb") as f:
                    while True:
                        chunk = resp.read(1 << 20)
                        if not chunk:
                            break
                        f.write(chunk)
            got = os.path.getsize(dst)
            if not total or got >= total:
                return got
            print(f"     中断 {got}/{total} B，续传…")
        except urllib.error.HTTPError as exc:
            if exc.code == 416 and os.path.exists(dst):
                return os.path.getsize(dst)
            print(f"     HTTP {exc.code}：{url}；重试 {attempt + 1}")
            time.sleep(1.0)
        except (urllib.error.URLError, TimeoutError, OSError) as exc:
            print(f"     连接中断：{exc}；重试 {attempt + 1}")
            time.sleep(1.0)
    raise RuntimeError(f"下载失败: {url}")


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def _node_matrix(node):
    if "matrix" in node:
        return np.array(node["matrix"], dtype=np.float64).reshape(4, 4).T
    m = np.eye(4)
    if "scale" in node:
        m = np.diag(list(node["scale"]) + [1.0]) @ m
    if "rotation" in node:
        x, y, z, w = node["rotation"]
        r = np.array([
            [1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w), 0],
            [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w), 0],
            [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y), 0],
            [0, 0, 0, 1]])
        m = r @ m
    if "translation" in node:
        t = np.eye(4)
        t[:3, 3] = node["translation"]
        m = t @ m
    return m


class Glb:
    """只读 GLB：把每个网格实例展开成世界坐标顶点（与 tools/showroom/glb.py 口径一致）。"""

    def __init__(self, path):
        data = open(path, "rb").read()
        magic, _, _ = struct.unpack("<III", data[:12])
        assert magic == 0x46546C67, "not a GLB"
        offset = 12
        self.json = self.bin = None
        while offset < len(data):
            length, kind = struct.unpack("<II", data[offset:offset + 8])
            chunk = data[offset + 8:offset + 8 + length]
            if kind == 0x4E4F534A:
                self.json = json.loads(chunk)
            elif kind == 0x004E4942:
                self.bin = chunk
            offset += 8 + length

    def accessor(self, index):
        a = self.json["accessors"][index]
        view = self.json["bufferViews"][a["bufferView"]]
        dtype = _COMPONENT[a["componentType"]]
        width = _WIDTH[a["type"]]
        start = view.get("byteOffset", 0) + a.get("byteOffset", 0)
        stride = view.get("byteStride", 0)
        item = np.dtype(dtype).itemsize * width
        if stride and stride != item:
            raw = np.frombuffer(self.bin, dtype=np.uint8, count=stride * (a["count"] - 1) + item, offset=start)
            rows = np.lib.stride_tricks.as_strided(raw, shape=(a["count"], item), strides=(stride, 1))
            out = np.frombuffer(rows.copy().tobytes(), dtype=dtype).reshape(a["count"], width)
        else:
            out = np.frombuffer(self.bin, dtype=dtype, count=a["count"] * width, offset=start).reshape(a["count"], width)
        if a.get("normalized"):
            out = out.astype(np.float32) / np.iinfo(dtype).max
        return out

    def instances(self):
        """按前序遍历生成 (节点名, 网格名, 世界坐标顶点, 三角索引)。"""
        nodes = self.json["nodes"]
        scene = self.json["scenes"][self.json.get("scene", 0)]

        def visit(index, parent):
            node = nodes[index]
            world = parent @ _node_matrix(node)
            if "mesh" in node:
                mesh = self.json["meshes"][node["mesh"]]
                for prim in mesh["primitives"]:
                    if prim.get("mode", 4) != 4:
                        continue
                    pos = self.accessor(prim["attributes"]["POSITION"]).astype(np.float64)
                    idx = self.accessor(prim["indices"]).reshape(-1, 3).astype(np.int64) \
                        if "indices" in prim else np.arange(len(pos)).reshape(-1, 3)
                    p = pos @ world[:3, :3].T + world[:3, 3]
                    if np.linalg.det(world[:3, :3]) < 0:
                        idx = idx[:, ::-1]
                    yield node.get("name", ""), mesh.get("name", ""), p, idx
            for child in node.get("children", []):
                yield from visit(child, world)

        for root in scene["nodes"]:
            yield from visit(root, np.eye(4))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=os.path.join(HERE, "models", "lynk05"))
    args = ap.parse_args()
    out = args.out
    os.makedirs(out, exist_ok=True)

    print(f"== config.json")
    fetch(CONFIG_URL, os.path.join(out, "config.json"))
    with open(os.path.join(out, "config.json"), "r", encoding="utf-8") as f:
        config = json.load(f)
    assets = config["assets"]

    print(f"== 分件")
    entries, material_map, total_tris, total_verts = {}, {}, 0, 0
    lo = np.full(3, np.inf)
    hi = np.full(3, -np.inf)
    for part, asset_id in PARTS.items():
        asset = assets[asset_id]
        name = asset["name"]
        url = f"{BASE}/{asset['file']['url']}"
        dst = os.path.join(out, name)
        size = fetch(url, dst)
        mapping = (asset.get("data") or {}).get("mapping") or []

        glb = Glb(dst)
        rows, tris, verts = [], 0, 0
        part_lo = np.full(3, np.inf)
        part_hi = np.full(3, -np.inf)
        for node_name, mesh_name, p, idx in glb.instances():
            if len(p):
                part_lo = np.minimum(part_lo, p.min(axis=0))
                part_hi = np.maximum(part_hi, p.max(axis=0))
            tris += len(idx)
            verts += len(p)
            mat = mapping[len(rows)] if len(rows) < len(mapping) else None
            mat_name = assets[str(mat["material"])]["name"] if mat and mat.get("material") else None
            rows.append({"node": node_name, "mesh": mesh_name, "material": mat_name,
                         "materialId": mat.get("material") if mat else None})
        if len(mapping) and len(mapping) != len(rows):
            print(f"   ⚠️ {part}: mapping {len(mapping)} 条 != 网格实例 {len(rows)} 个，材质对位可能错位")
        lo, hi = np.minimum(lo, part_lo), np.maximum(hi, part_hi)
        total_tris += tris
        total_verts += verts
        entries[part] = {
            "file": name, "assetId": asset_id, "url": url, "bytes": size,
            "sha256": sha256(dst), "triangles": tris, "vertices": verts,
            "instances": len(rows),
            "bbox": {"min": [round(float(v), 4) for v in part_lo], "max": [round(float(v), 4) for v in part_hi]},
        }
        print(f"   {name:24s} {size / 1e6:6.2f} MB  tris={tris:7d} instances={len(rows):3d}")
        material_map[part] = rows

    with open(os.path.join(out, "lynk05_material_map.json"), "w", encoding="utf-8") as f:
        json.dump(material_map, f, ensure_ascii=False, indent=1)

    grade = assets[GRADE_TABLE_ASSET]
    fetch(f"{BASE}/{grade['file']['url']}", os.path.join(out, "lynk05_grade_materials.json"))

    manifest = {
        "car": "lynk_05jia",
        "carName": "05+",
        "modelIndex": 16,
        "source": "https://hall.lynkco.com.cn/#/?car=lynk_05jia",
        "cdn": BASE,
        "fetchedAt": time.strftime("%Y-%m-%dT%H:%M:%S%z"),
        "parts": entries,
        "totals": {"bytes": sum(e["bytes"] for e in entries.values()), "triangles": total_tris,
                   "vertices": total_verts, "instances": sum(e["instances"] for e in entries.values())},
        "bbox": {"min": [round(float(v), 4) for v in lo], "max": [round(float(v), 4) for v in hi]},
        "notes": [
            "GLB 是纯几何（材质为空），材质名来自 config.json 的 assets[<id>].data.mapping，按网格实例顺序对位。",
            "官方车模为版权素材，仅本机分析与构建使用，不要入库或对外分发。",
        ],
    }
    with open(os.path.join(out, "manifest.json"), "w", encoding="utf-8") as f:
        json.dump(manifest, f, ensure_ascii=False, indent=2)

    print(f"== 合计 {total_tris} 面 / {total_verts} 顶点 / {manifest['totals']['bytes'] / 1e6:.1f} MB")
    print(f"   包围盒 {manifest['bbox']['min']} → {manifest['bbox']['max']}")
    print(f"   产物目录 {out}")


if __name__ == "__main__":
    main()
