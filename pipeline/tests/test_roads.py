import numpy as np
import pytest

from pipeline.config import MPH_TO_MPS, Config
from pipeline.roads import (
    Way,
    bridge_heights,
    densify,
    disc_mesh,
    parse_length_m,
    parse_maxspeed_mps,
    ribbon_mesh,
    road_maxspeed_mps,
    road_width_m,
    smooth_heights,
)


@pytest.fixture(scope="module")
def cfg() -> Config:
    return Config.load("config.yaml")


def test_parse_length():
    assert parse_length_m("7") == 7
    assert parse_length_m("7.5 m") == 7.5
    assert parse_length_m("24 ft") == pytest.approx(7.3152)
    assert parse_length_m("24'") == pytest.approx(7.3152)
    assert parse_length_m("wide") is None
    assert parse_length_m(None) is None


def test_parse_maxspeed():
    assert parse_maxspeed_mps("25 mph") == pytest.approx(25 * MPH_TO_MPS)
    assert parse_maxspeed_mps("50") == pytest.approx(50 / 3.6)
    assert parse_maxspeed_mps("signals") is None


def test_width_rules(cfg):
    rc = cfg.roads
    assert road_width_m(Way(1, "residential", [1, 2], {"width": "9"}), rc) == 9
    # lanes × 3.6 + two 1.0 m shoulders, floored at the class default.
    assert road_width_m(Way(1, "residential", [1, 2], {"lanes": "4"}), rc) == pytest.approx(16.4)
    assert road_width_m(Way(1, "secondary", [1, 2], {"lanes": "1"}), rc) == 12
    assert road_width_m(Way(1, "primary", [1, 2]), rc) == 13
    assert road_width_m(Way(1, "residential", [1, 2]), rc) == 9.5
    assert road_width_m(Way(1, "weird_class", [1, 2]), rc) == 9.5


def test_maxspeed_defaults(cfg):
    rc = cfg.roads
    assert road_maxspeed_mps(Way(1, "residential", [1, 2]), rc) == pytest.approx(25 * MPH_TO_MPS)
    assert road_maxspeed_mps(
        Way(1, "primary", [1, 2], {"maxspeed": "45 mph"}), rc
    ) == pytest.approx(45 * MPH_TO_MPS)


def test_oneway_and_roundabout():
    assert Way(1, "residential", [1, 2]).oneway == 0
    assert Way(1, "residential", [1, 2], {"oneway": "yes"}).oneway == 1
    assert Way(1, "residential", [1, 2], {"oneway": "-1"}).oneway == -1
    rb = Way(1, "primary", [1, 2, 3, 1], {"junction": "roundabout"})
    assert rb.is_roundabout and rb.oneway == 1
    assert Way(1, "primary", [1, 2], {"junction": "roundabout", "oneway": "no"}).oneway == 0


def test_densify_spacing():
    pts = densify(np.array([[0.0, 0.0], [100.0, 0.0]]), 5.0)
    assert len(pts) == 21
    gaps = np.diff(pts[:, 0])
    assert np.allclose(gaps, 5.0)
    assert np.allclose(pts[-1], [100.0, 0.0])


def test_densify_keeps_vertices():
    pts = densify(np.array([[0.0, 0.0], [7.0, 0.0], [7.0, 7.0]]), 5.0)
    assert any(np.allclose(p, [7.0, 0.0]) for p in pts)


def test_smooth_preserves_constant_and_length():
    h = np.full(50, 1200.0)
    assert np.allclose(smooth_heights(h, 7), h)
    noisy = np.linspace(0, 10, 50) + np.random.default_rng(0).normal(0, 0.5, 50)
    s = smooth_heights(noisy, 6)  # even window is forced odd
    assert len(s) == 50
    assert np.std(np.diff(s)) < np.std(np.diff(noisy))


def test_bridge_is_linear():
    h = bridge_heights(np.array([10.0, 50.0, 2.0, 20.0]))
    assert np.allclose(h, np.linspace(10.0, 20.0, 4))


