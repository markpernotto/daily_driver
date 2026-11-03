"""Checks on built tiles: `pipeline --city <id> clearance` lists every road crossing under
a bridge deck with its headroom, flagging those below terrain.underpass_clearance_m."""

from __future__ import annotations

import json
from pathlib import Path

import numpy as np

from pipeline.roads import seg_intersections

Crossing = tuple[float, str, str, float, float]
"""(headroom_m, bridge name, lower road name, x, z) in Godot axes."""


def clearances(graph: dict, deck_thickness_m: float) -> list[Crossing]:
    """Headroom under every bridge edge in a tiles.json graph, lowest first."""
    edges = graph["edges"]
    bridges = [e for e in edges if e.get("bridge")]
    others = [e for e in edges if not e.get("bridge")]
    rows: list[Crossing] = []
    for b in bridges:
        bp = np.array(b["points"], dtype=np.float64)
        bxz = bp[:, [0, 2]]
        lo, hi = bxz.min(axis=0), bxz.max(axis=0)
        b_nodes = set(b["nodes"])
        for o in others:
            op = np.array(o["points"], dtype=np.float64)
            oxz = op[:, [0, 2]]
            if (oxz.max(axis=0) < lo - 1.0).any() or (oxz.min(axis=0) > hi + 1.0).any():
                continue
            if b_nodes & set(o["nodes"]):
                continue
            for ib, tb, io, to in seg_intersections(bxz, oxz):
                deck = bp[ib, 1] + tb * (bp[ib + 1, 1] - bp[ib, 1])
                road = op[io, 1] + to * (op[io + 1, 1] - op[io, 1])
                at = bxz[ib] + tb * (bxz[ib + 1] - bxz[ib])
                rows.append(
                    (
                        float(deck - deck_thickness_m - road),
                        b["name"] or b["highway"],
                        o["name"] or o["highway"],
                        float(at[0]),
                        float(at[1]),
                    )
                )
    rows.sort()
    return rows


def report_clearance(tiles_json: Path, deck_thickness_m: float, min_clearance_m: float) -> int:
    """Print the crossings; return the number below min_clearance_m."""
    graph = json.loads(tiles_json.read_text())["graph"]
    rows = clearances(graph, deck_thickness_m)
    low = [r for r in rows if r[0] < min_clearance_m]
    print(f"{len(rows)} crossings under bridges, {len(low)} below {min_clearance_m:.1f} m")
    for headroom, bridge, road, x, z in rows:
        flag = "LOW " if headroom < min_clearance_m else "    "
        where = f"at x={x:.0f} z={z:.0f}"
        print(f"{flag}{headroom:6.2f} m  {bridge[:30]:30s} over {road[:30]:30s} {where}")
    return len(low)
