"""Buildings, trees and curbs: the things that make a street read as a street.

Buildings are OSM footprints extruded to tagged or typical heights. Trees are OSM tree nodes
plus a jittered fill of wood/forest areas, kept off the roads. Curbs are low boxes along
every non-service road edge, broken at junctions like the paint. All pure functions over
plain data plus a Heightfield for ground heights.
"""

from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass, field

import numpy as np
import shapely
from shapely import STRtree
from shapely.geometry import LineString, Polygon

from pipeline.config import Config
from pipeline.projection import LocalFrame
from pipeline.roads import parse_length_m
from pipeline.terrain import Heightfield


@dataclass
class Scenery:
    buildings: list[tuple[int, np.ndarray, dict]] = field(default_factory=list)  # id, ring latlon
    trees: np.ndarray = field(default_factory=lambda: np.zeros((0, 2)))  # lat, lon
    woods: list[np.ndarray] = field(default_factory=list)  # rings latlon
    urban: list[np.ndarray] = field(default_factory=list)  # residential/park rings latlon
    addresses: list[tuple[str, str, float, float]] = field(
        default_factory=list
    )  # number, street, lat, lon


def build_query(cfg: Config) -> str:
    bbox = cfg.bbox.as_overpass()
    return f"""
[out:json][timeout:180];
(
  way["building"]({bbox});
  node["natural"="tree"]({bbox});
  node["addr:housenumber"]({bbox});
  way["natural"~"^(wood|scrub)$"]({bbox});
  way["landuse"~"^(forest|orchard)$"]({bbox});
  way["landuse"~"^(residential|grass|meadow|cemetery)$"]({bbox});
  way["leisure"~"^(park|garden|golf_course)$"]({bbox});
);
out body;
>;
out skel qt;
"""


def fetch_scenery(cfg: Config, force: bool = False) -> dict:
    query = build_query(cfg)
    raw_dir = cfg.path("raw_dir")
    raw_dir.mkdir(parents=True, exist_ok=True)
    key = hashlib.sha1(query.encode()).hexdigest()[:12]
    cache = raw_dir / f"overpass_scenery_{key}.json"
    if cache.exists() and not force:
        return json.loads(cache.read_text())
    from pipeline.fetch_osm import overpass_post

    resp = overpass_post(cfg, query)
    cache.write_text(resp.text)
    return resp.json()


def parse_scenery(payload: dict) -> Scenery:
    nodes: dict[int, tuple[float, float]] = {}
    tree_pts = []
    addresses = []
    for el in payload.get("elements", []):
        if el.get("type") == "node":
            nodes[el["id"]] = (el["lat"], el["lon"])
            tags = el.get("tags", {})
            if tags.get("natural") == "tree":
                tree_pts.append((el["lat"], el["lon"]))
            if "addr:housenumber" in tags and "addr:street" in tags:
                addresses.append(
                    (tags["addr:housenumber"], tags["addr:street"], el["lat"], el["lon"])
                )
    out = Scenery(trees=np.array(tree_pts) if tree_pts else np.zeros((0, 2)), addresses=addresses)
    for el in payload.get("elements", []):
        if el.get("type") != "way":
            continue
        ids = el.get("nodes", [])
        if len(ids) < 4 or ids[0] != ids[-1]:
            continue  # open way: not a footprint or area
        ring = np.array([nodes[n] for n in ids[:-1] if n in nodes])
        if len(ring) < 3:
            continue
        tags = el.get("tags", {})
        if "building" in tags:
            out.buildings.append((el["id"], ring, tags))
            if "addr:housenumber" in tags and "addr:street" in tags:
                c = ring.mean(axis=0)
                out.addresses.append(
                    (tags["addr:housenumber"], tags["addr:street"], float(c[0]), float(c[1]))
                )
        elif tags.get("natural") in ("wood", "scrub") or tags.get("landuse") in (
            "forest",
            "orchard",
        ):
            out.woods.append(ring)
        elif tags.get("landuse") in ("residential", "grass", "meadow", "cemetery") or tags.get(
            "leisure"
        ) in ("park", "garden", "golf_course"):
            out.urban.append(ring)
    return out