def test_ribbon_geometry():
    center = np.array([[0.0, 0.0, 0.0], [0.0, 0.0, -10.0], [0.0, 0.0, -20.0]])  # heading -Z
    v, f = ribbon_mesh(center, 8.0)
    assert v.shape == (6, 3) and f.shape == (4, 3)
    # Left of travel (toward -Z) is -X in Godot's right-handed Y-up frame.
    assert v[0][0] == pytest.approx(-4.0) and v[1][0] == pytest.approx(4.0)
    # Faces wind counter-clockwise seen from above (+Y).
    for tri in f:
        a, b, c = v[tri]
        n = np.cross(b - a, c - a)
        assert n[1] > 0


def test_ribbon_needs_two_points():
    with pytest.raises(ValueError):
        ribbon_mesh(np.zeros((1, 3)), 5.0)


def test_disc_faces_up():
    v, f = disc_mesh(np.array([1.0, 2.0, 3.0]), 5.0, 12)
    assert len(v) == 13 and len(f) == 12
    for tri in f:
        a, b, c = v[tri]
        assert np.cross(b - a, c - a)[1] > 0


def test_marking_offsets_two_way_and_one_way():
    from pipeline.config import Config
    from pipeline.roads import Way, keep_outside, marking_offsets, offset_polyline, runs

    rc = Config.load("config.yaml").roads
    two_way = Way(1, "secondary", [1, 2], {"lanes": "2"})
    kinds = [k for _, k in marking_offsets(two_way, 7.0, rc)]
    assert kinds == ["center", "edge", "edge"]
    # Residential streets are unmarked unless striped for bikes or tagged.
    assert marking_offsets(Way(5, "residential", [1, 2], {"lanes": "2"}), 9.5, rc) == []
    assert marking_offsets(Way(6, "tertiary", [1, 2], {"lane_markings": "no"}), 11.0, rc) == []
    four_lane = Way(2, "primary", [1, 2], {"lanes": "4"})
    assert [k for _, k in marking_offsets(four_lane, 14.0, rc)].count("lane") == 2
    one_way = Way(3, "tertiary", [1, 2], {"oneway": "yes", "lanes": "2"})
    offs = marking_offsets(one_way, 7.0, rc)
    assert "center" not in [k for _, k in offs] and (0.0, "lane") in offs
    assert marking_offsets(Way(4, "service", [1, 2]), 5.0, rc) == []
    line = np.array([[0.0, 0.0, 0.0], [0.0, 0.0, -10.0]])  # heading -Z (forward)
    left = offset_polyline(line, 2.0)
    assert np.allclose(left[:, 0], -2.0)  # left of -Z travel is -X
    keep = keep_outside(line, [(np.array([0.0, 0.0, 0.0]), 3.0)])
    assert keep.tolist() == [False, True]
    assert [r.tolist() for r in runs(np.array([True, True, False, True, True, True]))] == [
        [0, 1],
        [3, 4, 5],
    ]


def test_seg_intersections_and_polyline_s():
    from pipeline.roads import polyline_s, seg_intersections

    a = np.array([[0.0, 0.0], [10.0, 0.0], [20.0, 0.0]])
    b = np.array([[15.0, -5.0], [15.0, 5.0]])
    hits = seg_intersections(a, b)
    assert len(hits) == 1
    ia, ta, ib, tb = hits[0]
    assert (ia, ib) == (1, 0) and ta == pytest.approx(0.5) and tb == pytest.approx(0.5)
    assert seg_intersections(a, a + [0.0, 1.0]) == []  # parallel never counts
    assert np.allclose(polyline_s(a), [0.0, 10.0, 20.0])


def test_abutment_height_takes_highest_ground_beyond_end():
    from pipeline.roads import abutment_height

    def ground(xy):
        # Embankment top is 3 m higher than the blurred bridge end, 6 m out.
        return np.where(xy[:, 0] >= 6.0, 55.7, 52.0)

    end = np.array([0.0, 0.0])
    assert abutment_height(ground, end, np.array([1.0, 0.0]), 10.0) == pytest.approx(55.7)
    assert abutment_height(ground, end, np.array([-1.0, 0.0]), 10.0) == pytest.approx(52.0)
    assert abutment_height(ground, end, np.array([1.0, 0.0]), 0.0) == pytest.approx(52.0)


