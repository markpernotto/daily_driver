def test_wcs_chunks_and_url():
    from pipeline.fetch_dem import wcs_chunks, wcs_url

    corners = wcs_chunks((478500.0, 231200.0, 489900.0, 244100.0), 4000.0)
    assert corners[0] == (476000.0, 228000.0)
    assert len(corners) == 4 * 5
    assert all(x % 4000 == 0 and y % 4000 == 0 for x, y in corners)
    wcs = {"url": "https://x/wcs", "coverage_id": "c", "chunk_m": 4000, "scale_factor": 0.5}
    url = wcs_url(wcs, (476000.0, 228000.0))
    assert "subset=E(476000,480000)" in url and "subset=N(228000,232000)" in url
    assert url.endswith("&SCALEFACTOR=0.5")


def test_normalize_nodata_rewrites_float32_min(tmp_path):
    import numpy as np
    import rasterio
    from rasterio.merge import merge
    from rasterio.transform import from_origin

    from pipeline.fetch_dem import normalize_nodata

    nd = float(np.finfo(np.float32).min)
    data = np.full((1, 10, 10), 50.0, dtype=np.float32)
    data[0, 0, 0] = nd
    p = tmp_path / "chunk.tif"
    meta = dict(
        driver="GTiff",
        dtype="float32",
        count=1,
        width=10,
        height=10,
        crs="EPSG:27700",
        transform=from_origin(476000.0, 232000.0, 2.0, 2.0),
        nodata=nd,
    )
    with rasterio.open(p, "w", **meta) as dst:
        dst.write(data)
    normalize_nodata(p)
    with rasterio.open(p) as ds:
        assert ds.nodata == -9999.0
        out = ds.read(1)
        assert out[0, 0] == -9999.0 and out[5, 5] == 50.0
        m, _ = merge([ds], nodata=ds.nodata)
    assert float(m.max()) == 50.0  # the merge no longer zeroes everything