# ---------------------------------------------------------------- geometry helpers


def earclip(ring_xz: np.ndarray) -> np.ndarray:
    """Triangulate a simple polygon (N, 2) by ear clipping. Returns (M, 3) index triples.
    Falls back to a fan when the polygon is degenerate or self-intersecting."""
    pts = np.asarray(ring_xz, dtype=np.float64)
    n = len(pts)
    if n < 3:
        return np.zeros((0, 3), dtype=np.int64)
    if n == 3:
        return np.array([[0, 1, 2]], dtype=np.int64)
    area = 0.0
    for i in range(n):
        x1, y1 = pts[i]
        x2, y2 = pts[(i + 1) % n]
        area += x1 * y2 - x2 * y1
    idx = list(range(n))
    if area < 0:
        idx.reverse()
    tris = []
    guard = 0
    while len(idx) > 3 and guard < 10 * n:
        guard += 1
        found = False
        m = len(idx)
        for k in range(m):
            i0, i1, i2 = idx[(k - 1) % m], idx[k], idx[(k + 1) % m]
            a, b, c = pts[i0], pts[i1], pts[i2]
            cross = (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])
            if cross <= 1e-12:
                continue  # reflex or degenerate
            inside = False
            for j in idx:
                if j in (i0, i1, i2):
                    continue
                if _in_triangle(pts[j], a, b, c):
                    inside = True
                    break
            if inside:
                continue
            tris.append([i0, i1, i2])
            del idx[k]
            found = True
            break
        if not found:
            break
    if len(idx) == 3:
        tris.append(list(idx))
    elif len(idx) > 3:
        tris += [[idx[0], idx[i], idx[i + 1]] for i in range(1, len(idx) - 1)]
    return np.array(tris, dtype=np.int64)


def _in_triangle(p: np.ndarray, a: np.ndarray, b: np.ndarray, c: np.ndarray) -> bool:
    def s(p1, p2, p3):
        return (p1[0] - p3[0]) * (p2[1] - p3[1]) - (p2[0] - p3[0]) * (p1[1] - p3[1])

    d1, d2, d3 = s(p, a, b), s(p, b, c), s(p, c, a)
    neg = d1 < 0 or d2 < 0 or d3 < 0
    pos = d1 > 0 or d2 > 0 or d3 > 0
    return not (neg and pos)


def extrude(
    ring_xz: np.ndarray, base_y: float, top_y: float, roof: bool = True
) -> tuple[np.ndarray, np.ndarray]:
    """Walls (plus flat roof unless roof=False), every face with its own vertices so
    shading stays flat."""
    pts = np.asarray(ring_xz, dtype=np.float64)
    n = len(pts)
    verts = []
    faces = []
    # Walls, counter-clockwise seen from outside for a CCW (from +Y) ring.
    area = 0.0
    for i in range(n):
        x1, y1 = pts[i]
        x2, y2 = pts[(i + 1) % n]
        area += x1 * y2 - x2 * y1
    order = range(n) if area > 0 else range(n - 1, -1, -1)
    ordered = pts[list(order)]
    for i in range(n):
        a = ordered[i]
        b = ordered[(i + 1) % n]
        k = len(verts)
        verts += [
            [a[0], base_y, a[1]],
            [b[0], base_y, b[1]],
            [b[0], top_y, b[1]],
            [a[0], top_y, a[1]],
        ]
        faces += [[k, k + 2, k + 1], [k, k + 3, k + 2]]
    if roof:
        k = len(verts)
        tris = earclip(ordered)
        verts += [[p[0], top_y, p[1]] for p in ordered]
        faces += [[k + t[0], k + t[2], k + t[1]] for t in tris]
    return np.array(verts), np.array(faces, dtype=np.int64)


def roof_mesh(ring_xz: np.ndarray, top_y: float) -> tuple[np.ndarray, np.ndarray]:
    pts = np.asarray(ring_xz, dtype=np.float64)
    area = 0.0
    n = len(pts)
    for i in range(n):
        x1, y1 = pts[i]
        x2, y2 = pts[(i + 1) % n]
        area += x1 * y2 - x2 * y1
    ordered = pts if area > 0 else pts[::-1]
    tris = earclip(ordered)
    verts = np.array([[p[0], top_y, p[1]] for p in ordered])
    faces = np.array([[t[0], t[2], t[1]] for t in tris], dtype=np.int64)
    return verts, faces