def test_pin_heights_blends_to_profile():
    from pipeline.roads import pin_heights

    s = np.arange(0.0, 55.0, 5.0)
    h = np.full(len(s), 52.0)
    out = pin_heights(h, s, {0: 55.7}, 10.0)
    assert out[0] == pytest.approx(55.7)
    assert out[1] == pytest.approx(53.85)  # halfway through the blend
    assert np.allclose(out[2:], 52.0)


def test_underpass_heights_digs_a_drivable_dip():
    from pipeline.roads import underpass_heights

    s = np.arange(0.0, 205.0, 5.0)
    h = np.full(len(s), 5.0)
    h[18:23] = 9.0  # void fill under the deck sits above street level
    out = underpass_heights(h, s, [(100.0, -0.5, 12.0)], 0.07)
    i = np.argmin(np.abs(s - 100.0))
    assert out[i] == pytest.approx(-0.5)
    assert np.all(out <= 5.0 + 1e-9)  # void fill replaced, nothing raised
    grades = np.abs(np.diff(out)) / 5.0
    assert grades.max() <= 0.07 + 1e-9
    assert out[0] == pytest.approx(5.0) and out[-1] == pytest.approx(5.0)


def test_underpass_crossings_skip_approaches():
    from pipeline.roads import polyline_s, underpass_crossings

    road = np.array([[0.0, 0.0], [50.0, 0.0], [100.0, 0.0]])
    deck = np.array([[60.0, -20.0], [60.0, 20.0]])
    decks = [(deck, np.array([10.0, 10.0]), 12.0, {7, 8})]
    s = polyline_s(road)
    xs = underpass_crossings(road, s, [1, 2, 3], decks, 5.6, 4.0)
    assert len(xs) == 1
    s_c, max_h, half = xs[0]
    assert (
        s_c == pytest.approx(60.0) and max_h == pytest.approx(4.4) and half == pytest.approx(10.0)
    )
    assert underpass_crossings(road, s, [1, 7], decks, 5.6, 4.0) == []  # shares a node


def test_profile_breakpoints_track_a_dip():
    from pipeline.roads import profile_breakpoints

    s = np.arange(0.0, 105.0, 5.0)
    h = np.maximum(0.0, 3.0 - 0.07 * np.abs(s - 50.0))  # a bump between two nodes
    keep = np.array([0, 20])
    picks = profile_breakpoints(s, h, keep, 0.3)
    assert picks[0] == 0 and picks[-1] == 20 and 10 in picks
    line = np.interp(s, s[picks], h[picks])
    assert np.abs(line - h).max() <= 0.3
    assert profile_breakpoints(s, np.zeros_like(s), keep, 0.3).tolist() == [0, 20]


def test_arm_edge_height_walks_both_ways():
    from pipeline.roads import arm_edge_height

    # Heading -Z, descending 5 % toward -Z; node in the middle.
    z = -np.arange(0.0, 55.0, 5.0)
    xyz = np.column_stack([np.zeros_like(z), 10.0 + 0.05 * z, z])
    assert arm_edge_height(xyz, 5, 6.0) == pytest.approx(10.0 - 0.05 * 31.0)
    assert arm_edge_height(xyz, 0, 6.0) == pytest.approx(10.0 - 0.05 * 6.0)
    assert arm_edge_height(xyz, 10, 100.0) == pytest.approx(10.0 - 0.05 * 50.0)


def test_shift_to_pins_moves_junctions_without_a_notch():
    import numpy as np

    from pipeline.roads import shift_to_pins

    s = np.arange(0.0, 101.0, 5.0)
    h = 100.0 + 0.08 * s  # an 8 % climb
    out = shift_to_pins(h, s, {0: 99.7, 20: 108.4}, 25.0)
    assert abs(out[0] - 99.7) < 1e-9 and abs(out[20] - 108.4) < 1e-9
    # Grade changes stay gentle: no sample-to-sample kink bigger than the shifts spread out.
    grade = np.diff(out) / np.diff(s)
    assert np.max(np.abs(np.diff(grade))) < 0.01
    # Beyond the blend past the last pin the profile is untouched.
    out2 = shift_to_pins(h, s, {0: 99.0}, 25.0)
    assert np.allclose(out2[6:], h[6:])


