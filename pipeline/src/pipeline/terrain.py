"""DEM sampling and the heightfield that terrain tiles and road profiles share.

Roads and terrain must agree, or a road sampled straight from the DEM dips under the coarser
terrain mesh between grid points. So the DEM is resampled once onto a regular grid aligned
to the tile grid (the Heightfield), roads take their heights from that grid with the same
triangle interpolation the mesh uses, and the grid is then graded under each road.
"""

from __future__ import annotations

from pathlib import Path

import numpy as np

from pipeline.projection import LocalFrame


class Dem:
    """A GeoTIFF loaded into memory, sampled bilinearly at UTM coordinates."""

    def __init__(self, path: Path, epsg: int):
        import rasterio
        from pyproj import Transformer

        with rasterio.open(path) as ds:
            self.data = ds.read(1).astype(np.float64)
            if ds.nodata is not None:
                self.data[self.data == ds.nodata] = np.nan
            self.inv = ~ds.transform
            self.to_dem = Transformer.from_crs(f"EPSG:{epsg}", ds.crs.to_wkt(), always_xy=True)
        self.rows, self.cols = self.data.shape

    def sample_utm(self, en: np.ndarray) -> np.ndarray:
        """Elevation at (N, 2) UTM east/north; NaN outside the raster or over nodata."""
        en = np.asarray(en, dtype=np.float64)
        xs, ys = self.to_dem.transform(en[:, 0], en[:, 1])
        c, r = self.inv * (np.asarray(xs), np.asarray(ys))
        c = np.asarray(c) - 0.5  # pixel centers
        r = np.asarray(r) - 0.5
        out = np.full(len(en), np.nan)
        ok = (c >= 0) & (r >= 0) & (c <= self.cols - 1) & (r <= self.rows - 1)
        c0 = np.clip(np.floor(c[ok]).astype(int), 0, self.cols - 2)
        r0 = np.clip(np.floor(r[ok]).astype(int), 0, self.rows - 2)
        fc = c[ok] - c0
        fr = r[ok] - r0
        d = self.data
        out[ok] = (
            d[r0, c0] * (1 - fc) * (1 - fr)
            + d[r0, c0 + 1] * fc * (1 - fr)
            + d[r0 + 1, c0] * (1 - fc) * fr
            + d[r0 + 1, c0 + 1] * fc * fr
        )
        return out

    def close(self) -> None:
        self.data = np.zeros((0, 0))


