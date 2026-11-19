"""Assemble roads, controls and terrain into per-tile glb files plus tiles.json."""

from __future__ import annotations

import json
import struct
from collections import defaultdict
from pathlib import Path

import numpy as np
import trimesh

from pipeline.config import Config
from pipeline.fetch_osm import OsmData
from pipeline.paint import point_paint
from pipeline.projection import LocalFrame
from pipeline.roads import (
    Way,
    abutment_height,
    arm_edge_height,
    class_lift_m,
    dash_runs,
    densify_indexed,
    disc_mesh,
    disc_ring,
    height_across,
    keep_outside,
    lane_layout,
    marking_offsets,
    offset_polyline,
    pin_heights,
    polyline_s,
    profile_breakpoints,
    resample_3d,
    ribbon_mesh,
    road_maxspeed_mps,
    road_width_m,
    roundabout_island,
    runs,
    shift_to_pins,
    smooth_heights,
    smooth_raise,
    underpass_crossings,
    underpass_heights,
    yield_teeth,
)
from pipeline.scenery import (
    Scenery,
    building_footprints,
    building_meshes,
    curb_mesh,
    tree_meshes,
    tree_points,
)
from pipeline.terrain import Heightfield
from pipeline.tiling import TileKey, split_faces_by_tile, tile_bounds


def _concat(meshes: list[tuple[np.ndarray, np.ndarray]]) -> tuple[np.ndarray, np.ndarray]:
    vs, fs, off = [], [], 0
    for v, f in meshes:
        vs.append(v)
        fs.append(f + off)
        off += len(v)
    if not vs:
        return np.zeros((0, 3)), np.zeros((0, 3), dtype=np.int64)
    return np.vstack(vs), np.vstack(fs)


Layers = dict[str, tuple[np.ndarray, np.ndarray]]
"""Mesh layers by name: roads, markings_center, markings_lane. Each a (verts, faces) pair."""

SYNTHETIC_NODE_BASE = 10**12
"""Ids for graph nodes the pipeline adds between OSM nodes. Far above any OSM id, positive
because the game uses negative ids as "no node", and exact in a JSON double."""


