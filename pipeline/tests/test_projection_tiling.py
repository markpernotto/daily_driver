import numpy as np
import pytest

from pipeline.config import Config
from pipeline.projection import LocalFrame
from pipeline.tiling import TileKey, split_faces_by_tile, tile_bounds, tile_for


@pytest.fixture(scope="module")
def frame() -> LocalFrame:
    cfg = Config.load("config.yaml")
    lat, lon = cfg.origin_latlon
    return LocalFrame.from_origin(lat, lon, cfg.epsg, base_elevation=1100.0)


def test_origin_is_zero(frame):
    en = frame.latlon_to_local(np.array([44.058]), np.array([-121.315]))
    assert np.allclose(en, 0.0, atol=1e-6)


def test_north_is_negative_z(frame):
    en = frame.latlon_to_local(np.array([44.068]), np.array([-121.315]))
    xyz = frame.local_to_godot(en, 1100.0)
    assert xyz[0][2] < -1000 and abs(xyz[0][0]) < 50  # ~1.1 km north
    assert xyz[0][1] == pytest.approx(0.0)


def test_east_is_positive_x(frame):
    en = frame.latlon_to_local(np.array([44.058]), np.array([-121.305]))
    xyz = frame.local_to_godot(en, 1150.0)
    assert xyz[0][0] > 700 and xyz[0][1] == pytest.approx(50.0)


def test_roundtrip(frame):
    en = np.array([[123.4, -567.8]])
    assert np.allclose(frame.godot_to_local(frame.local_to_godot(en, 0.0)), en)


def test_tile_for_and_bounds():
    assert tile_for(0.0, 0.0, 500) == TileKey(0, 0)
    assert tile_for(-0.1, 499.9, 500) == TileKey(-1, 0)
    assert tile_for(1250.0, -1250.0, 500) == TileKey(2, -3)
    assert tile_bounds(TileKey(2, -3), 500) == (1000, -1500, 1500, -1000)


def test_split_faces_by_tile_reindexes():
    verts = np.array(
        [[10, 0, 10], [20, 0, 10], [10, 0, 20], [610, 0, 10], [620, 0, 10], [610, 0, 20]],
        dtype=float,
    )
    faces = np.array([[0, 1, 2], [3, 4, 5]])
    tiles = split_faces_by_tile(verts, faces, 500)
    assert set(tiles) == {TileKey(0, 0), TileKey(1, 0)}
    v, f = tiles[TileKey(1, 0)]
    assert len(v) == 3 and f.tolist() == [[0, 1, 2]]
    assert np.allclose(v[0], [610, 0, 10])
