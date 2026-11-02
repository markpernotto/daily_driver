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
    two_way = Way(1, "residential", [1, 2], {"lanes": "2"})
    kinds = [k for _, k in marking_offsets(two_way, 7.0, rc)]
    assert kinds == ["center", "edge", "edge"]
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
