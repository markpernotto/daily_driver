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


_BIKE_LANES = ("lane", "track", "opposite_lane")


def bike_lane_sides(way: Way) -> tuple[bool, bool]:
    """Whether a painted or separated bike lane runs on the (left, right) of the way's
    point order. `cycleway=lane` is both sides on a two-way road and the right of travel
    on a one-way road."""
    t = way.tags
    both = t.get("cycleway:both") in _BIKE_LANES
    left = both or t.get("cycleway:left") in _BIKE_LANES
    right = both or t.get("cycleway:right") in _BIKE_LANES
    if t.get("cycleway") in _BIKE_LANES:
        if way.oneway == 0:
            left = right = True
        elif way.oneway > 0:
            right = True
        else:
            left = True
    return left, right


def driving_lanes(way: Way) -> int:
    """`lanes`, else one each way (one on a one-way road or roundabout). Counting lanes
    from the road's width painted bike lanes and parking as extra traffic lanes."""
    return way.lanes or (1 if way.oneway else 2)


def road_width_m(way: Way, roads_cfg: dict) -> float:
    """`width` tag, else lanes × lane width + bike lanes + shoulders (never under the class
    default; a roundabout's ring has no class floor), else per-class default, else
    residential default."""
    w = parse_length_m(way.tags.get("width"))
    if w is not None and w > 0:
        return w
    defaults = roads_cfg["default_width_m"]
    default = float(defaults.get(way.highway, defaults["residential"]))
    bl, br = bike_lane_sides(way)
    bikes = (int(bl) + int(br)) * float(roads_cfg.get("bike_lane_m", 1.5))
    shoulders = 2.0 * float(roads_cfg.get("shoulder_m", 0.0))
    lane_w = float(roads_cfg["lane_width_m"])
    if way.is_roundabout:
        return driving_lanes(way) * lane_w + bikes + shoulders
    if way.oneway:
        # One half of a divided road: the class default is a two-way width, and two
        # halves at full width overlapped (a kerb down the middle of Reed Market Road).
        default *= float(roads_cfg.get("oneway_width_factor", 0.6))
    if way.lanes or bikes:
        return max(driving_lanes(way) * lane_w + bikes + shoulders, default)
    return default


@dataclass
class LaneLayout:
    """Where a way's lanes are, across the road (metres, left of the point order
    positive). `lanes` holds (centre offset, +1 along the point order or -1 against)."""

    lane_w: float
    lanes: list[tuple[float, int]]
    centre_turn_m: float  # width of a shared centre turn lane (0: none)
    left_edge: float  # outer edge of the driving lanes on each side
    right_edge: float
    bike_left: bool
    bike_right: bool

    def kerb_offsets(self, travel: int, drive_side: str) -> list[float]:
        """Distances from the centreline toward the kerb side of travel (the right in
        right-hand traffic) of the lanes going `travel` (+1/-1), kerb lane first."""
        ks = (-1.0 if drive_side == "right" else 1.0) * travel
        return sorted((o * ks for o, d in self.lanes if d == travel), reverse=True)