# ---------------------------------------------------------------- buildings


def building_height_m(tags: dict, bc: dict) -> float:
    h = parse_length_m(tags.get("height")) or parse_length_m(tags.get("building:height"))
    if h:
        return float(h)
    levels = tags.get("building:levels")
    try:
        if levels:
            return max(1.0, float(levels)) * float(bc["level_height_m"])
    except ValueError:
        pass
    kind = tags.get("building", "yes")
    return float(bc.get("height_by_type", {}).get(kind, bc["default_height_m"]))


def building_meshes(
    scenery: Scenery, frame: LocalFrame, hf: Heightfield | None, bc: dict
) -> dict[str, list[tuple[np.ndarray, np.ndarray]]]:
    """Wall meshes grouped by palette slot ("walls_0".."walls_N-1", chosen from the OSM id
    so a building keeps its color between builds) plus "roofs"."""
    palette = max(1, len(bc.get("wall_colors", [[0.76, 0.70, 0.60]])))
    out: dict[str, list] = {f"walls_{i}": [] for i in range(palette)}
    out["roofs"] = []
    sink = float(bc.get("sink_m", 0.3))
    for bid, ring, tags in scenery.buildings:
        en = frame.latlon_to_local(ring[:, 0], ring[:, 1])
        xz = np.column_stack([en[:, 0], -en[:, 1]])
        if len(xz) < 3 or Polygon(xz).area < float(bc.get("min_area_m2", 8.0)):
            continue
        if hf is not None:
            ground = hf.height_at(xz[:, 0], xz[:, 1]) - frame.base_elevation
            base = float(ground.min()) - sink
        else:
            base = -sink
        top = base + sink + building_height_m(tags, bc)
        out[f"walls_{bid % palette}"].append(extrude(xz, base, top, roof=False))
        out["roofs"].append(roof_mesh(xz, top))
    return out


# ---------------------------------------------------------------- trees


def _fill_area(
    ring_latlon: np.ndarray, frame: LocalFrame, spacing: float, cap: int, rng
) -> np.ndarray:
    """Jittered grid of points inside one area, (N, 2) Godot x/z."""
    en = frame.latlon_to_local(ring_latlon[:, 0], ring_latlon[:, 1])
    poly = Polygon(np.column_stack([en[:, 0], -en[:, 1]]))
    if not poly.is_valid:
        poly = poly.buffer(0)
    if poly.is_empty or poly.area < spacing * spacing:
        return np.zeros((0, 2))
    minx, minz, maxx, maxz = poly.bounds
    xs = np.arange(minx, maxx, spacing)
    zs = np.arange(minz, maxz, spacing)
    gx, gz = np.meshgrid(xs, zs, indexing="xy")
    cand = np.column_stack([gx.ravel(), gz.ravel()]) + rng.uniform(
        -spacing * 0.4, spacing * 0.4, (gx.size, 2)
    )
    cand = cand[shapely.contains_xy(poly, cand[:, 0], cand[:, 1])]
    if len(cand) > cap:
        cand = cand[rng.choice(len(cand), cap, replace=False)]
    return cand


