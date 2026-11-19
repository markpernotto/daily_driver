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
            "tags": {"highway": "secondary", "name": "NW Wall St", "lanes": "2"},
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
    layers, graph = build_roads(cfg, frame, osm, hf=None)
    verts, faces = layers["roads"]
    assert len(faces) > 0 and np.isfinite(verts).all()
    # Two-way Wall St gets a center line; one-way Oregon Ave gets edge lines only.
    assert len(layers["markings_center"][1]) > 0 and len(layers["markings_lane"][1]) > 0
    assert layers["markings_center"][0][:, 1].min() > verts[:, 1].min()
    # Ribbons sit at lift + class offset above Y=0.
    assert verts[:, 1].min() >= cfg.roads["lift_m"]
    assert len(graph["edges"]) == 2
    assert graph["edges"][1]["oneway"] == 1
    assert graph["controls"][0]["type"] == "give_way"
    assert graph["edges"][0]["maxspeed_mps"] > 0
    # Lane centres for the game, kerb lane first: one each way, none against a one-way.
    assert graph["edges"][0]["lane_kerb"]["fwd"] == [1.8]
    assert graph["edges"][0]["lane_kerb"]["bwd"] == [1.8]
    assert graph["edges"][1]["lane_kerb"]["bwd"] == []
    meta_path = write_tiles(cfg, frame, layers, graph, None, tmp_path)
    meta = json.loads(meta_path.read_text())
    assert meta["tiles"] and all((tmp_path / f"{t['name']}.glb").exists() for t in meta["tiles"])
    assert meta["flat"] is True
    glb = (tmp_path / f"{meta['tiles'][0]['name']}.glb").read_bytes()
    header = json.loads(glb[20 : 20 + int.from_bytes(glb[12:16], "little")])
    names = {n["name"] for n in header["nodes"]}
    # Near tiles: lines merged into one "markings" mesh with a colour per vertex.
    # Solid layers carry Godot's "-col" suffix so their collision is baked at import.
    assert {"roads-col", "terrain", "markings", "curbs-col"} <= names
    assert {m["name"] for m in header["materials"]} >= {"roads", "terrain"}
    node = next(n for n in header["nodes"] if n["name"] == "markings")
    marks = header["meshes"][node["mesh"]]
    assert "COLOR_0" in marks["primitives"][0]["attributes"]
    # The terrain carries its heights for the game's height-field collision.
    terrain = next(n for n in header["nodes"] if n["name"] == "terrain")
    assert terrain["extras"]["grid_n"] ** 2 == len(terrain["extras"]["heights"])
    # Every tile also has a one-mesh far version.
    assert meta["tiles"][0].get("far") is True
    far = (tmp_path / f"{meta['tiles'][0]['name']}_far.glb").read_bytes()
    far_header = json.loads(far[20 : 20 + int.from_bytes(far[12:16], "little")])
    assert [n["name"] for n in far_header["nodes"] if "mesh" in n] == ["far"]
    assert "OpenStreetMap" in meta["attribution"]
    assert meta["spawns"] and "yaw_deg" in meta["spawns"][0]
