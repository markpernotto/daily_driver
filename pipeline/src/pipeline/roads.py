"""Road attribute rules and ribbon geometry.

Pure functions over plain data so they are unit-testable without network or DEM access.
"""

from __future__ import annotations

import re
from dataclasses import dataclass, field

import numpy as np

from pipeline.config import MPH_TO_MPS

_NUM = re.compile(r"^\s*([0-9]+(?:\.[0-9]+)?)\s*(mph|km/h|kph|knots|m|ft|')?\s*$", re.I)


@dataclass
class Way:
    """A drivable OSM way with the attributes rules enforcement needs."""

    osm_id: int
    highway: str
    node_ids: list[int]
    tags: dict[str, str] = field(default_factory=dict)

    @property
    def is_roundabout(self) -> bool:
        return self.tags.get("junction") in ("roundabout", "circular")

    @property
    def oneway(self) -> int:
        """1 forward, -1 reversed, 0 two-way. Roundabouts are implicitly one-way."""
        v = self.tags.get("oneway")
        if v in ("yes", "true", "1"):
            return 1
        if v == "-1":
            return -1
        if v in ("no", "false", "0"):
            return 0
        return 1 if self.is_roundabout else 0

    @property
    def is_bridge(self) -> bool:
        return self.tags.get("bridge", "no") not in ("no", "")

    @property
    def lanes(self) -> int | None:
        v = self.tags.get("lanes")
        try:
            return int(float(v)) if v else None
        except ValueError:
            return None


def parse_length_m(value: str | None) -> float | None:
    """Parse an OSM width-like value to meters. Accepts '7', '7 m', '24 ft', "24'"."""
    if not value:
        return None
    m = _NUM.match(value)
    if not m:
        return None
    num, unit = float(m.group(1)), (m.group(2) or "m").lower()
    if unit in ("ft", "'"):
        return num * 0.3048
    if unit == "m":
        return num
    return None


def parse_maxspeed_mps(value: str | None) -> float | None:
    """Parse an OSM maxspeed to m/s. Bare numbers are km/h per OSM convention."""
    if not value:
        return None
    m = _NUM.match(value)
    if not m:
        return None
    num, unit = float(m.group(1)), (m.group(2) or "km/h").lower()
    if unit == "mph":
        return num * MPH_TO_MPS
    if unit in ("km/h", "kph"):
        return num / 3.6
    if unit == "knots":
        return num * 0.514444
    return None


def road_width_m(way: Way, roads_cfg: dict) -> float:
    """`width` tag, else lanes × lane width + shoulders (never under the class default),
    else per-class default, else residential default."""
    w = parse_length_m(way.tags.get("width"))
    if w is not None and w > 0:
        return w
    defaults = roads_cfg["default_width_m"]
    default = float(defaults.get(way.highway, defaults["residential"]))
    if way.lanes:
        lanes_w = way.lanes * float(roads_cfg["lane_width_m"]) + 2.0 * float(
            roads_cfg.get("shoulder_m", 0.0)
        )
        return max(lanes_w, default)
    return default


def road_maxspeed_mps(way: Way, roads_cfg: dict) -> float:
    v = parse_maxspeed_mps(way.tags.get("maxspeed"))
    if v is not None:
        return v
    defaults = roads_cfg["default_maxspeed_mph"]
    return float(defaults.get(way.highway, defaults["residential"])) * MPH_TO_MPS


def class_lift_m(way: Way, roads_cfg: dict) -> float:
    base_class = way.highway.removesuffix("_link")
    mm = roads_cfg["class_offset_mm"].get(base_class, 0)
    return float(roads_cfg["lift_m"]) + float(mm) / 1000.0


def resample_3d(points_xyz: np.ndarray, spacing: float) -> np.ndarray:
    """Linear resample of a 3-D polyline at roughly even spacing (for grading samples)."""
    pts = np.asarray(points_xyz, dtype=np.float64)
    if len(pts) < 2:
        return pts
    seg = np.linalg.norm(np.diff(pts[:, [0, 2]], axis=0), axis=1)
    s = np.concatenate([[0.0], np.cumsum(seg)])
    n = max(2, int(np.ceil(s[-1] / spacing)) + 1)
    t = np.linspace(0.0, s[-1], n)
    return np.column_stack([np.interp(t, s, pts[:, i]) for i in range(3)])


