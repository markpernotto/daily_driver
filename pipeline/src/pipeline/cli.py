"""`uv run pipeline [--city <id>] <command>`: build, fetch-osm, fetch-dem, clean, clearance."""

from __future__ import annotations

import argparse
import shutil
import sys
from pathlib import Path

from pipeline.config import Config
from pipeline.projection import LocalFrame


def _frame(cfg: Config, dem) -> LocalFrame:
    lat, lon = cfg.origin_latlon
    base = cfg.base_elevation_m
    frame = LocalFrame.from_origin(lat, lon, cfg.epsg)
    if base is None and dem is not None:
        import numpy as np

        base = float(dem.sample_utm(np.array([[frame.origin_e, frame.origin_n]]))[0])
    return LocalFrame(cfg.epsg, frame.origin_e, frame.origin_n, base or 0.0)


def cmd_build(cfg: Config, flat: bool) -> int:
    from pipeline import export, fetch_osm

    osm = fetch_osm.load_or_fetch(cfg)
    fetch_osm.save_build_json(osm, cfg.path("build_dir") / "osm.json")
    print(
        f"OSM: {len(osm.ways)} ways, {len(osm.nodes)} nodes, {len(osm.restrictions)} restrictions"
    )
    hf = None
    if flat:
        frame = _frame(cfg, None)
    else:
        from pipeline import fetch_dem
        from pipeline.terrain import Dem, Heightfield

        dem = Dem(fetch_dem.fetch_and_mosaic(cfg), cfg.epsg)
        frame = _frame(cfg, dem)
        hf = Heightfield.from_dem(
            frame,
            dem,
            *_bbox_extent(cfg, frame),
            float(cfg.raw["terrain"]["spacing_m"]),
            cfg.tile_size_m,
        )
        dem.close()
        print(
            f"heightfield: {hf.cols}x{hf.rows} at {hf.spacing} m, "
            f"{hf.h.min():.0f}..{hf.h.max():.0f} m, base {frame.base_elevation:.1f} m"
        )
    layers, graph = export.build_roads(cfg, frame, osm, hf)
    if cfg.raw.get("buildings", {}).get("enabled") or cfg.raw.get("trees", {}).get("enabled"):
        from pipeline import scenery as scen

        sc = scen.parse_scenery(scen.fetch_scenery(cfg))
        print(
            f"scenery: {len(sc.buildings)} buildings, {len(sc.trees)} trees, {len(sc.woods)} woods"
        )
        extra = export.build_scenery(cfg, frame, sc, hf, graph)
        for name, mesh in extra.items():
            print(f"  {name}: {len(mesh[1])} triangles")
        layers.update(extra)
        import json

        rows = scen.address_table(sc, frame)
        out_dir = cfg.path("out_dir")
        out_dir.mkdir(parents=True, exist_ok=True)
        (out_dir / "addresses.json").write_text(json.dumps({"addresses": rows}))
        print(f"  addresses: {len(rows)}")
    out = export.write_tiles(cfg, frame, layers, graph, hf, cfg.path("out_dir"))
    print(f"wrote {out}")
    return 0


def _bbox_extent(cfg: Config, frame: LocalFrame) -> tuple[float, float, float, float]:
    """(min_x, min_z, max_x, max_z) in Godot axes covering the city bbox."""
    import numpy as np

    b = cfg.bbox
    corners = frame.latlon_to_local(
        np.array([b.south, b.south, b.north, b.north]), np.array([b.west, b.east, b.west, b.east])
    )
    xs, zs = corners[:, 0], -corners[:, 1]
    return float(xs.min()), float(zs.min()), float(xs.max()), float(zs.max())


def cmd_clean(cfg: Config) -> int:
    for key in ("build_dir", "out_dir"):
        d = cfg.path(key)
        for p in d.iterdir() if d.exists() else []:
            if p.name != ".gitkeep":
                shutil.rmtree(p) if p.is_dir() else p.unlink()
    return 0


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(prog="pipeline")
    ap.add_argument("--config", default="config.yaml")
    ap.add_argument("--city", default="bend", help="city id, one of cities/*.yaml")
    sub = ap.add_subparsers(dest="cmd", required=True)
    b = sub.add_parser("build", help="fetch data and write tiles")
    b.add_argument("--flat", action="store_true", help="skip DEM; roads on a flat plane (Phase 2)")
    b.add_argument(
        "--spacing", type=float, default=None, help="terrain mesh spacing in m (overrides config)"
    )
    sub.add_parser("fetch-osm", help="fetch and cache OSM only")
    sub.add_parser("fetch-dem", help="fetch and mosaic DEM only")
    sub.add_parser("clean", help="remove build outputs (keeps raw cache)")
    sub.add_parser("clearance", help="list headroom under every bridge in the built tiles")
    args = ap.parse_args(argv)
    cfg = Config.load(Path(args.config), args.city)
    print(f"city: {cfg.city['name']} ({cfg.city_id})")
    if args.cmd == "build":
        if getattr(args, "spacing", None):
            cfg.raw["terrain"]["spacing_m"] = float(args.spacing)
        return cmd_build(cfg, args.flat)
    if args.cmd == "fetch-osm":
        from pipeline import fetch_osm

        osm = fetch_osm.load_or_fetch(cfg, force=True)
        print(f"{len(osm.ways)} ways")
        return 0
    if args.cmd == "fetch-dem":
        from pipeline import fetch_dem

        print(fetch_dem.fetch_and_mosaic(cfg))
        return 0
    if args.cmd == "clean":
        return cmd_clean(cfg)
    if args.cmd == "clearance":
        from pipeline.check import report_clearance

        tc = cfg.raw["terrain"]
        low = report_clearance(
            cfg.path("out_dir") / "tiles.json",
            float(tc.get("bridge_deck_m", 1.0)),
            float(tc.get("underpass_clearance_m", 4.6))
            - float(cfg.roads.get("graph_height_tol_m", 0.3))
            - 0.1,
        )
        return 1 if low else 0
    return 1


if __name__ == "__main__":
    sys.exit(main())