def build_roads(
    cfg: Config, frame: LocalFrame, osm: OsmData, hf: Heightfield | None
) -> tuple[Layers, dict]:
    """Return (mesh layers, road graph dict for tiles.json). With a heightfield the roads
    follow it, the ground is graded under them, and ribbons tilt with the cross-slope."""
    rc = cfg.roads
    tc = cfg.raw["terrain"]
    road_meshes: list[tuple[np.ndarray, np.ndarray]] = []
    center_meshes: list[tuple[np.ndarray, np.ndarray]] = []
    lane_meshes: list[tuple[np.ndarray, np.ndarray]] = []
    curb_meshes: list[tuple[np.ndarray, np.ndarray]] = []
    cc = cfg.raw.get("curbs", {"enabled": False})
    edges = []
    # Pass 1: which nodes are junctions (shared by ≥ 2 ways) and how wide the widest way is.
    node_degree: dict[int, int] = defaultdict(int)
    node_max_width: dict[int, float] = defaultdict(float)
    widths: dict[int, float] = {}
    ring_nodes: dict[int, float] = {}
    for w in osm.ways:
        widths[w.osm_id] = road_width_m(w, rc)
        for nid in w.node_ids:
            node_degree[nid] += 1
            node_max_width[nid] = max(node_max_width[nid], widths[w.osm_id])
            if w.is_roundabout:
                ring_nodes[nid] = max(ring_nodes.get(nid, 0.0), widths[w.osm_id])
    # Where a street meets a roundabout the junction disc is the ring's width, not the
    # street's: an 11 m disc on a 6 m ring bulged a lobe of asphalt into the island at
    # every entry.
    for nid, ring_w in ring_nodes.items():
        node_max_width[nid] = ring_w
    drive_side = cfg.city.get("drive_side", "right")
    layouts: dict = {}
    surfaces: dict = {}  # way id → (centreline, left edge y, right edge y, half width)
    node_xyz: dict[int, np.ndarray] = {}
    mark_lift = float(rc["markings"]["lift_mm"]) / 1000.0
    dash_m = float(rc["markings"].get("lane_dash_m", 0.0))
    gap_m = float(rc["markings"].get("lane_gap_m", 0.0))
    mark_w = {
        "center": float(rc["markings"]["center_width_m"]),
        "center_dash": float(rc["markings"]["center_width_m"]),
        "lane": float(rc["markings"]["line_width_m"]),
        "edge": float(rc["markings"]["line_width_m"]),
    }
    # Pass 2: geometry for every way, then height profiles. Bridges first: a deck's end
    # heights come from the ground beyond each abutment and fix both the approach ends and
    # the clearance for whatever crosses beneath (terrain.abutment_margin_m and friends).
    geom: list[tuple[Way, np.ndarray, np.ndarray, list[int]]] = []
    for w in osm.ways:
        nids = [n for n in w.node_ids if n in osm.nodes]
        if len(nids) < 2:
            continue
        pts = np.array([[osm.nodes[n].lat, osm.nodes[n].lon] for n in nids])
        en = frame.latlon_to_local(pts[:, 0], pts[:, 1])
        dense, orig_idx = densify_indexed(en, float(rc["densify_m"]))
        geom.append((w, dense, orig_idx, nids))
    abut: dict[int, float] = {}
    decks: list[tuple[np.ndarray, np.ndarray, float, set[int]]] = []
    margin = float(tc.get("abutment_margin_m", 10.0))
    if hf is not None:

        def ground(xy: np.ndarray) -> np.ndarray:
            return hf.height_at(xy[:, 0], -xy[:, 1])

        for w, dense, _, nids in geom:
            if not w.is_bridge:
                continue
            for end, out_dir, nid in (
                (0, dense[0] - dense[1], nids[0]),
                (-1, dense[-1] - dense[-2], nids[-1]),
            ):
                h_end = abutment_height(ground, dense[end], out_dir, margin)
                abut[nid] = max(abut.get(nid, -np.inf), h_end)
        for w, dense, _, nids in geom:
            if w.is_bridge:
                h = np.linspace(abut[nids[0]], abut[nids[-1]], len(dense))
                decks.append((dense, h, widths[w.osm_id], set(nids)))
    drop = float(tc.get("bridge_deck_m", 1.0)) + float(tc.get("underpass_clearance_m", 4.6))
    grade = float(tc.get("underpass_grade", 0.07))
    shape = (
        float(tc.get("underpass_bottom_radius_m", 0.0)),
        float(tc.get("underpass_round_m", 0.0)),
    )
    u_margin = float(tc.get("underpass_margin_m", 4.0))
    profiles: list[np.ndarray] = []
    dug: set[int] = set()  # junction nodes lowered for an underpass: they keep the dig
    for w, dense, orig_idx, nids in geom:
        if hf is not None and w.is_bridge:
            h = np.linspace(abut[nids[0]], abut[nids[-1]], len(dense))
        elif hf is not None:
            h = hf.height_at(dense[:, 0], -dense[:, 1])
            s = polyline_s(dense)
            pins = {int(orig_idx[k]): abut[n] for k, n in enumerate(nids) if n in abut}
            crossings = underpass_crossings(dense, s, nids, decks, drop, u_margin)
            # Void fill under decks and blurred abutments go before the smoother so they
            # cannot leak into their neighbours; the pins and the clearance envelope are
            # applied again after it so the smoother cannot undo them.
            h = pin_heights(h, s, pins, margin)
            sm_args = (int(rc["smooth_window"]), s, float(rc["densify_m"]))
            undug = pin_heights(smooth_heights(h, *sm_args), s, pins, margin)
            h = underpass_heights(h, s, crossings, grade)
            h = smooth_heights(h, *sm_args)
            h = pin_heights(h, s, pins, margin)
            h = underpass_heights(h, s, [(sc, mh, 0.0) for sc, mh, _ in crossings], grade, *shape)
            if crossings:
                for k, n in enumerate(nids):
                    if undug[orig_idx[k]] - h[orig_idx[k]] > 0.05:
                        dug.add(n)
        else:
            h = np.full(len(dense), frame.base_elevation)
        profiles.append(h)
    if hf is not None:
        # Every way meeting at a junction takes the same height there: the mean of their
        # smoothed profiles (the lowest where an underpass dig reaches the node, the deck end
        # at an abutment), eased in along each way over `junction_blend_m`. Without this the
        # dig below met each mismatch with a 7 % notch: a bump at every junction on a hill.
        at_node: dict[int, list[float]] = defaultdict(list)
        for (w, _, orig_idx, nids), h in zip(geom, profiles, strict=True):
            if w.is_bridge:
                continue
            for k, n in enumerate(nids):
                if node_degree[n] >= 2:
                    at_node[n].append(float(h[orig_idx[k]]))
        target: dict[int, float] = {}
        for n, hs in at_node.items():
            if n in abut:
                target[n] = abut[n]
            elif n in dug:
                target[n] = min(hs)
            else:
                target[n] = float(np.mean(hs))
        blend_j = float(rc.get("junction_blend_m", 25.0))
        for i, (w, dense, orig_idx, nids) in enumerate(geom):
            if w.is_bridge:
                continue
            pins = {int(orig_idx[k]): target[n] for k, n in enumerate(nids) if n in target}
            profiles[i] = shift_to_pins(profiles[i], polyline_s(dense), pins, blend_j)
        # A dig must carry across way boundaries: a ramp that leaves the main road right
        # at an underpass is lowered through the shared node at the same grade.
        for _ in range(8):
            node_h: dict[int, float] = {}
            for (_w, _, orig_idx, nids), h in zip(geom, profiles, strict=True):
                for k, n in enumerate(nids):
                    node_h[n] = min(node_h.get(n, np.inf), float(h[orig_idx[k]]))
            changed = False
            for i, (w, dense, orig_idx, nids) in enumerate(geom):
                if w.is_bridge:
                    continue
                h = profiles[i]
                s = polyline_s(dense)
                low = [
                    (float(s[orig_idx[k]]), node_h[n], 0.0)
                    for k, n in enumerate(nids)
                    if node_h[n] < h[orig_idx[k]] - 0.01
                ]
                if low:
                    profiles[i] = underpass_heights(h, s, low, grade, *shape)
                    changed = True
            if not changed:
                break
    pending = []
    carve_xz, carve_h, carve_r, carve_inner = [], [], [], []
    graph_tol = float(rc.get("graph_height_tol_m", 0.3))
    synthetic = SYNTHETIC_NODE_BASE
    arm_floor: dict[int, float] = defaultdict(lambda: np.inf)  # lowest arm at the disc edge
    arm_ceil: dict[int, float] = defaultdict(lambda: -np.inf)  # highest arm at the disc edge
    for (w, dense, orig_idx, nids), h in zip(geom, profiles, strict=True):
        width = widths[w.osm_id]
        if hf is not None and not w.is_bridge:
            fine = resample_3d(
                np.column_stack([dense[:, 0], h, -dense[:, 1]]), float(tc["carve_sample_m"])
            )
            carve_xz.append(fine[:, [0, 2]])
            carve_h.append(fine[:, 1])
            # In a cutting (the road below the natural ground, as under a bridge) the
            # flat floor reaches 1.5 grid steps past the edge: with 5 m between ground
            # vertices, the cut slope began inside the ribbon, the edges were lifted
            # onto it and the road rode 0.75 m above its dug height (Franklin Avenue).
            natural = hf.height_at(fine[:, 0], fine[:, 2])  # absolute, like h
            cut = natural - fine[:, 1] > float(tc.get("cutting_depth_m", 0.5))
            floor = np.where(cut, 1.5 * hf.spacing, 0.5)
            carve_inner.append(width / 2.0 + floor)
            carve_r.append(
                np.maximum(width / 2.0 + float(tc["carve_margin_m"]), width / 2.0 + floor + 1.0)
            )
        if hf is not None:
            # Extra graph nodes where the profile leaves the node-to-node line.
            picks = profile_breakpoints(polyline_s(dense), h, orig_idx, graph_tol)
            by_index = dict(zip(orig_idx.tolist(), nids, strict=True))
            new_ids = []
            for idx in picks.tolist():
                if idx in by_index:
                    new_ids.append(by_index[idx])
                else:
                    new_ids.append(synthetic)
                    synthetic += 1
            orig_idx, nids = picks, new_ids
        lift = class_lift_m(w, rc)
        xyz = frame.local_to_godot(dense, h + lift)
        node_xyz_way = xyz[orig_idx]
        junctions = []
        for k, (nid, p) in enumerate(zip(nids, node_xyz_way, strict=True)):
            node_xyz[nid] = p
            if node_degree[nid] >= 2:
                radius = node_max_width[nid] / 2.0
                junctions.append((p, radius))
                edge_h = arm_edge_height(xyz, int(orig_idx[k]), radius)
                arm_floor[nid] = min(arm_floor[nid], edge_h)
                arm_ceil[nid] = max(arm_ceil[nid], edge_h, float(p[1]))
        layout = lane_layout(w, width, rc, drive_side)
        layouts[w.osm_id] = layout
        pending.append((w, xyz, width, lift, junctions, layout))
        edges.append(
            {
                "id": w.osm_id,
                "highway": w.highway,
                "name": w.tags.get("name", ""),
                "nodes": nids,
                "oneway": w.oneway,
                "lanes": w.lanes,
                "turn_lanes": w.tags.get("turn:lanes", ""),
                "width_m": width,
                # Lane centres measured from the centreline toward the kerb side of
                # travel, kerb lane first, for travel along the points (fwd) and against
                # them (bwd): the same layout the lines are painted from.
                "lane_kerb": {
                    "fwd": [round(o, 2) for o in layout.kerb_offsets(1, drive_side)],
                    "bwd": [round(o, 2) for o in layout.kerb_offsets(-1, drive_side)],
                },
                "maxspeed_mps": round(road_maxspeed_mps(w, rc), 3),
                "roundabout": w.is_roundabout,
                "bridge": w.is_bridge,
                "points": np.round(node_xyz_way, 3).tolist(),
            }
        )
    if hf is not None and carve_xz:
        hf.carve(
            np.vstack(carve_xz),
            np.concatenate(carve_h),
            np.concatenate(carve_r),
            float(tc["carve_below_m"]),
            np.concatenate(carve_inner),
            slope=float(tc.get("embankment_slope", 2.0)),
            max_band_m=float(tc.get("embankment_max_m", 40.0)),
        )
    # Pass 3: ribbons and paint.
    # Roundabout rings: their centre, so the island side of each ring way is known.
    ring_centre = _ring_centres([(w, xyz) for w, xyz, *_ in pending if w.is_roundabout])
    rbc = cfg.raw.get("roundabouts", {})
    apron_meshes: list[tuple[np.ndarray, np.ndarray]] = []
    ends: dict[int, list[tuple[Way, np.ndarray, float, object]]] = defaultdict(list)
    for w, xyz, width, lift, junctions, layout in pending:
        half = width / 2.0
        left_y = right_y = xyz[:, 1]
        if hf is not None and not w.is_bridge:
            # Edges ride up with the cross-slope so graded ground never pokes through.
            lxz = offset_polyline(xyz, half)
            rxz = offset_polyline(xyz, -half)
            tl = hf.height_at(lxz[:, 0], lxz[:, 2]) - frame.base_elevation + lift
            tr = hf.height_at(rxz[:, 0], rxz[:, 2]) - frame.base_elevation + lift
            # Smoothed along the road: following the ground sample by sample put ripples
            # in the uphill edge on a cross-slope (Pilot Butte).
            k = int(rc.get("edge_lift_smooth_samples", 2))
            left_y = smooth_raise(xyz[:, 1], tl, k)
            right_y = smooth_raise(xyz[:, 1], tr, k)
        road_meshes.append(ribbon_mesh(xyz, width, left_y, right_y))
        surfaces[w.osm_id] = (xyz, left_y, right_y, half)
        if w.is_bridge and hf is not None:
            # Deck: an underside and two side faces so the span reads as a bridge.
            deck = float(tc.get("bridge_deck_m", 1.0))
            under = xyz + np.array([0.0, -deck, 0.0])
            uv, uf = ribbon_mesh(under, width)
            road_meshes.append((uv, uf[:, ::-1]))
            for side in (1.0, -1.0):
                edge = offset_polyline(xyz, side * half)
                edge[:, 1] = left_y if side > 0 else right_y
                road_meshes.append(curb_mesh(edge, edge, -deck))
        offsets = marking_offsets(w, width, rc, layout)
        island_side = 0.0
        if w.is_roundabout and w.osm_id in ring_centre:
            c = ring_centre[w.osm_id]
            lpts = offset_polyline(xyz, 1.0)
            d_left = np.linalg.norm(lpts[:, [0, 2]] - c, axis=1).mean()
            d_mid = np.linalg.norm(xyz[:, [0, 2]] - c, axis=1).mean()
            island_side = 1.0 if d_left < d_mid else -1.0
            if rbc.get("enabled", True):
                edge_y = left_y if island_side > 0 else right_y
                apron, k_in, k_out = roundabout_island(
                    xyz, edge_y, island_side * half, island_side, c, rbc
                )
                if apron is not None:
                    apron_meshes.append(apron)
                    curb_meshes.append(curb_mesh(k_in, k_out, float(cc.get("height_m", 0.15))))
        elif not w.is_roundabout:
            for end in (0, -1):
                ends[w.node_ids[end]].append((w, xyz, width, layout, end))
        want_curbs = cc.get("enabled", False) and w.highway not in cc.get("skip_classes", [])
        if offsets or want_curbs:
            keep = keep_outside(xyz, junctions)
            for idx in runs(keep):
                if want_curbs:
                    # Bridges get railings instead of curbs.
                    curb_h = float(cc["bridge_rail_m"] if w.is_bridge else cc["height_m"])
                    for side in (1.0, -1.0):
                        if side == island_side:
                            continue  # the island's own kerb sits behind its apron
                        edge_y = left_y[idx] if side > 0 else right_y[idx]
                        inner = offset_polyline(xyz[idx], side * half)
                        outer = offset_polyline(xyz[idx], side * (half + float(cc["width_m"])))
                        inner[:, 1] = edge_y
                        outer[:, 1] = edge_y
                        curb_meshes.append(curb_mesh(inner, outer, curb_h))
                if not offsets:
                    continue
                for off, kind in offsets:
                    line = offset_polyline(xyz[idx], off)
                    line[:, 1] = height_across(left_y[idx], right_y[idx], half, off) + mark_lift
                    target = center_meshes if kind.startswith("center") else lane_meshes
                    if kind in ("lane", "center_dash") and dash_m > 0:
                        target += [
                            ribbon_mesh(d, mark_w[kind]) for d in dash_runs(line, dash_m, gap_m)
                        ]
                    else:
                        target.append(ribbon_mesh(line, mark_w[kind]))
    # Yield markings (a row of white triangles) across each lane entering a roundabout.
    if rbc.get("yield_markings", True):
        for nid, ring_w in ring_nodes.items():
            for w, xyz, _width, layout, end in ends.get(nid, []):
                travel = 1 if end == -1 else -1  # toward the ring
                if w.oneway and w.oneway != travel:
                    continue
                back = ring_w / 2.0 + float(rbc.get("yield_back_m", 1.5))
                lanes = layout.kerb_offsets(travel, drive_side)
                tri = yield_teeth(xyz, travel, back, lanes, layout.lane_w, drive_side, rbc)
                if tri is not None:
                    v, f = tri
                    v[:, 1] += mark_lift
                    lane_meshes.append((v, _face_up(v, f)))
    # Stop lines, yield triangles and crosswalks from control and crossing nodes.
    pc = rc["markings"].get("points", {})
    if pc.get("enabled", True):
        point_controls = [
            {
                "node": n.osm_id,
                "type": n.tags.get("highway"),
                "direction": n.tags.get("direction", ""),
                "stop": n.tags.get("stop", ""),
                "crossing": n.tags.get("crossing", ""),
            }
            for n in osm.control_nodes(cfg.control_node_tags)
        ]
        for eid, v, f in point_paint(
            edges, layouts, osm.nodes, point_controls, drive_side, {**rbc, **pc}, 0.0
        ):
            # Each corner on the ribbon's own surface: on a cross-slope the edges sit
            # higher than the centreline, and paint at centreline height sank into them.
            if eid in surfaces:
                v[:, 1] = _surface_y(surfaces[eid], v) + mark_lift
            lane_meshes.append((v, _face_up(v, f)))
    # Junction discs where ≥ 2 ways meet (degree counts way memberships, so shared node ≥ 2).
    for nid, deg in node_degree.items():
        if deg >= 2 and nid in node_xyz:
            center = node_xyz[nid]
            radius = node_max_width[nid] / 2.0
            ring_y = None
            if hf is not None:
                # The disc follows the graded ground (so a sloped junction has no lip on
                # its downhill side) but never drops below the lowest arm's ribbon at the
                # disc edge, so a bridge end or an uncarved corner cannot dent the road.
                ring = disc_ring(center, radius)
                ground = hf.height_at(ring[:, 0], ring[:, 2]) - frame.base_elevation
                ground_y = ground + float(rc["lift_m"]) + float(tc["carve_below_m"])
                ring_y = np.maximum(ground_y, min(arm_floor[nid], center[1]))
                # Nor above the roads it joins: under a bridge the roads are dug below the
                # ground, and a disc on the ground stood 22 cm proud of them (Franklin
                # Avenue under the Parkway).
                ring_y = np.minimum(ring_y, arm_ceil[nid])
            road_meshes.append(disc_mesh(center, radius, ring_y=ring_y))
    controls = []
    for n in osm.control_nodes(cfg.control_node_tags):
        en = frame.latlon_to_local(np.array([n.lat]), np.array([n.lon]))
        p = node_xyz.get(n.osm_id)
        if p is None:
            p = frame.local_to_godot(en, frame.base_elevation)[0]
        controls.append(
            {
                "node": n.osm_id,
                "type": n.tags.get("highway"),
                "direction": n.tags.get("direction", ""),
                "stop": n.tags.get("stop", ""),
                "crossing": n.tags.get("crossing", ""),
                "position": np.round(p, 3).tolist(),
            }
        )
    graph = {
        "edges": edges,
        "controls": controls,
        "restrictions": [vars(r) for r in osm.restrictions],
        "nodes": {str(k): np.round(v, 3).tolist() for k, v in node_xyz.items()},
    }
    layers: Layers = {
        "roads": _concat(road_meshes),
        "markings_center": _concat(center_meshes),
        "markings_lane": _concat(lane_meshes),
        "curbs": _concat(curb_meshes),
        "aprons": _concat(apron_meshes),
    }
    return layers, graph


