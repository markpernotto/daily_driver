"""`uv run pipeline [--city <id>] <command>`: build, fetch-osm, fetch-dem, clean."""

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
    dem = None
    if not flat:
        from pipeline import fetch_dem
        from pipeline.terrain import Dem

        dem = Dem(fetch_dem.fetch_and_mosaic(cfg), cfg.epsg)
    frame = _frame(cfg, dem)
    layers, graph = export.build_roads(cfg, frame, osm, dem)
    out = export.write_tiles(cfg, frame, layers, graph, dem, cfg.path("out_dir"))
    if dem:
        dem.close()
    print(f"wrote {out}")
    return 0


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
    sub.add_parser("fetch-osm", help="fetch and cache OSM only")
    sub.add_parser("fetch-dem", help="fetch and mosaic DEM only")
    sub.add_parser("clean", help="remove build outputs (keeps raw cache)")
    args = ap.parse_args(argv)
    cfg = Config.load(Path(args.config), args.city)
    print(f"city: {cfg.city['name']} ({cfg.city_id})")
    if args.cmd == "build":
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
    return 1


if __name__ == "__main__":
    sys.exit(main())
