"""Fetch USGS 3DEP elevation covering the bbox via The National Map access API and mosaic it."""

from __future__ import annotations

import re
from pathlib import Path

import requests

from pipeline.config import Config


def list_products(cfg: Config, dataset: str | dict) -> list[dict]:
    """Every GeoTIFF product of a dataset touching the bbox (The National Map pages at 100)."""
    b = cfg.bbox
    headers = {"User-Agent": cfg.raw["sources"]["user_agent"]}
    items: list[dict] = []
    offset = 0
    while True:
        params = {
            "datasets": dataset["name"] if isinstance(dataset, dict) else dataset,
            "bbox": f"{b.west},{b.south},{b.east},{b.north}",
            "prodFormats": "GeoTIFF",
            "max": 100,
            "offset": offset,
            "outputFormat": "JSON",
        }
        resp = requests.get(
            cfg.raw["sources"]["tnm_products_url"], params=params, headers=headers, timeout=120
        )
        resp.raise_for_status()
        got = resp.json().get("items", [])
        items += got
        if len(got) < 100:
            return items
        offset += 100


def download(url: str, dest: Path, user_agent: str = "bend-drive-pipeline/0.1") -> Path:
    if dest.exists():
        return dest
    dest.parent.mkdir(parents=True, exist_ok=True)
    with requests.get(url, stream=True, timeout=600, headers={"User-Agent": user_agent}) as r:
        r.raise_for_status()
        tmp = dest.with_suffix(".part")
        with tmp.open("wb") as f:
            for chunk in r.iter_content(1 << 20):
                f.write(chunk)
        tmp.rename(dest)
    return dest


_CELL = re.compile(r"\b([ns]\d{2}[ew]\d{3})\b", re.I)


def newest_per_cell(items: list[dict], title_must_contain: str) -> list[dict]:
    """The National Map lists every historical edition of each cell, and mixes in coarser
    products with similar names. Keep one file per cell (a 1°x1° cell name, else the
    tile code that ends the title): the newest edition whose title contains the dataset's
    own label."""
    best: dict[str, dict] = {}
    for it in items:
        title = it.get("title", "")
        if title_must_contain.lower() not in title.lower():
            continue
        m = _CELL.search(title)
        cell = m.group(1).lower() if m else title.split()[-1].lower()
        key = str(it.get("publicationDate", ""))
        if cell not in best or key > str(best[cell].get("publicationDate", "")):
            best[cell] = it
    return [best[k] for k in sorted(best)]


def _horizontal_crs(crs):
    """rasterio CRS without a vertical component (OPR lidar tiles carry NAVD88 heights)."""
    import rasterio
    from pyproj import CRS as PCRS

    p = PCRS.from_wkt(crs.to_wkt())
    if p.sub_crs_list:
        p = p.sub_crs_list[0]
    return rasterio.crs.CRS.from_wkt(p.to_wkt())


def fetch_and_mosaic(cfg: Config) -> Path:
    """Download the first dataset in config that has coverage, mosaic the part covering the
    bbox (plus a margin) into one GeoTIFF under the build dir, at terrain.mosaic_res_m if
    set (lidar tiles at 0.5 m would be gigabytes; 2.5 m is plenty for a 5 m mesh)."""
    import hashlib
    import json
    from concurrent.futures import ThreadPoolExecutor

    import rasterio
    from pyproj import Transformer
    from rasterio.enums import Resampling
    from rasterio.merge import merge

    tc = cfg.raw["terrain"]
    res = tc.get("mosaic_res_m")
    key = hashlib.sha1(
        json.dumps([cfg.raw["sources"]["dem_datasets"], res], sort_keys=True).encode()
    ).hexdigest()[:8]
    raw = cfg.path("raw_dir") / "dem"
    out = cfg.path("build_dir") / f"dem_mosaic_{key}.tif"
    if out.exists():
        return out
    b = cfg.bbox
    margin = float(tc.get("dem_margin_deg", 0.01))
    for dataset in cfg.raw["sources"]["dem_datasets"]:
        items = newest_per_cell(list_products(cfg, dataset), dataset["title_contains"])
        if not items:
            continue
        ua = cfg.raw["sources"]["user_agent"]
        total = sum(int(it.get("sizeInBytes", 0)) for it in items) / 1e9
        print(f"DEM: {dataset['name']}: {len(items)} files, {total:.2f} GB")

        def _get(it: dict, agent: str = ua) -> Path:
            return download(it["downloadURL"], raw / Path(it["downloadURL"]).name, agent)

        with ThreadPoolExecutor(max_workers=8) as pool:
            files = list(pool.map(_get, items))
        srcs = [rasterio.open(f) for f in files]
        try:
            crs = _horizontal_crs(srcs[0].crs)
            tf = Transformer.from_crs("EPSG:4326", crs.to_wkt(), always_xy=True)
            xs, ys = tf.transform(
                [b.west - margin, b.east + margin, b.west - margin, b.east + margin],
                [b.south - margin, b.south - margin, b.north + margin, b.north + margin],
            )
            bounds = (min(xs), min(ys), max(xs), max(ys))
            kwargs = {"bounds": bounds, "nodata": srcs[0].nodata}
            if res:
                kwargs["res"] = (float(res), float(res))
                kwargs["resampling"] = Resampling.average
            mosaic, transform = merge(srcs, **kwargs)
            meta = srcs[0].meta.copy()
            meta.update(
                height=mosaic.shape[1],
                width=mosaic.shape[2],
                transform=transform,
                crs=crs,
                compress="deflate",
            )
            out.parent.mkdir(parents=True, exist_ok=True)
            with rasterio.open(out, "w", **meta) as dst:
                dst.write(mosaic)
        finally:
            for s in srcs:
                s.close()
        print(f"DEM mosaic: {out.name} {mosaic.shape[2]}x{mosaic.shape[1]} px")
        return out
    raise RuntimeError("no 3DEP coverage found for bbox in any configured dataset")