def lane_layout(way: Way, width: float, roads_cfg: dict, drive_side: str = "right") -> LaneLayout:
    """Driving lanes side by side with any bike lanes outside them, the block centred in
    the road (parking and shoulders take what is left at the kerbs)."""
    lane_cfg = float(roads_cfg["lane_width_m"])
    bike_w = float(roads_cfg.get("bike_lane_m", 1.5))
    bl, br = bike_lane_sides(way)
    n = driving_lanes(way)
    t = way.tags
    if way.oneway:
        fwd, bwd, centre = n, 0, 0
    else:

        def _int(key: str) -> int | None:
            try:
                return int(float(t[key])) if key in t else None
            except ValueError:
                return None

        f, b = _int("lanes:forward"), _int("lanes:backward")
        if f is None and b is None:
            f = b = max(1, n // 2)
        elif f is None:
            f = max(1, n - b)
        elif b is None:
            b = max(1, n - f)
        fwd, bwd = f, b
        centre = max(0, n - f - b) if way.lanes else 0
        both = _int("lanes:both_ways")
        if both:
            centre = both
    count = fwd + bwd + centre
    room = width - bike_w * (int(bl) + int(br)) - 0.5
    lane_w = max(2.5, min(lane_cfg, room / max(count, 1)))
    lanes: list[tuple[float, int]] = []
    s = -1.0 if drive_side == "right" else 1.0  # side of the point order traffic along it keeps to
    if way.oneway:
        travel = 1 if way.oneway > 0 else -1
        total = n * lane_w + bike_w * (int(bl) + int(br))
        left = total / 2.0 - (bike_w if bl else 0.0)
        for j in range(n):
            lanes.append((left - lane_w * (j + 0.5), travel))
        left_edge, right_edge = left, left - n * lane_w
        c = 0.0
    else:
        c = centre * lane_w
        for i in range(fwd):
            lanes.append((s * (c / 2.0 + lane_w * (i + 0.5)), 1))
        for i in range(bwd):
            lanes.append((-s * (c / 2.0 + lane_w * (i + 0.5)), -1))
        n_left = bwd if s < 0 else fwd
        n_right = fwd if s < 0 else bwd
        left_edge = c / 2.0 + n_left * lane_w
        right_edge = -(c / 2.0 + n_right * lane_w)
    return LaneLayout(lane_w, lanes, c, left_edge, right_edge, bl, br)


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


def smooth_heights(
    heights: np.ndarray, window: int, s: np.ndarray | None = None, spacing_m: float = 1.0
) -> np.ndarray:
    """Centered moving average with edge padding. Window is forced odd and ≥ 1.

    With `s` (distance along the line per sample) the window is a distance,
    `window × spacing_m`, averaged on a 1 m resampling of the profile. Densified lines keep
    their OSM nodes, so samples are uneven; a window of N samples jumps by a whole
    sample spacing between two nodes a metre apart, which on a hill put a 25 cm step in
    the road (Pilot Butte Road)."""
    h = np.asarray(heights, dtype=np.float64)
    window = max(1, int(window) | 1)
    if window == 1 or len(h) < 3:
        return h.copy()
    if s is not None:
        s = np.asarray(s, dtype=np.float64)
        length = float(s[-1] - s[0])
        if length <= 0.0:
            return h.copy()
        grid = np.linspace(s[0], s[-1], max(2, int(np.ceil(length)) + 1))
        step = float(grid[1] - grid[0])
        hg = np.interp(grid, s, h)
        half_n = max(1, int(round(window * float(spacing_m) / 2.0 / step)))
        padded = np.pad(hg, half_n, mode="edge")
        csum = np.concatenate([[0.0], np.cumsum(padded)])
        box = (csum[2 * half_n + 1 :] - csum[: -(2 * half_n + 1)]) / (2 * half_n + 1)
        return np.interp(s, grid, box)
    half = window // 2
    padded = np.pad(h, half, mode="edge")
    kernel = np.ones(window) / window
    return np.convolve(padded, kernel, mode="valid")


def smooth_raise(base: np.ndarray, need: np.ndarray, k: int) -> np.ndarray:
    """Heights at least `need` everywhere, lifted from `base` smoothly along the line: the
    lift `need - base` (clipped at 0) goes through a running max over ±k samples, then a
    moving average over the same window. Every value averaged at a sample is at least
    that sample's lift, so the result never drops below `need`, and the lift has no
    sample-to-sample ripple from the ground it clears."""
    b = np.asarray(base, dtype=np.float64)
    lift = np.maximum(np.asarray(need, dtype=np.float64) - b, 0.0)
    if k <= 0 or len(lift) < 2:
        return b + lift
    pad = np.pad(lift, k, mode="edge")
    win = np.lib.stride_tricks.sliding_window_view(pad, 2 * k + 1)
    peak = win.max(axis=1)
    pad2 = np.pad(peak, k, mode="edge")
    avg = np.lib.stride_tricks.sliding_window_view(pad2, 2 * k + 1).mean(axis=1)
    return b + np.maximum(avg, lift)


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


def marking_offsets(
    way: Way, width: float, roads_cfg: dict, layout: LaneLayout | None = None
) -> list[tuple[float, str]]:
    """Lateral offsets (m, left positive) and kinds ("center", "lane", "edge") of painted
    lines, from the lane layout: a centre line (two, around a centre turn lane), lines
    between lanes going the same way, a solid line inside each bike lane, and edge lines
    at the road's edge where there is no bike lane. Unmarked classes (Bend's residential
    streets) get none unless tagged `lane_markings=yes` or striped for bikes;
    `lane_markings=no` gets none."""
    mc = roads_cfg["markings"]
    if not mc.get("enabled", True) or way.highway in mc.get("skip_classes", []):
        return []
    lay = layout or lane_layout(way, width, roads_cfg)
    lm = way.tags.get("lane_markings")
    if lm == "no":
        return []
    striped = lm == "yes" or lay.bike_left or lay.bike_right
    if way.highway in mc.get("unmarked_classes", []) and not striped:
        return []
    out: list[tuple[float, str]] = []
    if not way.oneway:
        if lay.centre_turn_m > 0:
            # A centre turn lane (both ways): solid yellow toward the through lanes,
            # dashed yellow inside it.
            h = lay.centre_turn_m / 2.0
            out += [
                (h, "center"),
                (-h, "center"),
                (h - 0.3, "center_dash"),
                (-h + 0.3, "center_dash"),
            ]
        else:
            out.append((0.0, "center"))
    # Lines between neighbouring lanes going the same way.
    ordered = sorted(lay.lanes, reverse=True)
    for (o1, d1), (o2, d2) in zip(ordered, ordered[1:], strict=False):
        if d1 == d2:
            out.append(((o1 + o2) / 2.0, "lane"))
    inset = width / 2.0 - float(mc["edge_inset_m"])
    if lay.bike_left:
        out.append((lay.left_edge, "edge"))
    elif inset > 0.5 and way.highway not in mc.get("no_edge_classes", []):
        out.append((inset, "edge"))
    if lay.bike_right:
        out.append((lay.right_edge, "edge"))
    elif inset > 0.5 and way.highway not in mc.get("no_edge_classes", []):
        out.append((-inset, "edge"))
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


# Bridges and underpasses. Bare-earth DEMs (lidar especially) fill the void under a deck at
# ground level and blur the abutment edges, and structures newer than the survey are not in
# the DEM at all, so decks and the roads beneath them need rules rather than samples.


def polyline_s(points: np.ndarray) -> np.ndarray:
    """Cumulative plan distance along a polyline (first two columns)."""
    pts = np.asarray(points, dtype=np.float64)
    if len(pts) < 2:
        return np.zeros(len(pts))
    seg = np.linalg.norm(np.diff(pts[:, :2], axis=0), axis=1)
    return np.concatenate([[0.0], np.cumsum(seg)])


def seg_intersections(a: np.ndarray, b: np.ndarray) -> list[tuple[int, float, int, float]]:
    """Plan crossings of polylines a and b (first two columns): (ia, ta, ib, tb) with
    segment index and parameter along each. Parallel segments never count."""
    a = np.asarray(a, dtype=np.float64)[:, :2]
    b = np.asarray(b, dtype=np.float64)[:, :2]
    if len(a) < 2 or len(b) < 2:
        return []
    p = a[:-1][:, None, :]
    r = (a[1:] - a[:-1])[:, None, :]
    q = b[:-1][None, :, :]
    s = (b[1:] - b[:-1])[None, :, :]
    den = r[..., 0] * s[..., 1] - r[..., 1] * s[..., 0]
    with np.errstate(divide="ignore", invalid="ignore"):
        qp = q - p
        t = (qp[..., 0] * s[..., 1] - qp[..., 1] * s[..., 0]) / den
        u = (qp[..., 0] * r[..., 1] - qp[..., 1] * r[..., 0]) / den
    hit = (np.abs(den) > 1e-9) & (t >= 0) & (t <= 1) & (u >= 0) & (u <= 1)
    out = []
    for ia, ib in zip(*np.nonzero(hit), strict=True):
        out.append((int(ia), float(t[ia, ib]), int(ib), float(u[ia, ib])))
    return out


def abutment_height(ground, end_xy: np.ndarray, out_dir: np.ndarray, margin: float) -> float:
    """Deck height at a bridge end: the highest ground from the end outward along the
    approach for `margin` m, so a way that stops short of the abutment, or a DEM that
    blurs it, still puts the deck on top of the embankment. `ground(xy) -> heights`."""
    d = np.asarray(out_dir, dtype=np.float64)[:2]
    n = float(np.hypot(*d))
    if n < 1e-9 or margin <= 0:
        return float(ground(np.asarray(end_xy)[None, :2])[0])
    steps = np.arange(0.0, margin + 0.5, 1.0)
    pts = np.asarray(end_xy)[:2][None, :] + steps[:, None] * (d / n)[None, :]
    return float(np.max(ground(pts)))


def pin_heights(h: np.ndarray, s: np.ndarray, pins: dict[int, float], blend_m: float) -> np.ndarray:
    """Force sample `i` to `pins[i]` and blend linearly back into the profile over blend_m,
    replacing the (unreliable) samples in between."""
    out = np.asarray(h, dtype=np.float64).copy()
    for i, target in pins.items():
        d = np.abs(s - s[i])
        if blend_m > 0:
            lo, hi = s[i] - blend_m, s[i] + blend_m
            h_lo = float(np.interp(lo, s, h))
            h_hi = float(np.interp(hi, s, h))
            zone = d < blend_m
            side = np.where(s[zone] < s[i], h_lo, h_hi)
            out[zone] = target + (side - target) * (d[zone] / blend_m)
        out[i] = target
    return out


def shift_to_pins(
    h: np.ndarray, s: np.ndarray, pins: dict[int, float], blend_m: float
) -> np.ndarray:
    """Move sample `i` of a profile to `pins[i]` without a notch: the shifts are interpolated
    linearly between pinned samples and fade to zero over `blend_m` past the first and
    last, so the profile keeps its shape. Used to make every way meeting at a junction
    agree on its height (each way is smoothed on its own and they drift apart on slopes)."""
    out = np.asarray(h, dtype=np.float64).copy()
    if not pins:
        return out
    idx = np.array(sorted(pins))
    at = s[idx]
    shift = np.array([pins[int(i)] - out[int(i)] for i in idx])
    blend = max(float(blend_m), 1e-3)
    xs = np.concatenate([[at[0] - blend], at, [at[-1] + blend]])
    ys = np.concatenate([[0.0], shift, [0.0]])
    return out + np.interp(s, xs, ys)


def underpass_heights(
    h: np.ndarray,
    s: np.ndarray,
    crossings: list[tuple[float, float, float]],
    grade: float,
    bottom_radius_m: float = 0.0,
    round_m: float = 0.0,
) -> np.ndarray:
    """Dig a profile under bridges. Each crossing is (s_cross, max_height, half_span):
    samples within half_span of the crossing are void fill and get replaced by a straight
    line between the samples outside, then the whole profile is held at or below
    max_height + grade x distance so the dip is drivable both ways.

    A plain V launched the car off its top edge and slammed it at the bottom at speed.
    With `bottom_radius_m` the bottom is a vertical curve of that radius (a hyperbola
    that runs into the grade), and with `round_m` the dig's top edges are rounded over
    that length; the dig only ever gets deeper, so clearance is kept."""
    filled = np.asarray(h, dtype=np.float64).copy()
    for s_c, _max_h, half in crossings:
        if half > 0:
            zone = np.abs(s - s_c) < half
            keep = ~zone
            if keep.sum() >= 2:
                filled[zone] = np.interp(s[zone], s[keep], filled[keep])
    out = filled.copy()
    for s_c, max_h, _half in crossings:
        x = np.abs(s - s_c)
        if bottom_radius_m > 0:
            a = bottom_radius_m * grade
            out = np.minimum(out, max_h + grade * (np.sqrt(x * x + a * a) - a))
        else:
            out = np.minimum(out, max_h + grade * x)
    if round_m > 0 and crossings and len(s) >= 2:
        # Round the edges by lowering only: a moving average sits below a road that
        # bends down (the top edge) and above one that bends up (the curved bottom), so
        # taking the lower of the two, three times, rounds the top and keeps the bottom.
        grid = np.arange(s[0], s[-1] + 1.0, 1.0)
        g = np.interp(grid, s, out)
        k = max(1, int(round_m))
        kernel = np.ones(2 * k + 1) / (2 * k + 1)
        for _ in range(3):
            pad = np.pad(g, k, mode="edge")
            g = np.minimum(g, np.convolve(pad, kernel, mode="same")[k:-k])
        out = np.minimum(out, np.interp(s, grid, g))
    return out


def underpass_crossings(
    dense: np.ndarray,
    s: np.ndarray,
    node_ids: list[int],
    decks: list[tuple[np.ndarray, np.ndarray, float, set[int]]],
    drop: float,
    margin: float,
) -> list[tuple[float, float, float]]:
    """Where a way passes under bridge decks: (s_cross, max_height, half_span) per crossing
    for underpass_heights(). A deck is (dense_xy, heights, width, node ids); ways sharing a
    node with it are its approaches, not an underpass. `drop` is deck thickness plus the
    required headroom; `margin` widens the void-fill zone beyond the deck edge."""
    out: list[tuple[float, float, float]] = []
    if len(dense) < 2:
        return out
    lo = dense[:, :2].min(axis=0)
    hi = dense[:, :2].max(axis=0)
    mine = set(node_ids)
    for d_pts, d_h, d_w, d_nodes in decks:
        if (d_pts[:, :2].max(axis=0) < lo - 1.0).any() or (
            d_pts[:, :2].min(axis=0) > hi + 1.0
        ).any():
            continue
        if d_nodes & mine:
            continue
        for ia, ta, ib, tb in seg_intersections(dense, d_pts):
            s_c = s[ia] + ta * (s[ia + 1] - s[ia])
            deck_h = d_h[ib] + tb * (d_h[ib + 1] - d_h[ib])
            ra = dense[ia + 1, :2] - dense[ia, :2]
            rb = d_pts[ib + 1, :2] - d_pts[ib, :2]
            sin = abs(ra[0] * rb[1] - ra[1] * rb[0]) / max(np.hypot(*ra) * np.hypot(*rb), 1e-9)
            half = (d_w / 2.0 + margin) / max(sin, 0.3)
            out.append((float(s_c), float(deck_h - drop), float(half)))
    return out


def profile_breakpoints(s: np.ndarray, h: np.ndarray, keep: np.ndarray, tol: float) -> np.ndarray:
    """Indices (a superset of `keep`, sorted) such that straight lines between them stay
    within `tol` of the (s, h) profile: Douglas-Peucker on height only. The game places
    traffic and spawns on straight lines between graph nodes, so hills and underpasses
    between sparse OSM nodes need extra nodes or cars float."""
    keep = np.unique(np.asarray(keep, dtype=int))
    out = set(int(k) for k in keep)
    stack = [(int(a), int(b)) for a, b in zip(keep[:-1], keep[1:], strict=True)]
    while stack:
        a, b = stack.pop()
        if b - a < 2:
            continue
        line = np.interp(s[a : b + 1], [s[a], s[b]], [h[a], h[b]])
        dev = np.abs(h[a : b + 1] - line)
        i = int(np.argmax(dev))
        if dev[i] > tol:
            m = a + i
            out.add(m)
            stack.append((a, m))
            stack.append((m, b))
    return np.array(sorted(out), dtype=int)


def arm_edge_height(xyz: np.ndarray, at: int, radius: float) -> float:
    """Lowest height of a way's centerline exactly `radius` m (plan) from sample `at`,
    looking both ways along the line; the junction disc there may not go lower."""
    pts = np.asarray(xyz, dtype=np.float64)
    best = float(pts[at, 1])
    for step in (1, -1):
        dist = 0.0
        i = at
        while 0 <= i + step < len(pts):
            seg = float(np.hypot(pts[i + step, 0] - pts[i, 0], pts[i + step, 2] - pts[i, 2]))
            if dist + seg >= radius:
                f = (radius - dist) / seg if seg > 1e-9 else 0.0
                best = min(best, float(pts[i, 1] + f * (pts[i + step, 1] - pts[i, 1])))
                break
            dist += seg
            i += step
        else:
            best = min(best, float(pts[i, 1]))
    return best


def roundabout_island(
    ring_xyz: np.ndarray,
    edge_y: np.ndarray,
    edge_off: float,
    side: float,
    centre_xz: np.ndarray,
    cfg: dict,
) -> tuple[tuple[np.ndarray, np.ndarray] | None, np.ndarray | None, np.ndarray | None]:
    """The truck apron (a low concrete band inside the ring) and the line of the island's
    kerb behind it, for one ring way. `edge_off` is the island-side edge of the ring
    (lateral offset, left positive), `side` the sign toward the island. Returns
    (apron mesh, kerb inner line, kerb outer line), or Nones for a mini roundabout whose
    island is too small to build (it stays painted asphalt)."""
    if len(ring_xyz) < 2:
        return None, None, None
    edge = offset_polyline(ring_xyz, edge_off)
    island_r = float(np.linalg.norm(edge[:, [0, 2]] - centre_xz, axis=1).mean())
    apron_w = min(float(cfg.get("apron_m", 1.5)), island_r - float(cfg.get("min_island_m", 1.5)))
    if apron_w < 0.5:
        return None, None, None
    y = edge_y + float(cfg.get("apron_lift_m", 0.04))
    mid = offset_polyline(ring_xyz, edge_off + side * apron_w / 2.0)
    mid[:, 1] = y
    # ribbon_mesh's left edge is +offset: give each edge its height.
    apron = ribbon_mesh(mid, apron_w, y, y)
    inner = offset_polyline(ring_xyz, edge_off + side * apron_w)
    outer = offset_polyline(ring_xyz, edge_off + side * (apron_w + float(cfg.get("kerb_m", 0.3))))
    inner[:, 1] = y
    outer[:, 1] = y
    return apron, inner, outer


def yield_teeth(
    way_xyz: np.ndarray,
    travel: int,
    back_m: float,
    kerb_offsets: list[float],
    lane_w: float,
    drive_side: str,
    cfg: dict,
) -> tuple[np.ndarray, np.ndarray] | None:
    """A row of white triangles ("shark teeth", apex toward the driver) across each lane of
    a way entering a roundabout, `back_m` before the ring. `travel` +1 means the way's last
    point is at the ring."""
    pts = np.asarray(way_xyz, dtype=np.float64)
    if travel == 1:
        pts = pts[::-1]  # start at the ring, walk away from it
    seg = np.linalg.norm(np.diff(pts[:, [0, 2]], axis=0), axis=1)
    cum = np.concatenate([[0.0], np.cumsum(seg)])
    if cum[-1] < back_m + 1.0:
        return None
    i = int(np.searchsorted(cum, back_m) - 1)
    i = max(0, min(i, len(seg) - 1))
    f = (back_m - cum[i]) / seg[i] if seg[i] > 0 else 0.0
    p = pts[i] + (pts[i + 1] - pts[i]) * f
    away = pts[i + 1] - pts[i]
    away[1] = 0.0
    away /= max(np.linalg.norm(away), 1e-6)
    d = -away  # direction of travel, toward the ring
    left = np.array([d[2], 0.0, -d[0]])
    kerb = -left if drive_side == "right" else left
    base = float(cfg.get("tooth_base_m", 0.5))
    height = float(cfg.get("tooth_height_m", 0.75))
    spacing = float(cfg.get("tooth_spacing_m", 0.8))
    n = max(1, int(lane_w * 0.9 / spacing))
    verts, faces = [], []
    for k in kerb_offsets:
        centre = p + kerb * k
        for j in range(n):
            c = centre + kerb * ((j - (n - 1) / 2.0) * spacing)
            v0 = len(verts)
            verts += [c + kerb * base / 2.0, c - kerb * base / 2.0, c + away * height]
            faces.append([v0, v0 + 1, v0 + 2])
    if not verts:
        return None
    return np.array(verts), np.array(faces, dtype=np.int64)


def dash_runs(line_xyz: np.ndarray, dash_m: float, gap_m: float) -> list[np.ndarray]:
    """Cut a polyline into dashes `dash_m` long every `dash_m + gap_m`, each dash a short
    polyline that follows the line's bends and heights."""
    pts = np.asarray(line_xyz, dtype=np.float64)
    if len(pts) < 2 or dash_m <= 0:
        return [pts]
    seg = np.linalg.norm(np.diff(pts[:, [0, 2]], axis=0), axis=1)
    cum = np.concatenate([[0.0], np.cumsum(seg)])
    total = cum[-1]
    period = dash_m + gap_m
    out = []
    start = (total % period) / 2.0  # centre the pattern so both ends look alike
    while start + dash_m <= total + 1e-6:
        end = start + dash_m
        inside = (cum > start) & (cum < end)
        s_vals = np.concatenate([[start], cum[inside], [end]])
        dash = np.column_stack([np.interp(s_vals, cum, pts[:, k]) for k in range(3)])
        out.append(dash)
        start += period
    return out
