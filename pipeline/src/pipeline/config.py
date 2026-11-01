"""Typed access to config.yaml. Every tunable number comes from here, never inline."""

from __future__ import annotations

from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

import yaml

MPH_TO_MPS = 0.44704


@dataclass(frozen=True)
class BBox:
    south: float
    west: float
    north: float
    east: float

    def as_overpass(self) -> str:
        return f"{self.south},{self.west},{self.north},{self.east}"


@dataclass
class Config:
    raw: dict[str, Any]
    root: Path = field(default_factory=Path.cwd)

    @classmethod
    def load(cls, path: str | Path = "config.yaml") -> Config:
        path = Path(path)
        with path.open() as f:
            return cls(raw=yaml.safe_load(f), root=path.parent.resolve())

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
        return (self.root / self.raw["paths"][key]).resolve()

    def default_maxspeed_mps(self, highway_class: str) -> float | None:
        mph = self.roads["default_maxspeed_mph"].get(highway_class)
        return None if mph is None else float(mph) * MPH_TO_MPS