def street_trees(roads: list[tuple[np.ndarray, float, str]], tc: dict, rng) -> np.ndarray:
    """Trees along residential-type streets: one every street_tree_spacing_m on each side,
    set back street_tree_setback_m from the road edge, with a little jitter along the road."""
    spacing = float(tc.get("street_tree_spacing_m", 0.0))
    if spacing <= 0:
        return np.zeros((0, 2))
    classes = set(tc.get("street_tree_classes", []))
    setback = float(tc.get("street_tree_setback_m", 3.0))
    out = []
    for xz, width, highway in roads:
        if highway not in classes or len(xz) < 2:
            continue
        seg = np.linalg.norm(np.diff(xz, axis=0), axis=1)
        s = np.concatenate([[0.0], np.cumsum(seg)])
        if s[-1] < spacing:
            continue
        t = np.arange(spacing * 0.5, s[-1], spacing)
        t = np.clip(t + rng.uniform(-3.0, 3.0, len(t)), 0.0, s[-1])
        px = np.interp(t, s, xz[:, 0])
        pz = np.interp(t, s, xz[:, 1])
        k = np.clip(np.searchsorted(s, t, side="right") - 1, 0, len(seg) - 1)
        d = np.diff(xz, axis=0)[k]
        norm = np.hypot(d[:, 0], d[:, 1])
        norm[norm == 0] = 1.0
        nx, nz = d[:, 1] / norm, -d[:, 0] / norm
        off = width / 2.0 + setback
        out.append(np.column_stack([px + nx * off, pz + nz * off]))
        out.append(np.column_stack([px - nx * off, pz - nz * off]))
    return np.vstack(out) if out else np.zeros((0, 2))


def tree_points(
    scenery: Scenery,
    frame: LocalFrame,
    roads: list[tuple[np.ndarray, float, str]],
    tc: dict,
    buildings_xz: list[np.ndarray] | None = None,
    seed: int = 7,
) -> np.ndarray:
    """(N, 2) tree positions in Godot x/z: tagged trees, a dense fill of wood areas, a
    sparser fill of residential and park areas, and street trees; nothing within
    road_clearance_m of a road centerline or building_clearance_m of a footprint."""
    rng = np.random.default_rng(seed)
    pts = []
    if len(scenery.trees):
        en = frame.latlon_to_local(scenery.trees[:, 0], scenery.trees[:, 1])
        pts.append(np.column_stack([en[:, 0], -en[:, 1]]))
    cap = int(tc.get("max_per_area", 4000))
    for ring in scenery.woods:
        pts.append(_fill_area(ring, frame, float(tc["fill_spacing_m"]), cap, rng))
    urban_spacing = float(tc.get("urban_spacing_m", 0.0))
    if urban_spacing > 0:
        for ring in scenery.urban:
            pts.append(_fill_area(ring, frame, urban_spacing, cap, rng))
    pts.append(street_trees(roads, tc, rng))
    pts = [p for p in pts if len(p)]
    if not pts:
        return np.zeros((0, 2))
    all_pts = np.vstack(pts)
    blocked = np.zeros(len(all_pts), dtype=bool)
    lines = [LineString(r[0]) for r in roads if len(r[0]) >= 2]
    if lines:
        near = STRtree(lines).query(
            shapely.points(all_pts), predicate="dwithin", distance=float(tc["road_clearance_m"])
        )
        blocked[np.unique(near[0])] = True
    polys = []
    for ring in buildings_xz or []:
        if len(ring) >= 3:
            poly = Polygon(ring)
            polys.append(poly if poly.is_valid else poly.buffer(0))
    if polys:
        near = STRtree(polys).query(
            shapely.points(all_pts),
            predicate="dwithin",
            distance=float(tc.get("building_clearance_m", 2.0)),
        )
        blocked[np.unique(near[0])] = True
    all_pts = all_pts[~blocked]
    # Thin near-duplicates (a street tree on top of a park tree): one per small cell.
    cell = max(2.0, float(tc.get("min_separation_m", 4.0)))
    _, first = np.unique(np.floor(all_pts / cell).astype(np.int64), axis=0, return_index=True)
    return all_pts[np.sort(first)]


def address_table(scenery: Scenery, frame: LocalFrame) -> list[list]:
    """[number, street, x, z] rows in Godot axes, deduplicated, for addresses.json."""
    if not scenery.addresses:
        return []
    arr = np.array([[a[2], a[3]] for a in scenery.addresses])
    en = frame.latlon_to_local(arr[:, 0], arr[:, 1])
    seen = set()
    out = []
    for (num, street, _lat, _lon), e in zip(scenery.addresses, en, strict=True):
        key = (num.strip().lower(), street.strip().lower())
        if key in seen:
            continue
        seen.add(key)
        out.append([num.strip(), street.strip(), round(float(e[0]), 1), round(float(-e[1]), 1)])
    return out


