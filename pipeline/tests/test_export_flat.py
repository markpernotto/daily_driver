"""End-to-end on a tiny synthetic network with no DEM: ribbons, discs, graph, tiles.json."""

import json

import numpy as np

from pipeline.config import Config
from pipeline.export import build_roads, write_tiles
from pipeline.fetch_osm import parse_overpass
from pipeline.projection import LocalFrame

NET = {
    "elements": [
        {"type": "node", "id": 1, "lat": 44.058, "lon": -121.315},
        {"type": "node", "id": 2, "lat": 44.0585, "lon": -121.315},
        {"type": "node", "id": 3, "lat": 44.059, "lon": -121.315, "tags": {"highway": "give_way"}},
        {"type": "node", "id": 4, "lat": 44.0585, "lon": -121.3145},
        {
            "type": "way",
            "id": 10,
            "nodes": [1, 2, 3],
            "tags": {"highway": "residential", "name": "NW Wall St", "lanes": "2"},
        },
        {
            "type": "way",
            "id": 11,
            "nodes": [2, 4],
            "tags": {"highway": "tertiary", "name": "NW Oregon Ave", "oneway": "yes"},
        },
    ]
}


def test_flat_build(tmp_path):
    cfg = Config.load("config.yaml")
    osm = parse_overpass(NET, cfg.drivable_classes)
    lat, lon = cfg.origin_latlon
    frame = LocalFrame.from_origin(lat, lon, cfg.epsg, base_elevation=0.0)
    (verts, faces), graph = build_roads(cfg, frame, osm, dem=None)
    assert len(faces) > 0 and np.isfinite(verts).all()
    # Ribbons sit at lift + class offset above Y=0.
    assert verts[:, 1].min() >= cfg.roads["lift_m"]
    assert len(graph["edges"]) == 2
    assert graph["edges"][1]["oneway"] == 1
    assert graph["controls"][0]["type"] == "give_way"
    assert graph["edges"][0]["maxspeed_mps"] > 0
    meta_path = write_tiles(cfg, frame, (verts, faces), graph, None, tmp_path)
    meta = json.loads(meta_path.read_text())
    assert meta["tiles"] and all((tmp_path / f"{t['name']}.glb").exists() for t in meta["tiles"])
    assert "OpenStreetMap" in meta["attribution"]
    assert meta["spawns"] and "yaw_deg" in meta["spawns"][0]
