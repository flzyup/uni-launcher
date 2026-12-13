#!/usr/bin/env python3
"""Simplify interior LNK1 parts without changing any other part or pivot.

Requires numpy and fast-simplification in an isolated Python environment.
The input and output must be different files; keep the original for comparisons.
"""
import argparse
import gzip
import struct
from pathlib import Path

import fast_simplification
import numpy as np

INTERIOR = 9
STRIDE = 12


def simplify_part(vertices, indices, half, reduction):
    packed = np.frombuffer(vertices, dtype=np.uint8).reshape(-1, STRIDE)
    position = packed[:, :6].copy().view('<i2').reshape(-1, 3).astype(np.float64)
    position *= half / 32767.0
    triangles = np.frombuffer(indices, dtype='<u2').reshape(-1, 3).astype(np.int32)
    _, _, collapses = fast_simplification.simplify(
        position, triangles, target_reduction=reduction, return_collapses=True)
    points, faces, mapping = fast_simplification.replay_simplification(
        position, triangles, collapses)
    if (len(points) == 0 or len(points) > 65535 or len(faces) == 0
            or not np.isfinite(points).all()
            or faces.min() < 0 or faces.max() >= len(points)):
        raise ValueError('Invalid simplified geometry')

    # Average the original normals and baked AO over vertices merged by the
    # simplifier, preserving the shader's existing material and lighting format.
    old_normal = packed[:, 8:11].copy().view(np.int8).astype(np.float64)
    old_ao = packed[:, 11].copy().view(np.int8).astype(np.float64)
    valid = (mapping >= 0) & (mapping < len(points))
    normals = np.zeros((len(points), 3), dtype=np.float64)
    ao = np.zeros(len(points), dtype=np.float64)
    counts = np.zeros(len(points), dtype=np.int32)
    np.add.at(normals, mapping[valid], old_normal[valid])
    np.add.at(ao, mapping[valid], old_ao[valid])
    np.add.at(counts, mapping[valid], 1)
    if np.any(counts == 0):
        raise ValueError('Simplified vertex has no original attributes')
    lengths = np.linalg.norm(normals, axis=1)
    lengths[lengths == 0] = 1
    normals = normals / lengths[:, None] * 127.0
    out = np.zeros((len(points), STRIDE), dtype=np.uint8)
    qpos = np.rint(np.clip(points / half, -1, 1) * 32767).astype('<i2')
    out[:, :6] = qpos.view(np.uint8).reshape(-1, 6)
    out[:, 8:11] = np.rint(np.clip(normals, -127, 127)).astype(np.int8).view(np.uint8)
    out[:, 11] = np.rint(np.clip(ao / counts, 0, 127)).astype(np.int8).view(np.uint8)
    return out.tobytes(), faces.astype('<u2').tobytes(), len(points), len(faces) * 3


def optimize(source, target, reduction):
    if source.resolve() == target.resolve():
        raise ValueError('Input and output must differ')
    data = gzip.decompress(source.read_bytes())
    if data[:4] != b'LNK1' or struct.unpack_from('<I', data, 4)[0] != 2:
        raise ValueError('Expected LNK1 version 2')
    half = np.array(struct.unpack_from('<3f', data, 20), dtype=np.float64)
    if np.any(half <= 0):
        raise ValueError('Invalid model bounds')
    pivot_count = struct.unpack_from('<I', data, 32)[0]
    offset = 36 + pivot_count * 20
    count = struct.unpack_from('<I', data, offset)[0]
    offset += 4
    output = bytearray(data[:offset])
    before = after = 0
    for _ in range(count):
        start = offset
        material, group, vertex_count, index_count = struct.unpack_from('<BB2xII', data, offset)
        offset += 12
        vertex_end = offset + vertex_count * STRIDE
        index_end = vertex_end + index_count * 2
        end = index_end + (index_count % 2) * 2
        if end > len(data):
            raise ValueError('Truncated model')
        if material == INTERIOR and index_count >= 300:
            before += index_count // 3
            try:
                vertices, indices, vcount, icount = simplify_part(
                    data[offset:vertex_end], data[vertex_end:index_end], half, reduction)
            except ValueError as error:
                print(f'  keeping interior group {group}: {error}')
                output += data[start:end]
                after += index_count // 3
                offset = end
                continue
            after += icount // 3
            output += struct.pack('<BB2xII', material, group, vcount, icount)
            output += vertices + indices
            if icount % 2:
                output += b'\0\0'
        else:
            output += data[start:end]
        offset = end
    if offset != len(data):
        raise ValueError('Unexpected trailing data')
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_bytes(gzip.compress(output, compresslevel=9, mtime=0))
    print(f'{source.name}: interior triangles {before} -> {after}; '
          f'compressed {len(source.read_bytes())} -> {target.stat().st_size} bytes')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path)
    parser.add_argument('target', type=Path)
    parser.add_argument('--reduction', type=float, default=0.4)
    args = parser.parse_args()
    if not 0 < args.reduction < 1:
        parser.error('reduction must be between 0 and 1')
    optimize(args.source, args.target, args.reduction)