def test_smooth_heights_by_distance_has_no_step_at_close_nodes():
    import numpy as np

    from pipeline.roads import smooth_heights

    # A 7 % climb sampled every 5 m with two OSM nodes a metre apart in the middle.
    s = np.concatenate([np.arange(0.0, 50.0, 5.0), [50.0, 51.0], np.arange(55.0, 105.0, 5.0)])
    h = 100.0 + 0.07 * s
    out = smooth_heights(h, 7, s, 5.0)
    grade = np.diff(out) / np.diff(s)
    mid = (s[:-1] > 20.0) & (s[1:] < 80.0)
    assert np.allclose(grade[mid], 0.07, atol=0.005)
    # The old index window put a step between the close nodes.
    old = np.diff(smooth_heights(h, 7)) / np.diff(s)
    assert np.max(np.abs(old[mid] - 0.07)) > 0.1


def test_smooth_raise_clears_the_ground_without_ripples():
    import numpy as np

    from pipeline.roads import smooth_raise

    base = np.zeros(40)
    need = np.where(np.arange(40) % 3 == 0, 0.3, -1.0)  # lumpy ground beside the road
    out = smooth_raise(base, need, 2)
    assert np.all(out >= need - 1e-12) and np.all(out >= base)
    assert np.max(np.abs(np.diff(out[5:-5]))) < 0.05


def test_lane_layout_bike_lanes_not_driving_lanes():
    from pipeline.config import Config
    from pipeline.roads import Way, lane_layout, marking_offsets

    rc = Config.load("config.yaml").roads
    # A 13 m primary with no lanes tag and bike lanes both sides: one lane each way, a
    # bike line each side, no phantom second lanes.
    w = Way(1, "primary", [1, 2], {"cycleway": "lane"})
    width = road_width_m(w, rc)
    lay = lane_layout(w, width, rc, "right")
    assert len(lay.lanes) == 2
    offs = marking_offsets(w, width, rc, lay)
    assert [k for _, k in offs].count("lane") == 0
    assert [k for _, k in offs].count("edge") == 2
    assert lay.kerb_offsets(1, "right") == [pytest.approx(1.8)]
    assert lay.kerb_offsets(-1, "right") == [pytest.approx(1.8)]
    # Bike lane on the right only of a one-way road: the lanes shift left.
    ow = Way(2, "tertiary", [1, 2], {"oneway": "yes", "lanes": "2", "cycleway:right": "lane"})
    lay = lane_layout(ow, road_width_m(ow, rc), rc, "right")
    kerb = lay.kerb_offsets(1, "right")
    assert len(kerb) == 2 and kerb[0] > kerb[1]
    assert lay.kerb_offsets(-1, "right") == []
    # Centre turn lane: lanes=3 with one each way.
    tw = Way(3, "secondary", [1, 2], {"lanes": "3", "lanes:forward": "1", "lanes:backward": "1"})
    lay = lane_layout(tw, road_width_m(tw, rc), rc, "right")
    assert lay.centre_turn_m == pytest.approx(3.6)
    assert [k for _, k in marking_offsets(tw, road_width_m(tw, rc), rc, lay)].count("center") == 2
    # Left-hand traffic mirrors the kerb side but not the distances.
    assert lane_layout(w, width, rc, "left").kerb_offsets(1, "left") == [pytest.approx(1.8)]


def test_roundabout_ring_width_and_yield_teeth():
    import numpy as np

    from pipeline.config import Config
    from pipeline.roads import Way, yield_teeth

    rc = Config.load("config.yaml").roads
    ring = Way(1, "tertiary", [1, 2, 1], {"junction": "roundabout"})
    assert road_width_m(ring, rc) == pytest.approx(3.6 + 2.0)
    approach = np.array([[0.0, 0.0, 0.0], [0.0, 0.0, -20.0]])  # ends at the ring, heading -Z
    tri = yield_teeth(approach, 1, 4.0, [1.8], 3.6, "right", {})
    assert tri is not None
    v, f = tri
    assert len(f) >= 3
    # On the right of travel (+X when heading -Z), 4 m short of the ring (z = -16).
    assert v[:, 0].mean() == pytest.approx(1.8, abs=0.01)
    assert v[:, 2].max() <= -15.0 and v[:, 2].min() >= -16.5


