"""Fetch USGS 3DEP elevation covering the bbox via The National Map access API and mosaic it."""

from __future__ import annotations

import re
from pathlib import Path

import numpy as np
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


def download(url: str, dest: Path, user_agent: str = "daily-driver-pipeline/0.1") -> Path:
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
    """Download the elevation source that covers the bbox and mosaic the part covering the
    bbox (plus a margin) into one GeoTIFF under the build dir, at terrain.mosaic_res_m if
    set (lidar tiles at 0.5 m would be gigabytes; 2.5 m is plenty for a 5 m mesh).

    Sources: `sources.dem_wcs` (an OGC WCS 2.0.1 server such as the Environment Agency's
    England lidar) when configured, else the first USGS 3DEP dataset with coverage."""
    import hashlib
    import json
    from concurrent.futures import ThreadPoolExecutor

    tc = cfg.raw["terrain"]
    res = tc.get("mosaic_res_m")
    wcs = cfg.raw["sources"].get("dem_wcs")
    if wcs:
        return fetch_wcs_and_mosaic(cfg, wcs)
    key = hashlib.sha1(
        json.dumps([cfg.raw["sources"]["dem_datasets"], res], sort_keys=True).encode()
    ).hexdigest()[:8]
    raw = cfg.path("raw_dir") / "dem"
    out = cfg.path("build_dir") / f"dem_mosaic_{key}.tif"
    if out.exists():
        return out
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
        return mosaic_files(cfg, files, out)
    raise RuntimeError("no 3DEP coverage found for bbox in any configured dataset")


def mosaic_files(cfg: Config, files: list[Path], out: Path) -> Path:
    """Merge GeoTIFFs into one covering the city bbox plus terrain.dem_margin_deg, resampled
    (average) to terrain.mosaic_res_m when set, deflate-compressed, horizontal CRS only."""
    import rasterio
    from pyproj import Transformer
    from rasterio.enums import Resampling
    from rasterio.merge import merge

    tc = cfg.raw["terrain"]
    res = tc.get("mosaic_res_m")
    b = cfg.bbox
    margin = float(tc.get("dem_margin_deg", 0.01))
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


# WCS 2.0.1 (used for England's Environment Agency lidar composite DTM, 1 m, OGL v3). The
# server answers GetCoverage per chunk and throttles bursts, so chunks go one at a time
# with a pause and a long backoff on 429.


def wcs_chunks(
    bounds: tuple[float, float, float, float], chunk_m: float
) -> list[tuple[float, float]]:
    """Lower-left corners of the chunk_m squares (aligned to chunk_m) covering bounds."""
    x0, y0, x1, y1 = bounds
    xs = np.arange(np.floor(x0 / chunk_m) * chunk_m, x1, chunk_m)
    ys = np.arange(np.floor(y0 / chunk_m) * chunk_m, y1, chunk_m)
    return [(float(x), float(y)) for y in ys for x in xs]


def wcs_url(wcs: dict, corner: tuple[float, float]) -> str:
    ax = wcs.get("axes", ["E", "N"])
    chunk = float(wcs["chunk_m"])
    x, y = corner
    url = (
        f"{wcs['url']}?service=WCS&version=2.0.1&request=GetCoverage"
        f"&coverageId={wcs['coverage_id']}"
        f"&subset={ax[0]}({x:.0f},{x + chunk:.0f})&subset={ax[1]}({y:.0f},{y + chunk:.0f})"
        f"&format=image/tiff"
    )
    scale = float(wcs.get("scale_factor", 1.0))
    if scale != 1.0:
        url += f"&SCALEFACTOR={scale}"
    return url


def download_patient(url: str, dest: Path, user_agent: str, attempts: int = 8) -> Path:
    """Download a GeoTIFF, waiting out 429/5xx with doubling backoff (30 s .. 5 min). A
    body that is not a TIFF (an XML exception report, an HTML throttle page) counts as a
    failure too."""
    import time

    import requests

    if dest.exists():
        return dest
    dest.parent.mkdir(parents=True, exist_ok=True)
    wait = 30.0
    last = ""
    for _ in range(attempts):
        try:
            resp = requests.get(url, headers={"User-Agent": user_agent}, timeout=600)
        except requests.RequestException as exc:
            last = exc.__class__.__name__
            resp = None
        if (
            resp is not None
            and resp.status_code == 200
            and resp.content[:4] in (b"II*\0", b"MM\0*")
        ):
            tmp = dest.with_suffix(".part")
            tmp.write_bytes(resp.content)
            tmp.rename(dest)
            return dest
        if resp is not None:
            last = (
                f"HTTP {resp.status_code}: {resp.text[:120]!r}"
                if resp.status_code != 200
                else "not a TIFF"
            )
        print(f"  wcs: {last}; waiting {wait:.0f} s")
        time.sleep(wait)
        wait = min(wait * 2.0, 300.0)
    raise RuntimeError(f"WCS download failed for {url}: {last}")


def normalize_nodata(path: Path, nodata: float = -9999.0) -> Path:
    """Rewrite a GeoTIFF whose nodata is the float32 minimum (what ArcGIS WCS servers emit)
    with an ordinary nodata value, deflate-compressed. rasterio.merge 1.5 rejects the
    extreme value ("cannot safely be represented") and then writes an all-zero mosaic."""
    import rasterio

    with rasterio.open(path) as ds:
        if ds.nodata is None or ds.nodata > -1e30:
            return path
        data = ds.read()
        meta = ds.meta.copy()
    data[data == meta["nodata"]] = nodata
    data[~np.isfinite(data)] = nodata
    meta.update(nodata=nodata, compress="deflate")
    tmp = path.with_suffix(".norm")
    with rasterio.open(tmp, "w", **meta) as dst:
        dst.write(data)
    tmp.replace(path)
    return path


def fetch_wcs_and_mosaic(cfg: Config, wcs: dict) -> Path:
    import hashlib
    import json
    import time

    from pyproj import Transformer

    tc = cfg.raw["terrain"]
    res = tc.get("mosaic_res_m")
    b = cfg.bbox
    margin = float(tc.get("dem_margin_deg", 0.01))
    key = hashlib.sha1(json.dumps([wcs, res], sort_keys=True).encode()).hexdigest()[:8]
    out = cfg.path("build_dir") / f"dem_mosaic_{key}.tif"
    if out.exists():
        return out
    tf = Transformer.from_crs("EPSG:4326", f"EPSG:{int(wcs['epsg'])}", always_xy=True)
    xs, ys = tf.transform(
        [b.west - margin, b.east + margin, b.west - margin, b.east + margin],
        [b.south - margin, b.south - margin, b.north + margin, b.north + margin],
    )
    corners = wcs_chunks((min(xs), min(ys), max(xs), max(ys)), float(wcs["chunk_m"]))
    raw = (
        cfg.path("raw_dir")
        / "dem"
        / f"wcs_{hashlib.sha1(json.dumps(wcs, sort_keys=True).encode()).hexdigest()[:8]}"
    )
    print(f"DEM: WCS {wcs['coverage_id'][-40:]}: {len(corners)} chunks of {wcs['chunk_m']} m")
    files = []
    pause = float(wcs.get("pause_s", 4.0))
    for x, y in corners:
        dest = raw / f"{x:.0f}_{y:.0f}.tif"
        fresh = not dest.exists()
        download_patient(wcs_url(wcs, (x, y)), dest, cfg.raw["sources"]["user_agent"])
        files.append(normalize_nodata(dest))
        if fresh:
            time.sleep(pause)
    return mosaic_files(cfg, files, out)
