"""WGS84 ↔ UTM ↔ Godot local coordinates.

Godot axes: UTM east → +X, UTM north → −Z, elevation → +Y.
"""

from __future__ import annotations

from dataclasses import dataclass

import numpy as np
from pyproj import Transformer


@dataclass(frozen=True)
class LocalFrame:
    """A projected frame with a local origin so coordinates stay small."""

    epsg: int
    origin_e: float
    origin_n: float
    base_elevation: float = 0.0

    @classmethod
    def from_origin(
        cls, lat: float, lon: float, epsg: int, base_elevation: float = 0.0
    ) -> LocalFrame:
        tf = Transformer.from_crs("EPSG:4326", f"EPSG:{epsg}", always_xy=True)
        e, n = tf.transform(lon, lat)
        return cls(epsg=epsg, origin_e=float(e), origin_n=float(n), base_elevation=base_elevation)

    def _transformer(self) -> Transformer:
        return Transformer.from_crs("EPSG:4326", f"EPSG:{self.epsg}", always_xy=True)

    def latlon_to_local(self, lats: np.ndarray, lons: np.ndarray) -> np.ndarray:
        """Return an (N, 2) array of local (east, north) meters relative to the origin."""
        e, n = self._transformer().transform(np.asarray(lons), np.asarray(lats))
        return np.column_stack([np.asarray(e) - self.origin_e, np.asarray(n) - self.origin_n])

    def latlon_to_utm(self, lats: np.ndarray, lons: np.ndarray) -> np.ndarray:
        e, n = self._transformer().transform(np.asarray(lons), np.asarray(lats))
        return np.column_stack([e, n])

    def local_to_godot(self, en: np.ndarray, elevation: np.ndarray | float) -> np.ndarray:
        """(east, north) local meters + absolute elevation → Godot (x, y, z)."""
        en = np.asarray(en, dtype=np.float64)
        elev = np.broadcast_to(np.asarray(elevation, dtype=np.float64), (en.shape[0],))
        return np.column_stack([en[:, 0], elev - self.base_elevation, -en[:, 1]])

    def godot_to_local(self, xyz: np.ndarray) -> np.ndarray:
        xyz = np.asarray(xyz, dtype=np.float64)
        return np.column_stack([xyz[:, 0], -xyz[:, 2]])