def _face_up(v: np.ndarray, f: np.ndarray) -> np.ndarray:
    """Wind every triangle counter-clockwise seen from above, so paint is lit from its top
    (a downward face shades dark grey even when drawn two-sided)."""
    a, b, c = v[f[:, 0]], v[f[:, 1]], v[f[:, 2]]
    up = np.cross(b - a, c - a)[:, 1] > 0
    out = f.copy()
    out[~up] = f[~up][:, ::-1]
    return out


def _surface_y(surface, pts: np.ndarray) -> np.ndarray:
    """Height of a way's ribbon under each point (nearest centreline sample, then across
    the ribbon between its edge heights)."""
    xyz, left_y, right_y, half = surface
    d = (pts[:, None, 0] - xyz[None, :, 0]) ** 2 + (pts[:, None, 2] - xyz[None, :, 2]) ** 2
    i = np.argmin(d, axis=1)
    j = np.clip(i + 1, 0, len(xyz) - 1)
    k = np.clip(i - 1, 0, len(xyz) - 1)
    t = xyz[j] - xyz[k]
    t[:, 1] = 0.0
    t /= np.maximum(np.linalg.norm(t, axis=1), 1e-6)[:, None]
    left = np.column_stack([t[:, 2], np.zeros(len(t)), -t[:, 0]])
    off = np.clip(np.einsum("ij,ij->i", pts - xyz[i], left), -half, half)
    frac = (off + half) / (2.0 * half) if half > 0 else 0.5
    return right_y[i] + (left_y[i] - right_y[i]) * frac