def densify(points: np.ndarray, spacing: float) -> np.ndarray:
    """Resample a 2-D polyline (N, 2) to roughly even spacing, keeping original vertices."""
    return densify_indexed(points, spacing)[0]


def densify_indexed(points: np.ndarray, spacing: float) -> tuple[np.ndarray, np.ndarray]:
    """densify() plus the index of each original vertex in the dense output."""
    pts = np.asarray(points, dtype=np.float64)
    if len(pts) < 2:
        return pts, np.arange(len(pts))
    out = [pts[0]]
    index = [0]
    for a, b in zip(pts[:-1], pts[1:], strict=True):
        seg = b - a
        length = float(np.hypot(*seg))
        n = max(1, int(np.ceil(length / spacing)))
        for i in range(1, n + 1):
            out.append(a + seg * (i / n))
        index.append(len(out) - 1)
    return np.array(out), np.array(index)


def smooth_heights(heights: np.ndarray, window: int) -> np.ndarray:
    """Centered moving average with edge padding. Window is forced odd and ≥ 1."""
    h = np.asarray(heights, dtype=np.float64)
    window = max(1, int(window) | 1)
    if window == 1 or len(h) < 3:
        return h.copy()
    half = window // 2
    padded = np.pad(h, half, mode="edge")
    kernel = np.ones(window) / window
    return np.convolve(padded, kernel, mode="valid")


def bridge_heights(heights: np.ndarray) -> np.ndarray:
    """Linear interpolation from first to last sample, ignoring the DEM in between."""
    h = np.asarray(heights, dtype=np.float64)
    if len(h) < 2:
        return h.copy()
    return np.linspace(h[0], h[-1], len(h))


def ribbon_mesh(
    centerline_xyz: np.ndarray,
    width: float,
    left_y: np.ndarray | None = None,
    right_y: np.ndarray | None = None,
) -> tuple[np.ndarray, np.ndarray]:
    """Extrude a ribbon along a 3-D centerline (N, 3) in Godot axes (Y up).

    Flat across its width unless left_y/right_y give the edge heights (cross-slope on terrain).
    Returns (vertices (2N, 3), faces (2(N-1), 3)) with counter-clockwise winding seen from +Y.
    """
    c = np.asarray(centerline_xyz, dtype=np.float64)
    n = len(c)
    if n < 2:
        raise ValueError("ribbon needs at least two centerline points")
    # Tangent in the XZ plane, central differences.
    t = np.zeros_like(c)
    t[1:-1] = c[2:] - c[:-2]
    t[0] = c[1] - c[0]
    t[-1] = c[-1] - c[-2]
    t[:, 1] = 0.0
    norms = np.linalg.norm(t, axis=1)
    norms[norms == 0] = 1.0
    t /= norms[:, None]
    # Left normal in XZ: rotate tangent (x, z) by +90° about Y → (z, -x)... for Y-up with -Z
    # forward, left of travel direction (tx, tz) is (tz, -tx).
    left = np.column_stack([t[:, 2], np.zeros(n), -t[:, 0]])
    half = width / 2.0
    verts = np.empty((2 * n, 3))
    verts[0::2] = c + left * half
    verts[1::2] = c - left * half
    if left_y is not None:
        verts[0::2, 1] = left_y
    if right_y is not None:
        verts[1::2, 1] = right_y
    faces = []
    for i in range(n - 1):
        l0, r0, l1, r1 = 2 * i, 2 * i + 1, 2 * i + 2, 2 * i + 3
        faces.append([l0, r0, l1])
        faces.append([r0, r1, l1])
    return verts, np.array(faces, dtype=np.int64)


