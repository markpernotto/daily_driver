"""Fetch USGS 3DEP elevation covering the bbox via The National Map access API and mosaic it."""

from __future__ import annotations

import re
from pathlib import Path

import requests

from pipeline.config import Config


def list_products(cfg: Config, dataset: str) -> list[dict]:
    b = cfg.bbox
    params = {
        "datasets": dataset["name"] if isinstance(dataset, dict) else dataset,
        "bbox": f"{b.west},{b.south},{b.east},{b.north}",
        "prodFormats": "GeoTIFF",
        "max": 200,
        "outputFormat": "JSON",
    }
    headers = {"User-Agent": cfg.raw["sources"]["user_agent"]}
    resp = requests.get(
        cfg.raw["sources"]["tnm_products_url"], params=params, headers=headers, timeout=120
    )
    resp.raise_for_status()
    return resp.json().get("items", [])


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
    """The National Map lists every historical edition of each 1°x1° cell, and mixes in
    coarser products with similar names. Keep one file per cell: the newest edition whose
    title contains the dataset's own label."""
    best: dict[str, dict] = {}
    for it in items:
        title = it.get("title", "")
        if title_must_contain.lower() not in title.lower():
            continue
        m = _CELL.search(title)
        if not m:
            continue
        cell = m.group(1).lower()
        key = str(it.get("publicationDate", ""))
        if cell not in best or key > str(best[cell].get("publicationDate", "")):
            best[cell] = it
    return [best[k] for k in sorted(best)]


def fetch_and_mosaic(cfg: Config) -> Path:
    """Download the first dataset in config that has coverage, mosaic the part covering the
    bbox (plus a margin) into one GeoTIFF under the build dir."""
    import rasterio
    from rasterio.merge import merge

    raw = cfg.path("raw_dir") / "dem"
    out = cfg.path("build_dir") / "dem_mosaic.tif"
    if out.exists():
        return out
    b = cfg.bbox
    margin = float(cfg.raw["terrain"].get("dem_margin_deg", 0.01))
    for dataset in cfg.raw["sources"]["dem_datasets"]:
        items = newest_per_cell(list_products(cfg, dataset), dataset["title_contains"])
        if not items:
            continue
        ua = cfg.raw["sources"]["user_agent"]
        files = [
            download(it["downloadURL"], raw / Path(it["downloadURL"]).name, ua) for it in items
        ]
        srcs = [rasterio.open(f) for f in files]
        try:
            mosaic, transform = merge(
                srcs, bounds=(b.west - margin, b.south - margin, b.east + margin, b.north + margin)
            )
            meta = srcs[0].meta.copy()
            meta.update(height=mosaic.shape[1], width=mosaic.shape[2], transform=transform)
            out.parent.mkdir(parents=True, exist_ok=True)
            with rasterio.open(out, "w", **meta) as dst:
                dst.write(mosaic)
        finally:
            for s in srcs:
                s.close()
        return out
    raise RuntimeError("no 3DEP coverage found for bbox in any configured dataset")
