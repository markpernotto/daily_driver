"""Fetch USGS 3DEP elevation covering the bbox via The National Map access API and mosaic it."""

from __future__ import annotations

from pathlib import Path

import requests

from pipeline.config import Config


def list_products(cfg: Config, dataset: str) -> list[dict]:
    b = cfg.bbox
    params = {
        "datasets": dataset,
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


def fetch_and_mosaic(cfg: Config) -> Path:
    """Download the first dataset in config that has coverage, mosaic to one GeoTIFF."""
    import rasterio
    from rasterio.merge import merge

    raw = cfg.path("raw_dir") / "dem"
    out = cfg.path("build_dir") / "dem_mosaic.tif"
    if out.exists():
        return out
    for dataset in cfg.raw["sources"]["dem_datasets"]:
        items = list_products(cfg, dataset)
        if not items:
            continue
        ua = cfg.raw["sources"]["user_agent"]
        files = [
            download(it["downloadURL"], raw / Path(it["downloadURL"]).name, ua) for it in items
        ]
        srcs = [rasterio.open(f) for f in files]
        try:
            mosaic, transform = merge(srcs)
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
