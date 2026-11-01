"""DEM sampling and heightmap meshes."""

from __future__ import annotations

from pathlib import Path

import numpy as np

from pipeline.projection import LocalFrame


class Dem:
    """Thin wrapper over a GeoTIFF that samples elevation at UTM coordinates."""

    def __init__(self, path: Path, epsg: int):
        import rasterio
        from pyproj import Transformer

        self.ds = rasterio.open(path)
        self.to_dem = Transformer.from_crs(f"EPSG:{epsg}", self.ds.crs, always_xy=True)
        self.nodata = self.ds.nodata

    def sample_utm(self, en: np.ndarray) -> np.ndarray:
        xs, ys = self.to_dem.transform(en[:, 0], en[:, 1])
        vals = np.array([v[0] for v in self.ds.sample(zip(xs, ys, strict=True))], dtype=np.float64)
        if self.nodata is not None:
            vals[vals == self.nodata] = np.nan
        return vals

    def close(self) -> None:
        self.ds.close()


def grid_mesh(
    frame: LocalFrame,
    dem: Dem,
    min_x: float,
    min_z: float,
    size: float,
    spacing: float,
) -> tuple[np.ndarray, np.ndarray]:
    """Flat-shaded heightmap for one tile in Godot axes. Returns (verts, faces)."""
    n = int(round(size / spacing)) + 1
    xs = min_x + np.arange(n) * spacing
    zs = min_z + np.arange(n) * spacing
    gx, gz = np.meshgrid(xs, zs, indexing="xy")
    local_en = np.column_stack([gx.ravel(), -gz.ravel()])
    utm = local_en + np.array([frame.origin_e, frame.origin_n])
    h = dem.sample_utm(utm)
    h = np.where(np.isnan(h), np.nanmean(h) if np.any(~np.isnan(h)) else 0.0, h)
    verts = frame.local_to_godot(local_en, h)
    faces = []
    for r in range(n - 1):
        for c in range(n - 1):
            i = r * n + c
            faces.append([i, i + n, i + 1])
            faces.append([i + 1, i + n, i + n + 1])
    return verts, np.array(faces, dtype=np.int64)