class Heightfield:
    """Regular elevation grid in Godot X/Z, aligned to the tile grid, absolute elevations."""

    def __init__(self, min_x: float, min_z: float, spacing: float, heights: np.ndarray):
        self.min_x = min_x
        self.min_z = min_z
        self.spacing = spacing
        self.h = heights  # [row (z), col (x)]
        self.rows, self.cols = heights.shape

    @classmethod
    def from_dem(
        cls,
        frame: LocalFrame,
        dem: Dem,
        min_x: float,
        min_z: float,
        max_x: float,
        max_z: float,
        spacing: float,
        tile_size: float,
    ) -> Heightfield:
        """Sample the DEM on a grid whose origin and extent snap to whole tiles."""
        min_x = np.floor(min_x / tile_size) * tile_size
        min_z = np.floor(min_z / tile_size) * tile_size
        max_x = np.ceil(max_x / tile_size) * tile_size
        max_z = np.ceil(max_z / tile_size) * tile_size
        cols = int(round((max_x - min_x) / spacing)) + 1
        rows = int(round((max_z - min_z) / spacing)) + 1
        xs = min_x + np.arange(cols) * spacing
        zs = min_z + np.arange(rows) * spacing
        gx, gz = np.meshgrid(xs, zs, indexing="xy")
        local_en = np.column_stack([gx.ravel(), -gz.ravel()])
        h = dem.sample_utm(local_en + np.array([frame.origin_e, frame.origin_n]))
        fill = float(np.nanmean(h)) if np.any(~np.isnan(h)) else frame.base_elevation
        h = np.where(np.isnan(h), fill, h).reshape(rows, cols)
        return cls(float(min_x), float(min_z), spacing, h)

    def height_at(self, x: np.ndarray, z: np.ndarray) -> np.ndarray:
        """Elevation at Godot (x, z), interpolated on the same triangles the tile mesh draws."""
        x = np.asarray(x, dtype=np.float64)
        z = np.asarray(z, dtype=np.float64)
        fx = (x - self.min_x) / self.spacing
        fz = (z - self.min_z) / self.spacing
        c0 = np.clip(np.floor(fx).astype(int), 0, self.cols - 2)
        r0 = np.clip(np.floor(fz).astype(int), 0, self.rows - 2)
        u = np.clip(fx - c0, 0.0, 1.0)
        v = np.clip(fz - r0, 0.0, 1.0)
        h00 = self.h[r0, c0]
        h01 = self.h[r0, c0 + 1]
        h10 = self.h[r0 + 1, c0]
        h11 = self.h[r0 + 1, c0 + 1]
        # Cell split along the (r+1, c) to (r, c+1) diagonal, as in tile_mesh.
        lower = h00 + u * (h01 - h00) + v * (h10 - h00)
        upper = h11 + (1 - u) * (h10 - h11) + (1 - v) * (h01 - h11)
        return np.where(u + v <= 1.0, lower, upper)

    def carve(
        self,
        xz: np.ndarray,
        heights: np.ndarray,
        radius: np.ndarray,
        below: float,
        inner_radius: np.ndarray | None = None,
        slope: float = 2.0,
        max_band_m: float = 40.0,
    ) -> None:
        """Grade the grid to the roads with sloped shoulders.

        A vertex under a road ribbon (within inner_radius of a sample) takes the LOWEST
        such road's height minus `below`, so no ground pokes through where a steep side
        street meets a main road. Outside the ribbon the ground blends from the road
        height back to the natural terrain over a band of `radius - inner_radius` or
        `slope` x the height difference, whichever is longer (capped at max_band_m), so
        raised roads get embankments and sunken ones get cuttings instead of cliffs."""
        xz = np.asarray(xz, dtype=np.float64)
        heights = np.asarray(heights, dtype=np.float64)
        radius = np.broadcast_to(np.asarray(radius, dtype=np.float64), (len(xz),))
        if inner_radius is None:
            inner_radius = radius
        inner_radius = np.broadcast_to(np.asarray(inner_radius, dtype=np.float64), (len(xz),))
        if len(xz) == 0:
            return
        natural = self.h.copy()
        covered = np.full(self.h.shape, np.inf)
        best = np.full(self.h.shape, np.inf)  # nearest sample distance
        nearest_h = np.zeros(self.h.shape)
        nearest_inner = np.zeros(self.h.shape)
        nearest_margin = np.zeros(self.h.shape)
        reach = int(np.ceil(max_band_m / self.spacing)) + 1
        cc = np.round((xz[:, 0] - self.min_x) / self.spacing).astype(int)
        rc = np.round((xz[:, 1] - self.min_z) / self.spacing).astype(int)
        margin = radius - inner_radius
        for dr in range(-reach, reach + 1):
            for dc in range(-reach, reach + 1):
                r = rc + dr
                c = cc + dc
                ok = (r >= 0) & (r < self.rows) & (c >= 0) & (c < self.cols)
                vx = self.min_x + c * self.spacing
                vz = self.min_z + r * self.spacing
                d = np.hypot(vx - xz[:, 0], vz - xz[:, 1])
                ok &= d <= inner_radius + max_band_m
                if not ok.any():
                    continue
                ri, ci, di, hi = r[ok], c[ok], d[ok], heights[ok]
                under = di <= inner_radius[ok]
                if under.any():
                    np.minimum.at(covered, (ri[under], ci[under]), hi[under])
                np.minimum.at(best, (ri, ci), di)
                win = di <= best[ri, ci]
                nearest_h[ri[win], ci[win]] = hi[win]
                nearest_inner[ri[win], ci[win]] = inner_radius[ok][win]
                nearest_margin[ri[win], ci[win]] = margin[ok][win]
        is_covered = np.isfinite(covered)
        self.h[is_covered] = covered[is_covered] - below
        band_zone = np.isfinite(best) & ~is_covered
        if band_zone.any():
            road_h = nearest_h[band_zone] - below
            nat = natural[band_zone]
            dist_out = best[band_zone] - nearest_inner[band_zone]
            band = np.maximum(nearest_margin[band_zone], slope * np.abs(nat - road_h))
            band = np.clip(band, 1.0, max_band_m)
            t = np.clip(dist_out / band, 0.0, 1.0)
            self.h[band_zone] = road_h + t * (nat - road_h)

    def covers_tile(self, min_x: float, min_z: float, size: float) -> bool:
        n = int(round(size / self.spacing)) + 1
        c0 = int(round((min_x - self.min_x) / self.spacing))
        r0 = int(round((min_z - self.min_z) / self.spacing))
        return c0 >= 0 and r0 >= 0 and c0 + n <= self.cols and r0 + n <= self.rows

    def tile_mesh(
        self, frame: LocalFrame, min_x: float, min_z: float, size: float, step: int = 1
    ) -> tuple[np.ndarray, np.ndarray]:
        """Verts and faces for one tile in Godot axes, flat-shaded, Y relative to the frame.
        `step` > 1 keeps every step-th grid line (the far, low-detail tiles)."""
        full = int(round(size / self.spacing)) + 1
        c0 = int(round((min_x - self.min_x) / self.spacing))
        r0 = int(round((min_z - self.min_z) / self.spacing))
        block = self.h[r0 : r0 + full, c0 : c0 + full]
        if block.shape != (full, full):
            raise ValueError(f"tile at ({min_x}, {min_z}) lies outside the heightfield")
        keep = np.unique(np.append(np.arange(0, full, max(1, step)), full - 1))
        block = block[np.ix_(keep, keep)]
        n = keep.size
        xs = min_x + keep * self.spacing
        zs = min_z + keep * self.spacing
        gx, gz = np.meshgrid(xs, zs, indexing="xy")
        verts = np.column_stack([gx.ravel(), block.ravel() - frame.base_elevation, gz.ravel()])
        idx = np.arange(n * n).reshape(n, n)
        i = idx[:-1, :-1].ravel()
        faces = np.vstack(
            [
                np.column_stack([i, i + n, i + 1]),
                np.column_stack([i + 1, i + n, i + n + 1]),
            ]
        )
        return verts, faces.astype(np.int64)