def _ring_centres(rings: list[tuple[Way, np.ndarray]]) -> dict[int, np.ndarray]:
    """Centre (x, z) of each roundabout, keyed by its ring ways' ids: ways sharing nodes
    belong to one ring, and its centre is the mean of their points."""
    parent: dict[int, int] = {}

    def find(i: int) -> int:
        while parent.setdefault(i, i) != i:
            parent[i] = parent[parent[i]]
            i = parent[i]
        return i

    by_node: dict[int, int] = {}
    for w, _ in rings:
        find(w.osm_id)
        for nid in w.node_ids:
            if nid in by_node:
                parent[find(w.osm_id)] = find(by_node[nid])
            else:
                by_node[nid] = w.osm_id
    groups: dict[int, list[np.ndarray]] = defaultdict(list)
    for w, xyz in rings:
        groups[find(w.osm_id)].append(xyz[:, [0, 2]])
    centre = {g: np.vstack(pts).mean(axis=0) for g, pts in groups.items()}
    return {w.osm_id: centre[find(w.osm_id)] for w, _ in rings}


def build_scenery(
    cfg: Config, frame: LocalFrame, scenery: Scenery, hf: Heightfield | None, graph: dict
) -> Layers:
    """Buildings, trunks and canopy layers from fetched OSM scenery."""
    layers: Layers = {}
    bc = cfg.raw.get("buildings", {})
    if bc.get("enabled", False):
        for name, meshes in building_meshes(scenery, frame, hf, bc).items():
            layers[name] = _concat(meshes)
    tc = cfg.raw.get("trees", {})
    if tc.get("enabled", False):
        roads = [
            (np.array(e["points"])[:, [0, 2]], float(e["width_m"]), str(e["highway"]))
            for e in graph["edges"]
            if len(e["points"]) >= 2
        ]
        pts = tree_points(scenery, frame, roads, tc, building_footprints(scenery, frame))
        trunks, canopy = tree_meshes(pts, frame, hf, tc)
        layers["trunks"] = trunks
        layers["canopy"] = canopy
    return layers