def building_footprints(scenery: Scenery, frame: LocalFrame) -> list[np.ndarray]:
    out = []
    for _id, ring, _tags in scenery.buildings:
        en = frame.latlon_to_local(ring[:, 0], ring[:, 1])
        out.append(np.column_stack([en[:, 0], -en[:, 1]]))
    return out


def tree_meshes(
    points_xz: np.ndarray, frame: LocalFrame, hf: Heightfield | None, tc: dict, seed: int = 11
) -> tuple[tuple[np.ndarray, np.ndarray], tuple[np.ndarray, np.ndarray]]:
    """(trunks mesh, canopy mesh): a square trunk and a 6-sided cone per tree."""
    rng = np.random.default_rng(seed)
    n = len(points_xz)
    if n == 0:
        empty = (np.zeros((0, 3)), np.zeros((0, 3), dtype=np.int64))
        return empty, empty
    if hf is not None:
        ground = hf.height_at(points_xz[:, 0], points_xz[:, 1]) - frame.base_elevation
    else:
        ground = np.zeros(n)
    th = float(tc["trunk_height_m"])
    tw = float(tc["trunk_width_m"]) / 2.0
    cr = rng.uniform(*tc["canopy_radius_m"], n)
    ch = rng.uniform(*tc["canopy_height_m"], n)
    rot = rng.uniform(0, np.pi / 3, n)
    # Trunk: 4 walls, 8 verts each.
    sq = np.array([[-tw, -tw], [tw, -tw], [tw, tw], [-tw, tw]])
    tv = []
    tf = []
    for i in range(n):
        x, z = points_xz[i]
        g = ground[i] - 0.2
        k = len(tv)
        for c in sq:
            tv.append([x + c[0], g, z + c[1]])
        for c in sq:
            tv.append([x + c[0], g + th + 0.5, z + c[1]])
        for j in range(4):
            a, b = j, (j + 1) % 4
            tf += [[k + a, k + 4 + b, k + b], [k + a, k + 4 + a, k + 4 + b]]
    # Canopy: cone with 6 sides, apex up.
    cv = []
    cf = []
    seg = 6
    for i in range(n):
        x, z = points_xz[i]
        base = ground[i] + th
        ang = rot[i] + np.arange(seg) * (2 * np.pi / seg)
        k = len(cv)
        cv.append([x, base + ch[i], z])
        for a in ang:
            cv.append([x + cr[i] * np.cos(a), base, z + cr[i] * np.sin(a)])
        for j in range(seg):
            cf.append([k, k + 1 + j, k + 1 + (j + 1) % seg])
        # Bottom cap so the cone reads from below on slopes.
        for j in range(1, seg - 1):
            cf.append([k + 1, k + 1 + (j + 1), k + 1 + j])
    return (np.array(tv), np.array(tf, dtype=np.int64)), (
        np.array(cv),
        np.array(cf, dtype=np.int64),
    )


# ---------------------------------------------------------------- curbs


def curb_mesh(
    inner_xyz: np.ndarray, outer_xyz: np.ndarray, height: float
) -> tuple[np.ndarray, np.ndarray]:
    """A curb along a road edge: inner vertical face plus a flat top, from the road edge
    (inner, at road height) out to `outer`. Winding faces the road and the sky."""
    inner = np.asarray(inner_xyz, dtype=np.float64)
    outer = np.asarray(outer_xyz, dtype=np.float64)
    n = len(inner)
    verts = np.empty((3 * n, 3))
    verts[0::3] = inner
    verts[1::3] = inner + np.array([0.0, height, 0.0])
    verts[2::3] = outer + np.array([0.0, height, 0.0])
    faces = []
    for i in range(n - 1):
        b0, t0, o0 = 3 * i, 3 * i + 1, 3 * i + 2
        b1, t1, o1 = 3 * i + 3, 3 * i + 4, 3 * i + 5
        faces += [[b0, b1, t1], [b0, t1, t0], [t0, t1, o1], [t0, o1, o0]]
    return verts, np.array(faces, dtype=np.int64)
