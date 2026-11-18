"""Road paint at points: stop lines, yield triangles and crosswalks.

Placed from OSM control and crossing nodes on the road graph (tiles.json edges), across
the lanes the lane layout says traffic uses, so the paint and the game agree.
"""

from __future__ import annotations

from collections import defaultdict

import numpy as np

from pipeline.roads import LaneLayout

Mesh = tuple[np.ndarray, np.ndarray]

_CLASS_ORDER = [
    "motorway",
    "trunk",
    "primary",
    "secondary",
    "tertiary",
    "unclassified",
    "residential",
    "service",
]


def class_rank(highway: str) -> int:
    """Lower is the bigger road; the same order as the game's RulesEngine._class_rank."""
    base = highway.replace("_link", "")
    return _CLASS_ORDER.index(base) if base in _CLASS_ORDER else len(_CLASS_ORDER)


_MARKED = {"marked", "zebra", "traffic_signals", "uncontrolled", "pavement"}


def _flat(v: np.ndarray) -> np.ndarray:
    v = np.array([v[0], 0.0, v[2]], dtype=np.float64)
    n = np.linalg.norm(v)
    return v / n if n > 1e-6 else v


def _kerb_vec(d: np.ndarray, drive_side: str) -> np.ndarray:
    left = np.array([d[2], 0.0, -d[0]])
    return -left if drive_side == "right" else left


def back_from(points: np.ndarray, i: int, travel: int, back: float):
    """Point `back` metres before node index `i` for traffic moving `travel` (+1 along the
    point order), and the travel direction there; None when the way ends first."""
    j = i
    left = back
    p = points[i].astype(np.float64)
    d = None
    while True:
        k = j - travel
        if k < 0 or k >= len(points):
            if d is None:
                return None
            return p, d  # ran out of road: paint at the far end
        seg = points[j] - points[k]
        seg_len = float(np.hypot(seg[0], seg[2]))
        d = _flat(seg)
        if seg_len >= left or seg_len < 1e-6 and left <= 0:
            f = left / seg_len if seg_len > 1e-6 else 0.0
            return points[j] - seg * f, d
        left -= seg_len
        j = k


def _quad(a, b, c, e) -> Mesh:
    return np.array([a, b, c, e]), np.array([[0, 1, 2], [0, 2, 3]], dtype=np.int64)


def stop_bar(p, d, k_lo: float, k_hi: float, along_m: float, drive_side: str) -> Mesh:
    """A solid bar across the lanes between kerb distances k_lo..k_hi, `along_m` deep."""
    kv = _kerb_vec(d, drive_side)
    h = d * along_m / 2.0
    return _quad(p + kv * k_lo - h, p + kv * k_hi - h, p + kv * k_hi + h, p + kv * k_lo + h)


def teeth(p, d, k_lo: float, k_hi: float, cfg: dict, drive_side: str) -> Mesh:
    """A row of yield triangles across k_lo..k_hi, apex toward the approaching driver."""
    kv = _kerb_vec(d, drive_side)
    base = float(cfg.get("tooth_base_m", 0.5))
    height = float(cfg.get("tooth_height_m", 0.75))
    spacing = float(cfg.get("tooth_spacing_m", 0.8))
    n = max(1, int((k_hi - k_lo) / spacing))
    verts, faces = [], []
    for j in range(n):
        c = p + kv * (k_lo + (j + 0.5) * (k_hi - k_lo) / n)
        v0 = len(verts)
        verts += [c + kv * base / 2.0, c - kv * base / 2.0, c - d * height]
        faces.append([v0, v0 + 1, v0 + 2])
    return np.array(verts), np.array(faces, dtype=np.int64)


def crosswalk(p, d, half_w: float, style: str, cfg: dict) -> list[Mesh]:
    """Across the whole road at p: wide bars along the direction of travel ("bars", the
    US continental style) or two lines across the road ("lines")."""
    left = np.array([d[2], 0.0, -d[0]])
    depth = float(cfg.get("crosswalk_depth_m", 3.0))
    out: list[Mesh] = []
    if style == "lines":
        w = float(cfg.get("crosswalk_line_m", 0.3))
        for s in (-1.0, 1.0):
            c = p + d * s * depth / 2.0
            out.append(stop_bar(c, d, -half_w, half_w, w, "left"))
        return out
    bar = float(cfg.get("crosswalk_bar_m", 0.6))
    gap = float(cfg.get("crosswalk_gap_m", 0.6))
    x = -half_w + bar / 2.0
    while x <= half_w - bar / 2.0 + 1e-6:
        c = p + left * x
        hw = left * bar / 2.0
        hd = d * depth / 2.0
        out.append(_quad(c - hw - hd, c + hw - hd, c + hw + hd, c - hw + hd))
        x += bar + gap
    return out


