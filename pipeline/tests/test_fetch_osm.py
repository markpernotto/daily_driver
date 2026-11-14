import pytest

from pipeline.fetch_osm import parse_overpass

SAMPLE = {
    "elements": [
        {"type": "node", "id": 1, "lat": 44.0, "lon": -121.3},
        {
            "type": "node",
            "id": 2,
            "lat": 44.001,
            "lon": -121.3,
            "tags": {"highway": "stop", "direction": "forward"},
        },
        {"type": "node", "id": 3, "lat": 44.002, "lon": -121.3},
        {
            "type": "way",
            "id": 10,
            "nodes": [1, 2, 3],
            "tags": {"highway": "residential", "name": "NW Wall St", "maxspeed": "25 mph"},
        },
        {"type": "way", "id": 11, "nodes": [1, 3], "tags": {"highway": "footway"}},
        {"type": "way", "id": 12, "nodes": [3, 1], "tags": {"highway": "primary"}},
        {
            "type": "relation",
            "id": 100,
            "tags": {"type": "restriction", "restriction": "no_left_turn"},
            "members": [
                {"type": "way", "ref": 10, "role": "from"},
                {"type": "node", "ref": 3, "role": "via"},
                {"type": "way", "ref": 12, "role": "to"},
            ],
        },
    ]
}


def test_parse_filters_and_keeps_controls():
    data = parse_overpass(SAMPLE, ["residential", "primary"])
    assert [w.osm_id for w in data.ways] == [10, 12]
    assert data.ways[0].tags["maxspeed"] == "25 mph"
    stops = data.control_nodes(["stop", "give_way"])
    assert [n.osm_id for n in stops] == [2]
    assert stops[0].tags["direction"] == "forward"
    assert len(data.restrictions) == 1
    r = data.restrictions[0]
    assert (r.kind, r.from_way, r.via_node, r.to_way) == ("no_left_turn", 10, 3, 12)


def test_skeleton_copy_keeps_tags():
    payload = {
        "elements": SAMPLE["elements"] + [{"type": "node", "id": 2, "lat": 44.001, "lon": -121.3}]
    }
    data = parse_overpass(payload, ["residential", "primary"])
    assert data.nodes[2].tags["highway"] == "stop"


def test_overrides_apply():
    data = parse_overpass(SAMPLE, ["residential", "primary"], {"10": {"maxspeed": "20 mph"}})
    assert data.ways[0].tags["maxspeed"] == "20 mph"


def test_bbox_quadrants_cover_the_box():
    from pipeline.config import BBox

    b = BBox(40.7, -74.02, 40.82, -73.93)
    qs = b.quadrants()
    assert len(qs) == 4
    assert min(q.south for q in qs) == b.south and max(q.north for q in qs) == b.north
    assert min(q.west for q in qs) == b.west and max(q.east for q in qs) == b.east
    assert sum((q.north - q.south) * (q.east - q.west) for q in qs) == pytest.approx(
        (b.north - b.south) * (b.east - b.west)
    )
