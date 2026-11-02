"""Assemble roads, controls and terrain into per-tile glb files plus tiles.json."""

from __future__ import annotations

import json
from collections import defaultdict
from pathlib import Path

import numpy as np
import trimesh

from pipeline.config import Config
from pipeline.fetch_osm import OsmData
from pipeline.projection import LocalFrame
from pipeline.roads import (
    bridge_heights,
    class_lift_m,
    densify,
    disc_mesh,
    keep_outside,
    marking_offsets,
    offset_polyline,
    ribbon_mesh,
    road_maxspeed_mps,
    road_width_m,
    runs,
    smooth_heights,
)
from pipeline.terrain import Dem, grid_mesh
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


def build_roads(
    cfg: Config, frame: LocalFrame, osm: OsmData, dem: Dem | None
) -> tuple[Layers, dict]:
    """Return (mesh layers, road graph dict for tiles.json)."""
    rc = cfg.roads
    road_meshes: list[tuple[np.ndarray, np.ndarray]] = []
    center_meshes: list[tuple[np.ndarray, np.ndarray]] = []
    lane_meshes: list[tuple[np.ndarray, np.ndarray]] = []
    edges = []
    # Pass 1: which nodes are junctions (shared by ≥ 2 ways) and how wide the widest way is.
    node_degree: dict[int, int] = defaultdict(int)
    node_max_width: dict[int, float] = defaultdict(float)
    widths: dict[int, float] = {}
    for w in osm.ways:
        widths[w.osm_id] = road_width_m(w, rc)
        for nid in w.node_ids:
            node_degree[nid] += 1
            node_max_width[nid] = max(node_max_width[nid], widths[w.osm_id])
    node_xyz: dict[int, np.ndarray] = {}
    mark_lift = float(rc["markings"]["lift_mm"]) / 1000.0
    mark_w = {
        "center": float(rc["markings"]["center_width_m"]),
        "lane": float(rc["markings"]["line_width_m"]),
        "edge": float(rc["markings"]["line_width_m"]),
    }
    for w in osm.ways:
        pts = np.array([[osm.nodes[n].lat, osm.nodes[n].lon] for n in w.node_ids if n in osm.nodes])
        if len(pts) < 2:
            continue
        en = frame.latlon_to_local(pts[:, 0], pts[:, 1])
        dense = densify(en, float(rc["densify_m"]))
        if dem is not None:
            h = dem.sample_utm(dense + np.array([frame.origin_e, frame.origin_n]))
            h = np.where(np.isnan(h), frame.base_elevation, h)
            h = bridge_heights(h) if w.is_bridge else smooth_heights(h, int(rc["smooth_window"]))
        else:
            h = np.full(len(dense), frame.base_elevation)
        lift = class_lift_m(w, rc)
        xyz = frame.local_to_godot(dense, h + lift)
        width = widths[w.osm_id]
        road_meshes.append(ribbon_mesh(xyz, width))
        # Graph bookkeeping on original nodes.
        if dem is None:
            node_h = np.full(len(en), frame.base_elevation)
        else:
            node_h = _sample_nodes(dem, frame, en)
        node_xyz_way = frame.local_to_godot(en, node_h + lift)
        junctions = []
        for nid, p in zip(w.node_ids, node_xyz_way, strict=False):
            node_xyz[nid] = p
            if node_degree[nid] >= 2:
                junctions.append((p, node_max_width[nid] / 2.0))
        # Painted lines, broken where the way passes through a junction disc.
        offsets = marking_offsets(w, width, rc)
        if offsets:
            keep = keep_outside(xyz, junctions)
            lifted = xyz + np.array([0.0, mark_lift, 0.0])
            for idx in runs(keep):
                for off, kind in offsets:
                    line = offset_polyline(lifted[idx], off)
                    (center_meshes if kind == "center" else lane_meshes).append(
                        ribbon_mesh(line, mark_w[kind])
                    )
        edges.append(
            {
                "id": w.osm_id,
                "highway": w.highway,
                "name": w.tags.get("name", ""),
                "nodes": w.node_ids,
                "oneway": w.oneway,
                "lanes": w.lanes,
                "turn_lanes": w.tags.get("turn:lanes", ""),
                "width_m": width,
                "maxspeed_mps": round(road_maxspeed_mps(w, rc), 3),
                "roundabout": w.is_roundabout,
                "bridge": w.is_bridge,
                "points": np.round(node_xyz_way, 3).tolist(),
            }
        )
    # Junction discs where ≥ 2 ways meet (degree counts way memberships, so shared node ≥ 2).
    for nid, deg in node_degree.items():
        if deg >= 2 and nid in node_xyz:
            road_meshes.append(disc_mesh(node_xyz[nid], node_max_width[nid] / 2.0))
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
    }
    return layers, graph


def _sample_nodes(dem: Dem, frame: LocalFrame, en: np.ndarray) -> np.ndarray:
    h = dem.sample_utm(en + np.array([frame.origin_e, frame.origin_n]))
    return np.where(np.isnan(h), frame.base_elevation, h)


def _colored(verts: np.ndarray, faces: np.ndarray, rgb: list[float], name: str) -> trimesh.Trimesh:
    mat = trimesh.visual.material.PBRMaterial(
        name=name, baseColorFactor=[*rgb, 1.0], metallicFactor=0.0, roughnessFactor=0.95
    )
    mesh = trimesh.Trimesh(verts, faces, process=False)
    mesh.visual = trimesh.visual.TextureVisuals(material=mat)
    return mesh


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
    dem: Dem | None,
    out_dir: Path,
) -> Path:
    out_dir.mkdir(parents=True, exist_ok=True)
    size = cfg.tile_size_m
    colors = cfg.roads["colors"]
    layer_color = {
        "roads": colors["asphalt"],
        "markings_center": colors["center_line"],
        "markings_lane": colors["lane_line"],
    }
    tiled = {name: split_faces_by_tile(*mesh, size) for name, mesh in layers.items()}
    keys: set[TileKey] = set()
    for t in tiled.values():
        keys |= set(t)
    tiles_meta = []
    for key in sorted(keys, key=lambda k: (k.x, k.z)):
        scene = trimesh.Scene()
        for name in ("roads", "markings_center", "markings_lane"):
            if key in tiled[name]:
                v, f = tiled[name][key]
                scene.add_geometry(_colored(v, f, layer_color[name], name), node_name=name)
        if dem is not None:
            min_x, min_z, _, _ = tile_bounds(key, size)
            tv, tf = grid_mesh(
                frame, dem, min_x, min_z, size, float(cfg.raw["terrain"]["spacing_m"])
            )
        else:
            tv, tf = _ground_quad(frame, key, size)
        scene.add_geometry(_colored(tv, tf, colors["ground"], "terrain"), node_name="terrain")
        path = out_dir / f"{key.name}.glb"
        scene.export(path)
        tiles_meta.append(
            {"name": key.name, "x": key.x, "z": key.z, "bounds": tile_bounds(key, size)}
        )
    spawns = _spawn_points(graph)
    meta = {
        "attribution": "© OpenStreetMap contributors (ODbL). Elevation: USGS 3DEP.",
        "city": {
            "id": cfg.city_id,
            "name": cfg.city["name"],
            "default_spawn_street": cfg.city.get("default_spawn_street", ""),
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
        "flat": dem is None,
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
