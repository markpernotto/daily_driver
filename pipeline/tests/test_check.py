from pipeline.check import clearances


def test_clearances_reports_headroom():
    graph = {
        "edges": [
            {
                "name": "Overpass",
                "highway": "primary",
                "bridge": True,
                "nodes": [1, 2],
                "points": [[0.0, 10.0, -20.0], [0.0, 10.0, 20.0]],
            },
            {
                "name": "Under",
                "highway": "trunk",
                "bridge": False,
                "nodes": [3, 4],
                "points": [[-50.0, 3.0, 0.0], [50.0, 3.0, 0.0]],
            },
            {
                "name": "Approach",
                "highway": "primary",
                "bridge": False,
                "nodes": [2, 5],
                "points": [[0.0, 10.0, 20.0], [0.0, 10.0, 60.0]],
            },
        ]
    }
    rows = clearances(graph, 1.0)
    assert len(rows) == 1
    headroom, bridge, road, x, z = rows[0]
    assert headroom == 6.0 and bridge == "Overpass" and road == "Under" and (x, z) == (0.0, 0.0)