def _colored(
    verts: np.ndarray, faces: np.ndarray, rgb: list[float], name: str, two_sided: bool = False
) -> trimesh.Trimesh:
    mat = trimesh.visual.material.PBRMaterial(
        name=name,
        baseColorFactor=[*rgb, 1.0],
        metallicFactor=0.0,
        roughnessFactor=0.95,
        doubleSided=two_sided,
    )
    mesh = trimesh.Trimesh(verts, faces, process=False)
    mesh.visual = trimesh.visual.TextureVisuals(material=mat)
    return mesh


def _merged(
    parts: list[tuple[np.ndarray, np.ndarray, list[float]]], name: str, two_sided: bool
) -> trimesh.Trimesh | None:
    """Several layers as one mesh, each part's colour per vertex, one white material: one
    draw call where each layer was one. `_vertex_colors_to_gltf` names the colours for glTF."""
    parts = [p for p in parts if len(p[1])]
    if not parts:
        return None
    verts, faces, cols = [], [], []
    base = 0
    for v, f, rgb in parts:
        verts.append(v)
        faces.append(f + base)
        rgba = np.round(np.array([*rgb, 1.0]) * 255.0).astype(np.uint8)
        cols.append(np.tile(rgba, (len(v), 1)))
        base += len(v)
    mesh = trimesh.Trimesh(np.vstack(verts), np.vstack(faces), process=False)
    mesh.visual = trimesh.visual.TextureVisuals(
        material=trimesh.visual.material.PBRMaterial(
            name=name,
            baseColorFactor=[1.0, 1.0, 1.0, 1.0],
            metallicFactor=0.0,
            roughnessFactor=0.95,
            doubleSided=two_sided,
        )
    )
    mesh.vertex_attributes["color"] = np.vstack(cols)
    return mesh