def offset_polyline(centerline_xyz: np.ndarray, offset: float) -> np.ndarray:
    """Shift a 3-D polyline sideways in the XZ plane: positive offset is left of travel."""
    c = np.asarray(centerline_xyz, dtype=np.float64)
    t = np.zeros_like(c)
    t[1:-1] = c[2:] - c[:-2]
    t[0] = c[1] - c[0]
    t[-1] = c[-1] - c[-2]
    t[:, 1] = 0.0
    norms = np.linalg.norm(t, axis=1)
    norms[norms == 0] = 1.0
    t /= norms[:, None]
    left = np.column_stack([t[:, 2], np.zeros(len(c)), -t[:, 0]])
    return c + left * offset


def height_across(
    left_y: np.ndarray, right_y: np.ndarray, half: float, offset: float
) -> np.ndarray:
    """Height on a ribbon at a lateral offset (left positive), linear between its edges."""
    t = (offset + half) / (2.0 * half) if half > 0 else 0.5
    return right_y + (left_y - right_y) * t


def marking_offsets(way: Way, width: float, roads_cfg: dict) -> list[tuple[float, str]]:
    """Lateral offsets (m, left positive) and kinds ("center", "lane", "edge") of painted lines.

    Lane count comes from the `lanes` tag, else the width divided by the configured lane width.
    """
    mc = roads_cfg["markings"]
    if not mc.get("enabled", True) or way.highway in mc.get("skip_classes", []):
        return []
    lane_w = float(roads_cfg["lane_width_m"])
    n = way.lanes or max(1, int(round(width / lane_w)))
    spacing = width / n
    out: list[tuple[float, str]] = []
    if way.oneway:
        out += [(width / 2.0 - spacing * k, "lane") for k in range(1, n)]
    else:
        out.append((0.0, "center"))
        out += [(s * spacing * k, "lane") for k in range(1, n // 2) for s in (1.0, -1.0)]
    inset = width / 2.0 - float(mc["edge_inset_m"])
    if inset > 0.5:
        out += [(inset, "edge"), (-inset, "edge")]
    return out


def keep_outside(points_xyz: np.ndarray, circles: list[tuple[np.ndarray, float]]) -> np.ndarray:
    """Boolean mask of polyline points farther than each circle's radius (XZ distance)."""
    p = np.asarray(points_xyz, dtype=np.float64)
    keep = np.ones(len(p), dtype=bool)
    for center, radius in circles:
        d = np.hypot(p[:, 0] - center[0], p[:, 2] - center[2])
        keep &= d > radius
    return keep


def runs(mask: np.ndarray, min_len: int = 2) -> list[np.ndarray]:
    """Index arrays of consecutive True runs at least min_len long."""
    out: list[np.ndarray] = []
    start = None
    for i, v in enumerate(list(mask) + [False]):
        if v and start is None:
            start = i
        elif not v and start is not None:
            if i - start >= min_len:
                out.append(np.arange(start, i))
            start = None
    return out


def disc_ring(center_xyz: np.ndarray, radius: float, segments: int = 16) -> np.ndarray:
    """Ring vertices (segments, 3) of a junction disc at the center's height."""
    cx, cy, cz = (float(v) for v in center_xyz)
    ang = np.linspace(0, 2 * np.pi, segments, endpoint=False)
    return np.column_stack(
        [cx + radius * np.cos(ang), np.full(segments, cy), cz + radius * np.sin(ang)]
    )


def disc_mesh(
    center_xyz: np.ndarray, radius: float, segments: int = 16, ring_y: np.ndarray | None = None
) -> tuple[np.ndarray, np.ndarray]:
    """A filled disc for junction nodes, Y up; flat unless ring_y lifts its rim to the ground."""
    cx, cy, cz = (float(v) for v in center_xyz)
    ring = disc_ring(center_xyz, radius, segments)
    if ring_y is not None:
        ring[:, 1] = ring_y
    verts = np.vstack([[cx, cy, cz], ring])
    faces = np.array([[0, 1 + (i + 1) % segments, 1 + i] for i in range(segments)], dtype=np.int64)
    return verts, faces
