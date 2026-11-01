"""Square tile indexing over Godot XZ coordinates."""

from __future__ import annotations

import math
from collections import defaultdict
from dataclasses import dataclass

import numpy as np


@dataclass(frozen=True)
class TileKey:
    x: int
    z: int

    @property
    def name(self) -> str:
        return f"tile_{self.x}_{self.z}"


def tile_for(x: float, z: float, size: float) -> TileKey:
    return TileKey(math.floor(x / size), math.floor(z / size))


def tile_bounds(key: TileKey, size: float) -> tuple[float, float, float, float]:
    """(min_x, min_z, max_x, max_z) in Godot meters."""
    return key.x * size, key.z * size, (key.x + 1) * size, (key.z + 1) * size


def split_faces_by_tile(
    verts: np.ndarray, faces: np.ndarray, size: float
) -> dict[TileKey, tuple[np.ndarray, np.ndarray]]:
    """Assign each face to the tile containing its centroid and re-index vertices per tile."""
    verts = np.asarray(verts)
    faces = np.asarray(faces)
    if len(faces) == 0:
        return {}
    centroids = verts[faces].mean(axis=1)
    keys = np.column_stack(
        [np.floor(centroids[:, 0] / size), np.floor(centroids[:, 2] / size)]
    ).astype(int)
    groups: dict[TileKey, list[int]] = defaultdict(list)
    for i, (kx, kz) in enumerate(keys):
        groups[TileKey(int(kx), int(kz))].append(i)
    out: dict[TileKey, tuple[np.ndarray, np.ndarray]] = {}
    for key, idx in groups.items():
        f = faces[idx]
        used, inverse = np.unique(f, return_inverse=True)
        out[key] = (verts[used], inverse.reshape(f.shape))
    return out
