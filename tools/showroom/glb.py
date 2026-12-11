"""GLB 读取与节点变换展开（只依赖 numpy）。"""
import json
import struct

import numpy as np

_COMPONENT = {5120: np.int8, 5121: np.uint8, 5122: np.int16, 5123: np.uint16, 5125: np.uint32, 5126: np.float32}
_WIDTH = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}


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
    def __init__(self, path):
        data = open(path, "rb").read()
        magic, _, _ = struct.unpack("<III", data[:12])
        assert magic == 0x46546C67, "not a GLB"
        offset = 12
        self.json = None
        self.bin = None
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
        """生成 (节点名, 网格名, 世界坐标顶点, 世界法线, 三角索引)。"""
        for node_name, mesh_name, _, p, n, idx in self.instances_with_path():
            yield node_name, mesh_name, p, n, idx

    def instances_with_path(self):
        """按前序遍历生成 (节点名, 网格名, 祖先节点名列表, 世界坐标顶点, 世界法线, 三角索引)。"""
        nodes = self.json["nodes"]
        scene = self.json["scenes"][self.json.get("scene", 0)]

        def visit(index, parent, path):
            node = nodes[index]
            name = node.get("name", "")
            world = parent @ _node_matrix(node)
            cur_path = path + [name]
            if "mesh" in node:
                mesh = self.json["meshes"][node["mesh"]]
                for prim in mesh["primitives"]:
                    if prim.get("mode", 4) != 4:
                        continue
                    pos = self.accessor(prim["attributes"]["POSITION"]).astype(np.float64)
                    nrm = self.accessor(prim["attributes"]["NORMAL"]).astype(np.float64) if "NORMAL" in prim["attributes"] else None
                    idx = self.accessor(prim["indices"]).reshape(-1, 3).astype(np.int64) if "indices" in prim else np.arange(len(pos)).reshape(-1, 3)
                    p = pos @ world[:3, :3].T + world[:3, 3]
                    n = None
                    if nrm is not None:
                        inv = np.linalg.inv(world[:3, :3]).T
                        n = nrm @ inv.T
                        n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-12)
                    if np.linalg.det(world[:3, :3]) < 0:
                        idx = idx[:, ::-1]
                    yield name, mesh.get("name", ""), cur_path, p, n, idx
            for child in node.get("children", []):
                yield from visit(child, world, cur_path)

        for root in scene["nodes"]:
            yield from visit(root, np.eye(4), [])