def _vertex_colors_to_gltf(path: Path, extras: dict[str, dict] | None = None) -> None:
    """trimesh writes a custom vertex attribute as `_color`; glTF's vertex colour is COLOR_0.
    `extras` (node name → dict) go on those nodes; Godot imports them as node metadata."""
    data = path.read_bytes()
    json_len = struct.unpack_from("<I", data, 12)[0]
    doc = json.loads(data[20 : 20 + json_len])
    changed = False
    for n in doc.get("nodes", []):
        if extras and n.get("name") in extras:
            n["extras"] = extras[n["name"]]
            changed = True
    for mesh in doc.get("meshes", []):
        for prim in mesh["primitives"]:
            attrs = prim["attributes"]
            if "_color" in attrs:
                attrs["COLOR_0"] = attrs.pop("_color")
                # Bytes 0..255 read as 0..1 (glTF requires `normalized` for byte colours).
                doc["accessors"][attrs["COLOR_0"]]["normalized"] = True
                changed = True
    if not changed:
        return
    text = json.dumps(doc, separators=(",", ":")).encode()
    text += b" " * (-len(text) % 4)
    rest = data[20 + json_len :]
    total = 12 + 8 + len(text) + len(rest)
    path.write_bytes(
        struct.pack("<4sII", b"glTF", 2, total)
        + struct.pack("<I4s", len(text), b"JSON")
        + text
        + rest
    )


