"""Typed access to config.yaml. Every tunable number comes from here, never inline."""

from __future__ import annotations

from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

import yaml

MPH_TO_MPS = 0.44704


def _deep_merge(base: dict[str, Any], over: dict[str, Any]) -> dict[str, Any]:
    out = dict(base)
    for k, v in over.items():
        if isinstance(v, dict) and isinstance(out.get(k), dict):
            out[k] = _deep_merge(out[k], v)
        else:
            out[k] = v
    return out


@dataclass(frozen=True)
class BBox:
    south: float
    west: float
    north: float
    east: float

    def quadrants(self) -> list[BBox]:
        """The four equal sub-boxes, for splitting an Overpass query the server times out on."""
        mid_lat = (self.south + self.north) / 2.0
        mid_lon = (self.west + self.east) / 2.0
        return [
            BBox(self.south, self.west, mid_lat, mid_lon),
            BBox(self.south, mid_lon, mid_lat, self.east),
            BBox(mid_lat, self.west, self.north, mid_lon),
            BBox(mid_lat, mid_lon, self.north, self.east),
        ]

    def as_overpass(self) -> str:
        return f"{self.south},{self.west},{self.north},{self.east}"


@dataclass
class Config:
    raw: dict[str, Any]
    root: Path = field(default_factory=Path.cwd)

    @classmethod
    def load(cls, path: str | Path = "config.yaml", city: str = "bend") -> Config:
        """Shared config deep-merged with cities/<city>.yaml (city values win)."""
        path = Path(path)
        with path.open() as f:
            raw = yaml.safe_load(f)
        city_path = path.parent / "cities" / f"{city}.yaml"
        if not city_path.exists():
            known = sorted(p.stem for p in (path.parent / "cities").glob("*.yaml"))
            raise FileNotFoundError(f"no city config {city_path}; known cities: {known}")
        with city_path.open() as f:
            raw = _deep_merge(raw, yaml.safe_load(f))
        return cls(raw=raw, root=path.parent.resolve())

    @property
    def city_id(self) -> str:
        return str(self.raw["city"]["id"])

    @property
    def city(self) -> dict[str, Any]:
        return self.raw["city"]

    @property
    def epsg(self) -> int:
        return int(self.raw["crs"]["epsg"])

    @property
    def origin_latlon(self) -> tuple[float, float]:
        o = self.raw["origin"]
        return float(o["lat"]), float(o["lon"])

    @property
    def base_elevation_m(self) -> float | None:
        v = self.raw["origin"].get("base_elevation_m")
        return None if v is None else float(v)

    @property
    def bbox(self) -> BBox:
        b = self.raw["bbox"]
        return BBox(float(b["south"]), float(b["west"]), float(b["north"]), float(b["east"]))

    @property
    def tile_size_m(self) -> float:
        return float(self.raw["tiles"]["size_m"])

    @property
    def roads(self) -> dict[str, Any]:
        return self.raw["roads"]

    @property
    def drivable_classes(self) -> list[str]:
        return list(self.roads["drivable_classes"])

    @property
    def control_node_tags(self) -> list[str]:
        return list(self.raw["controls"]["node_tags"])

    def path(self, key: str) -> Path:
        return (self.root / self.raw["paths"][key].format(city=self.city_id)).resolve()

    def default_maxspeed_mps(self, highway_class: str) -> float | None:
        mph = self.roads["default_maxspeed_mph"].get(highway_class)
        return None if mph is None else float(mph) * MPH_TO_MPS
