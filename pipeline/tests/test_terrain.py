"""Heightfield: interpolation matches the tile mesh, grading pulls ground to roads, and a
synthetic hill drive produces roads that stay on or above the ground."""

import numpy as np

from pipeline.projection import LocalFrame
from pipeline.terrain import Heightfield


def _slope_field():
    # 3x3 tiles of 100 m at 10 m spacing: z-slope of 0.1 plus a bump.
    n = 31
    xs = np.arange(n) * 10.0
    gx, gz = np.meshgrid(xs, xs, indexing="xy")
    h = 1000.0 + 0.1 * gz + 5.0 * np.exp(-((gx - 150) ** 2 + (gz - 150) ** 2) / 2000.0)
    return Heightfield(0.0, 0.0, 10.0, h.copy())


def test_height_at_matches_mesh_vertices_and_triangles():
    hf = _slope_field()
    frame = LocalFrame(32610, 0.0, 0.0, base_elevation=1000.0)
    v, f = hf.tile_mesh(frame, 100.0, 100.0, 100.0)
    assert v.shape == (121, 3) and f.shape == (200, 3)
    # Every mesh vertex equals the heightfield (relative to base).
    sampled = hf.height_at(v[:, 0], v[:, 2]) - 1000.0
    assert np.allclose(sampled, v[:, 1])
    # Mid-triangle points lie on the triangle's plane.
    for tri in f[:20]:
        p = v[tri].mean(axis=0)
        assert abs(hf.height_at(p[0], p[2]) - 1000.0 - p[1]) < 1e-9


def test_carve_grades_ground_to_road():
    hf = _slope_field()
    xz = np.column_stack([np.full(21, 150.0), np.arange(21) * 10.0 + 50.0])
    road_h = np.full(21, 1010.0)
    before = hf.h.copy()
    hf.carve(xz, road_h, np.full(21, 7.5), 0.05)
    # Vertices on the centerline column at x=150 within the run are at road height - below.
    col = 15
    for row in range(5, 26):
        assert abs(hf.h[row, col] - 1009.95) < 1e-9
    # Vertices far away are untouched.
    assert np.array_equal(hf.h[:, 0], before[:, 0])
    assert np.array_equal(hf.h[:, 30], before[:, 30])


def test_carve_lowest_road_wins_under_ribbon():
    hf = _slope_field()
    # Two crossing roads at different heights; the vertex at their crossing (150, 150)
    # must take the lower one, not whichever sample happens to be nearest.
    a = np.column_stack([np.full(21, 150.0), np.arange(21) * 10.0 + 50.0])
    b = np.column_stack([np.arange(21) * 10.0 + 50.0, np.full(21, 150.0)])
    xz = np.vstack([a, b])
    h = np.concatenate([np.full(21, 1020.0), np.full(21, 1010.0)])
    hf.carve(xz, h, np.full(42, 9.0), 0.05, np.full(42, 5.0))
    assert abs(hf.h[15, 15] - 1009.95) < 1e-9
    # Along road a away from the crossing: road a's height.
    assert abs(hf.h[8, 15] - 1019.95) < 1e-9