def _ground_quad(frame: LocalFrame, key: TileKey, size: float) -> tuple[np.ndarray, np.ndarray]:
    """Flat tile floor at the base elevation for builds without a DEM, so nothing falls forever."""
    min_x, min_z, max_x, max_z = tile_bounds(key, size)
    verts = np.array(
        [[min_x, 0.0, min_z], [max_x, 0.0, min_z], [max_x, 0.0, max_z], [min_x, 0.0, max_z]]
    )
    faces = np.array([[0, 2, 1], [0, 3, 2]], dtype=np.int64)
    return verts, faces


def write_tiles(
    cfg: Config,
    frame: LocalFrame,
    layers: Layers,
    graph: dict,
    hf: Heightfield | None,
    out_dir: Path,
) -> Path:
    out_dir.mkdir(parents=True, exist_ok=True)
    size = cfg.tile_size_m
    colors = cfg.roads["colors"]
    layer_color = {
        "roads": colors["asphalt"],
        "markings_center": colors["center_line"],
        "markings_lane": colors["lane_line"],
        "curbs": colors["curb"],
        "aprons": colors["apron"],
        "roofs": colors["roof"],
        "trunks": colors["trunk"],
        "canopy": colors["canopy"],
    }
    for i, rgb in enumerate(cfg.raw.get("buildings", {}).get("wall_colors", [])):
        layer_color[f"walls_{i}"] = rgb
    # Everything but terrain is two-sided: ribbons fold at tight bends, and walls, curbs
    # and trees are seen from every side.
    two_sided = {k for k in layer_color}
    tiled = {name: split_faces_by_tile(*mesh, size) for name, mesh in layers.items()}
    keys: set[TileKey] = set()
    for t in tiled.values():
        keys |= set(t)
    if hf is not None:
        # Every tile the heightfield covers gets ground, roads or not, so hilltop views
        # show no holes.
        nx = int(round((hf.cols - 1) * hf.spacing / size))
        nz = int(round((hf.rows - 1) * hf.spacing / size))
        x0 = int(round(hf.min_x / size))
        z0 = int(round(hf.min_z / size))
        keys |= {TileKey(x0 + i, z0 + j) for i in range(nx) for j in range(nz)}
    # Near tiles: layers merged into a few meshes (colour per vertex), one per kind of
    # collision the game builds: every mesh is a draw call, and the headset's main thread
    # pays for each one every frame. Far tiles: everything worth seeing at a distance in
    # one mesh, no collision, terrain on a coarser grid (TileWorld swaps them as you near).
    tc = cfg.raw.get("tiles", {})
    groups: dict[str, list[str]] = tc.get("near_groups", {})
    far_layers: list[str] = tc.get("far_layers", [])
    far_step = int(tc.get("far_terrain_step", 4))
    far_drop = float(tc.get("far_terrain_drop_m", 0.3))

    def members(names: list[str]) -> list[str]:
        """Layer names a group takes; a name ending in _ takes every layer it starts."""
        out: list[str] = []
        for n in names:
            out += sorted(k for k in layer_color if k.startswith(n)) if n.endswith("_") else [n]
        return out

    grouped = {n for names in groups.values() for n in members(names)}
    # Layers the car can hit get a "-col" node suffix: Godot's importer bakes their
    # collision shapes on the Mac, so the headset builds none while driving.
    solid = set(tc.get("collision_layers", []))

    def node(name: str) -> str:
        return f"{name}-col" if name in solid else name

    tiles_meta = []
    for key in sorted(keys, key=lambda k: (k.x, k.z)):
        scene = trimesh.Scene()
        far_parts: list[tuple[np.ndarray, np.ndarray, list[float]]] = []

        def part(
            name: str, key: TileKey = key
        ) -> tuple[np.ndarray, np.ndarray, list[float]] | None:
            if name in tiled and key in tiled[name]:
                v, f = tiled[name][key]
                return v, f, layer_color[name]
            return None

        for gname, names in groups.items():
            parts = [p for p in (part(n) for n in members(names)) if p is not None]
            mesh = _merged(parts, gname, True)
            if mesh is not None:
                scene.add_geometry(mesh, node_name=node(gname))
            if gname in far_layers:
                far_parts += parts
        for name in layer_color:
            if name in grouped:
                continue
            p = part(name)
            if p is not None:
                scene.add_geometry(
                    _colored(p[0], p[1], p[2], name, name in two_sided), node_name=node(name)
                )
                if name in far_layers:
                    far_parts.append(p)
        min_x, min_z, _, _ = tile_bounds(key, size)
        far_tv = None
        if hf is None:
            tv, tf = _ground_quad(frame, key, size)
            far_tv, far_tf = tv, tf
        elif hf.covers_tile(min_x, min_z, size):
            tv, tf = hf.tile_mesh(frame, min_x, min_z, size)
            far_tv, far_tf = hf.tile_mesh(frame, min_x, min_z, size, far_step)
            # A coarse grid bridges carved road beds: dropped a little so it never covers them.
            far_tv = far_tv - np.array([0.0, far_drop, 0.0])
        else:
            # Ways that leave the bbox keep their far nodes; those tiles get roads only.
            tv, tf = None, None
        if tv is not None:
            scene.add_geometry(
                _colored(tv, tf, colors["ground"], "terrain"), node_name=node("terrain")
            )
        if far_tv is not None and "terrain" in far_layers:
            far_parts.append((far_tv, far_tf, colors["ground"]))
        path = out_dir / f"{key.name}.glb"
        scene.export(path)
        extras = {}
        if tv is not None:
            # The terrain's heights as a grid, row by row: the game builds its height-field
            # collision from these on a worker thread (a baked trimesh cost the headset up
            # to 19 ms a tile to add, reading the mesh back from the GPU about as much).
            n = int(round(np.sqrt(len(tv))))
            if n * n == len(tv):
                order = np.lexsort((tv[:, 0], tv[:, 2]))
                extras[node("terrain")] = {
                    "grid_n": n,
                    "grid_x0": float(tv[order[0], 0]),
                    "grid_z0": float(tv[order[0], 2]),
                    "grid_step": float(tv[order[1], 0] - tv[order[0], 0]),
                    "heights": [round(float(y), 2) for y in tv[order, 1]],
                }
        _vertex_colors_to_gltf(path, extras)
        entry = {"name": key.name, "x": key.x, "z": key.z, "bounds": tile_bounds(key, size)}
        far = _merged(far_parts, "far", True)
        if far is not None:
            far_scene = trimesh.Scene()
            far_scene.add_geometry(far, node_name="far")
            far_path = out_dir / f"{key.name}_far.glb"
            far_scene.export(far_path)
            _vertex_colors_to_gltf(far_path)
            entry["far"] = True
        tiles_meta.append(entry)
    spawns = _spawn_points(graph)
    meta = {
        "attribution": "© OpenStreetMap contributors (ODbL). Elevation: "
        + str(cfg.raw["sources"].get("dem_attribution", "USGS 3DEP.")),
        "city": {
            "id": cfg.city_id,
            "name": cfg.city["name"],
            "default_spawn_street": cfg.city.get("default_spawn_street", ""),
            "units": cfg.city.get("units", "metric"),
            # "right" or "left": which side of a two-way road traffic keeps to.
            "drive_side": cfg.city.get("drive_side", "right"),
        },
        "origin": {
            "lat": cfg.origin_latlon[0],
            "lon": cfg.origin_latlon[1],
            "epsg": cfg.epsg,
            "utm_e": frame.origin_e,
            "utm_n": frame.origin_n,
            "base_elevation_m": frame.base_elevation,
        },
        "tile_size_m": size,
        # The lane width painted lines were spaced with (roads.marking_offsets); the game
        # puts cars in lane centres with the same rule.
        "lane_width_m": float(cfg.raw["roads"]["lane_width_m"]),
        "flat": hf is None,
        "tiles": tiles_meta,
        "spawns": spawns,
        "graph": graph,
    }
    (out_dir / "tiles.json").write_text(json.dumps(meta))
    return out_dir / "tiles.json"


def _spawn_points(graph: dict, max_points: int = 2000) -> list[dict]:
    """One mid-segment spawn per named non-service street, longest segment first."""
    out = []
    seen: set[str] = set()
    edges = sorted(graph["edges"], key=lambda e: -len(e["points"]))
    for e in edges:
        if e["highway"] == "service" or not e["name"] or len(e["points"]) < 2:
            continue
        if e["name"] in seen:
            continue
        seen.add(e["name"])
        i = len(e["points"]) // 2 - 1
        a, b = np.array(e["points"][i]), np.array(e["points"][i + 1])
        d = b - a
        yaw = float(np.degrees(np.arctan2(-d[0], -d[2])))  # Godot: forward is -Z
        out.append(
            {
                "name": e["name"],
                "position": ((a + b) / 2).round(3).tolist(),
                "yaw_deg": round(yaw, 2),
            }
        )
        if len(out) >= max_points:
            break
    return out
