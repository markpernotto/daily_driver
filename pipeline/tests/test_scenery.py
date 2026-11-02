"""Scenery: ear clipping, extrusion, building heights, tree fill off roads, curbs."""

import numpy as np

from pipeline.config import Config
from pipeline.projection import LocalFrame
from pipeline.scenery import (
    Scenery,
    address_table,
    building_height_m,
    building_meshes,
    curb_mesh,
    earclip,
    extrude,
    parse_scenery,
    tree_meshes,
    tree_points,
)


def test_earclip_concave():
    # L shape: 6 vertices → 4 triangles, total area 3.
    ring = np.array([[0, 0], [2, 0], [2, 1], [1, 1], [1, 2], [0, 2]], dtype=float)
    tris = earclip(ring)
    assert len(tris) == 4
    area = 0.0
    for t in tris:
        a, b, c = ring[t]
        area += abs((b[0] - a[0]) * (c[1] - a[1]) - (c[0] - a[0]) * (b[1] - a[1])) / 2
    assert abs(area - 3.0) < 1e-9


def test_extrude_box():
    ring = np.array([[0, 0], [4, 0], [4, 3], [0, 3]], dtype=float)
    v, f = extrude(ring, 10.0, 16.0)
    assert v[:, 1].min() == 10.0 and v[:, 1].max() == 16.0
    assert len(f) == 4 * 2 + 2


def test_building_heights():
    bc = Config.load("config.yaml").raw["buildings"]
    assert building_height_m({"height": "12"}, bc) == 12
    assert building_height_m({"building:levels": "3"}, bc) == 3 * bc["level_height_m"]
    assert building_height_m({"building": "apartments"}, bc) == bc["height_by_type"]["apartments"]
    assert building_height_m({"building": "yes"}, bc) == bc["default_height_m"]


def test_parse_and_mesh_scenery():
    cfg = Config.load("config.yaml")
    lat, lon = cfg.origin_latlon
    frame = LocalFrame.from_origin(lat, lon, cfg.epsg)
    payload = {
        "elements": [
            {"type": "node", "id": 1, "lat": lat, "lon": lon},
            {"type": "node", "id": 2, "lat": lat, "lon": lon + 0.0002},
            {"type": "node", "id": 3, "lat": lat + 0.0001, "lon": lon + 0.0002},
            {"type": "node", "id": 4, "lat": lat + 0.0001, "lon": lon},
            {"type": "node", "id": 5, "lat": lat + 0.001, "lon": lon, "tags": {"natural": "tree"}},
            {
                "type": "node",
                "id": 50,
                "lat": lat + 0.0015,
                "lon": lon,
                "tags": {"addr:housenumber": "12", "addr:street": "Elm Street"},
            },
            {"type": "node", "id": 6, "lat": lat + 0.002, "lon": lon},
            {"type": "node", "id": 7, "lat": lat + 0.002, "lon": lon + 0.002},
            {"type": "node", "id": 8, "lat": lat + 0.004, "lon": lon + 0.002},
            {"type": "node", "id": 9, "lat": lat + 0.004, "lon": lon},
            {
                "type": "way",
                "id": 10,
                "nodes": [1, 2, 3, 4, 1],
                "tags": {"building": "house", "addr:housenumber": "7", "addr:street": "Oak Ave"},
            },
            {"type": "way", "id": 11, "nodes": [6, 7, 8, 9, 6], "tags": {"natural": "wood"}},
            {"type": "way", "id": 12, "nodes": [1, 2], "tags": {"building": "yes"}},  # open: skip
        ]
    }
    sc = parse_scenery(payload)
    assert len(sc.buildings) == 1 and len(sc.trees) == 1 and len(sc.woods) == 1
    rows = address_table(sc, frame)
    assert sorted(r[0] for r in rows) == ["12", "7"] and all(len(r) == 4 for r in rows)
    groups = building_meshes(sc, frame, None, cfg.raw["buildings"])
    walls = [m for k, v in groups.items() if k.startswith("walls_") for m in v]
    assert len(walls) == 1 and walls[0][0][:, 1].max() == 5.5
    assert len(groups["roofs"]) == 1 and groups["roofs"][0][0][:, 1].min() == 5.5
    # A road through the middle of the wood keeps trees off it.
    wood_mid = frame.latlon_to_local(np.array([lat + 0.003]), np.array([lon + 0.001]))
    road = np.array(
        [[wood_mid[0, 0] - 500, -wood_mid[0, 1]], [wood_mid[0, 0] + 500, -wood_mid[0, 1]]]
    )
    tc = dict(cfg.raw["trees"], street_tree_spacing_m=0.0)
    pts = tree_points(sc, frame, [(road, 9.5, "residential")], tc)
    assert len(pts) > 10
    assert np.all(np.abs(pts[:, 1] - (-wood_mid[0, 1])) > tc["road_clearance_m"] - 1e-6)
    # Street trees line a residential road on both sides, outside the clearance.
    tc2 = dict(cfg.raw["trees"], street_tree_spacing_m=24.0, road_clearance_m=5.0)
    pts2 = tree_points(Scenery(), frame, [(road, 9.5, "residential")], tc2)
    assert len(pts2) >= 2 * 40
    assert np.all(np.abs(np.abs(pts2[:, 1] - (-wood_mid[0, 1])) - (9.5 / 2 + 3.5)) < 1e-6)
    trunks, canopy = tree_meshes(pts, frame, None, cfg.raw["trees"])
    assert len(trunks[1]) == 8 * len(pts) and len(canopy[1]) == 10 * len(pts)


def test_curb_mesh():
    inner = np.array([[0, 0, 0], [0, 0, -10], [0, 0, -20]], dtype=float)
    outer = inner + np.array([0.3, 0, 0])
    v, f = curb_mesh(inner, outer, 0.15)
    assert len(v) == 9 and len(f) == 8
    assert v[:, 1].max() == 0.15


def test_scenery_dataclass_defaults():
    assert Scenery().trees.shape == (0, 2)
