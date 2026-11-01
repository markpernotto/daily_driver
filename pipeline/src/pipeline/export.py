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
    ribbon_mesh,
    road_maxspeed_mps,
    road_width_m,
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


def build_roads(
    cfg: Config, frame: LocalFrame, osm: OsmData, dem: Dem | None
) -> tuple[tuple[np.ndarray, np.ndarray], dict]:
    """Return ((verts, faces) for all roads, road graph dict for tiles.json)."""
    rc = cfg.roads
    meshes: list[tuple[np.ndarray, np.ndarray]] = []
    edges = []
    node_degree: dict[int, int] = defaultdict(int)
    node_max_width: dict[int, float] = defaultdict(float)
    node_xyz: dict[int, np.ndarray] = {}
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
        width = road_width_m(w, rc)
        meshes.append(ribbon_mesh(xyz, width))
        # Graph bookkeeping on original nodes.
        if dem is None:
            node_h = np.full(len(en), frame.base_elevation)
        else:
            node_h = _sample_nodes(dem, frame, en)
        node_xyz_way = frame.local_to_godot(en, node_h + lift)
        for nid, p in zip(w.node_ids, node_xyz_way, strict=False):
            node_degree[nid] += 1
            node_max_width[nid] = max(node_max_width[nid], width)
            node_xyz[nid] = p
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
            meshes.append(disc_mesh(node_xyz[nid], node_max_width[nid] / 2.0))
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
    return _concat(meshes), graph


def _sample_nodes(dem: Dem, frame: LocalFrame, en: np.ndarray) -> np.ndarray:
    h = dem.sample_utm(en + np.array([frame.origin_e, frame.origin_n]))
    return np.where(np.isnan(h), frame.base_elevation, h)


def write_tiles(
    cfg: Config,
    frame: LocalFrame,
    roads: tuple[np.ndarray, np.ndarray],
    graph: dict,
    dem: Dem | None,
    out_dir: Path,
) -> Path:
    out_dir.mkdir(parents=True, exist_ok=True)
    size = cfg.tile_size_m
    road_tiles = split_faces_by_tile(*roads, size)
    keys: set[TileKey] = set(road_tiles)
    tiles_meta = []
    for key in sorted(keys, key=lambda k: (k.x, k.z)):
        scene = trimesh.Scene()
        rv, rf = road_tiles[key]
        scene.add_geometry(trimesh.Trimesh(rv, rf, process=False), node_name="roads")
        if dem is not None:
            min_x, min_z, _, _ = tile_bounds(key, size)
            tv, tf = grid_mesh(
                frame, dem, min_x, min_z, size, float(cfg.raw["terrain"]["spacing_m"])
            )
            scene.add_geometry(trimesh.Trimesh(tv, tf, process=False), node_name="terrain")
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