def test_dash_runs_and_oneway_width():
    import numpy as np

    from pipeline.config import Config
    from pipeline.roads import Way, dash_runs

    line = np.array([[0.0, 0.0, 0.0], [0.0, 0.0, -36.0]])
    dashes = dash_runs(line, 3.0, 9.0)
    assert len(dashes) == 3
    assert all(np.isclose(abs(d[-1, 2] - d[0, 2]), 3.0) for d in dashes)
    rc = Config.load("config.yaml").roads
    assert road_width_m(Way(1, "primary", [1, 2], {"oneway": "yes"}), rc) == pytest.approx(13 * 0.6)


def test_fill_rules_only_add_missing_tags():
    from pipeline.fetch_osm import parse_overpass

    els = [{"type": "node", "id": i, "lat": 44.0 + i * 1e-4, "lon": -121.3} for i in (1, 2, 3)] + [
        {
            "type": "way",
            "id": 10,
            "nodes": [1, 2],
            "tags": {"highway": "secondary", "name": "W", "oneway": "yes"},
        },
        {
            "type": "way",
            "id": 11,
            "nodes": [2, 3],
            "tags": {"highway": "secondary", "name": "W", "oneway": "yes", "lanes": "3"},
        },
    ]
    rules = [{"match": {"name": "W", "oneway": "yes"}, "fill": {"lanes": 2}}]
    osm = parse_overpass({"elements": els}, ["secondary"], None, rules)
    assert [w.lanes for w in osm.ways] == [2, 3]


def test_point_paint_stop_line_and_crosswalk():
    import numpy as np

    from pipeline.config import Config
    from pipeline.paint import point_paint
    from pipeline.roads import Way, lane_layout

    rc = Config.load("config.yaml").roads
    w = Way(1, "residential", [1, 2, 3], {})
    lay = lane_layout(w, 9.5, rc, "right")
    # Heading -Z: node 2 is a stop sign facing traffic along the points; node 3 a crossing.
    edge = {
        "id": 1,
        "highway": "residential",
        "oneway": 0,
        "width_m": 9.5,
        "nodes": [1, 2, 3],
        "points": [[0.0, 0.0, 0.0], [0.0, 0.0, -20.0], [0.0, 0.0, -40.0]],
    }

    class N:
        def __init__(self, tags):
            self.tags = tags

    nodes = {
        2: N({"highway": "stop", "direction": "forward"}),
        3: N({"highway": "crossing", "crossing": "marked"}),
    }
    controls = [
        {"node": 2, "type": "stop", "direction": "forward", "stop": "", "crossing": ""},
        {"node": 3, "type": "crossing", "direction": "", "stop": "", "crossing": "marked"},
    ]
    cfg = {**rc["markings"]["points"]}
    meshes = point_paint([edge], {1: lay}, nodes, controls, "right", cfg, 0.01)
    stop = [v for _, v, _ in meshes if np.allclose(v[:, 2].mean(), -20.0, atol=0.5)]
    assert len(stop) == 1
    # Across the right-hand lane only (+X of -Z travel): from the centre line to the kerb.
    assert stop[0][:, 0].min() == pytest.approx(0.0, abs=0.01)
    assert stop[0][:, 0].max() == pytest.approx(9.5 / 2 - 0.3, abs=0.01)  # on to the kerb
    bars = [v for _, v, _ in meshes if np.allclose(v[:, 2].mean(), -40.0, atol=0.5)]
    assert len(bars) >= 6  # continental bars across the whole road


def test_underpass_shape_is_rounded_and_keeps_clearance():
    import numpy as np

    from pipeline.roads import underpass_heights

    s = np.arange(0.0, 400.0, 1.0)
    h = np.zeros_like(s)
    v = underpass_heights(h, s, [(200.0, -4.0, 0.0)], 0.07)
    r = underpass_heights(h, s, [(200.0, -4.0, 0.0)], 0.07, 600.0, 20.0)
    assert r[200] <= -4.0 + 1e-9  # clearance at the deck
    assert (r <= v + 1e-9).all()  # never shallower than the plain dig
    # Largest change of grade between neighbouring metres: the V's 7 % kink is gone.
    kink_v = np.abs(np.diff(v, 2)).max()
    kink_r = np.abs(np.diff(r, 2)).max()
    assert kink_v > 0.06 and kink_r < 0.01