def _lane_span(layout: LaneLayout, travel: int, drive_side: str) -> tuple[float, float] | None:
    ks = layout.kerb_offsets(travel, drive_side)
    if not ks:
        return None
    return min(ks) - layout.lane_w / 2.0, max(ks) + layout.lane_w / 2.0


def point_paint(
    edges: list[dict],
    layouts: dict[int, LaneLayout],
    nodes: dict,
    controls: list,
    drive_side: str,
    cfg: dict,
    lift: float,
) -> list[Mesh]:
    """Stop lines (stop signs, signals, signalled crosswalks), yield triangles (yield
    signs) and crosswalks (marked crossings) on the road graph, as (way id, verts, faces)."""
    at: dict[int, list[tuple[dict, int]]] = defaultdict(list)
    for e in edges:
        for i, n in enumerate(e["nodes"]):
            at[int(n)].append((e, i))
    along = float(cfg.get("stop_line_m", 0.45))
    meshes: list[tuple[int, np.ndarray, np.ndarray]] = []

    def lanes_into(
        ways: list[tuple[dict, int]], back: float, kind: str, travels: tuple = (1, -1)
    ) -> None:
        for e, i in ways:
            lay = layouts.get(int(e["id"]))
            if lay is None:
                continue
            pts = np.asarray(e["points"], dtype=np.float64)
            for travel in travels:
                if e["oneway"] and e["oneway"] != travel:
                    continue
                if not 0 <= i - travel < len(pts):
                    continue  # nothing comes from that side
                span = _lane_span(lay, travel, drive_side)
                hit = back_from(pts, i, travel, back)
                if span is None or hit is None:
                    continue
                p, d = hit
                p = p + np.array([0.0, lift, 0.0])
                if kind == "yield":
                    v, f = teeth(p, d, span[0], span[1], cfg, drive_side)
                else:
                    # A stop line runs on to the kerb, past any parking or bike lane.
                    kerb = max(span[1], float(e["width_m"]) / 2.0 - 0.3)
                    v, f = stop_bar(p, d, span[0], kerb, along, drive_side)
                meshes.append((int(e["id"]), v, f))

    def clearance(nid: int, own: dict) -> float:
        others = [float(e["width_m"]) / 2.0 for e, _ in at[nid] if e is not own]
        return max(others, default=0.0) + float(cfg.get("stop_line_back_m", 1.0))

    for c in controls:
        nid = int(c["node"])
        ways = at.get(nid, [])
        if not ways:
            continue
        t = c["type"]
        tags = nodes[nid].tags if nid in nodes else {}
        if t in ("stop", "give_way"):
            kind = "yield" if t == "give_way" else "stop"
            if len(ways) == 1:
                direction = c.get("direction", "")
                travels = {"forward": (1,), "backward": (-1,)}.get(direction, (1, -1))
                lanes_into(ways, 0.0, kind, travels)
            else:
                ranks = [class_rank(e["highway"]) for e, _ in ways]
                low = max(ranks)
                for (e, i), r in zip(ways, ranks, strict=True):
                    if c.get("stop") == "all" or (r == low and len(set(ranks)) > 1):
                        lanes_into([(e, i)], clearance(nid, e), kind)
        elif t == "traffic_signals":
            if len(ways) == 1:
                lanes_into(ways, float(cfg.get("crosswalk_depth_m", 3.0)), "stop")
                e, i = ways[0]
                _crossing_at(e, i, "bars", cfg, lift, meshes)
            else:
                for e, i in ways:
                    lanes_into([(e, i)], clearance(nid, e), "stop")
        elif t == "crossing":
            marked = c.get("crossing", "") in _MARKED or tags.get("crossing:markings", "no") != "no"
            if tags.get("crossing:markings") == "no" or c.get("crossing") == "unmarked":
                marked = False
            if not marked or len(ways) != 1:
                continue
            e, i = ways[0]
            style = "lines" if tags.get("crossing:markings") == "lines" else "bars"
            _crossing_at(e, i, style, cfg, lift, meshes)
            if c.get("crossing") == "traffic_signals":
                depth = float(cfg.get("crosswalk_depth_m", 3.0))
                lanes_into(ways, depth / 2.0 + float(cfg.get("stop_line_back_m", 1.0)), "stop")
    return meshes


def _crossing_at(e: dict, i: int, style: str, cfg: dict, lift: float, meshes: list) -> None:
    pts = np.asarray(e["points"], dtype=np.float64)
    if len(pts) < 2:
        return
    a, b = (pts[i - 1], pts[i]) if i > 0 else (pts[i], pts[i + 1])
    d = _flat(b - a)
    p = pts[i] + np.array([0.0, lift, 0.0])
    for v, f in crosswalk(p, d, float(e["width_m"]) / 2.0 - 0.3, style, cfg):
        meshes.append((int(e["id"]), v, f))
