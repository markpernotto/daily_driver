"""Fetch drivable ways, traffic-control nodes and turn restrictions from Overpass.

Raw JSON is cached in data/raw so a rebuild is offline after the first run.
"""

from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass, field
from pathlib import Path

import requests

from pipeline.config import BBox, Config
from pipeline.roads import Way


@dataclass
class Node:
    osm_id: int
    lat: float
    lon: float
    tags: dict[str, str] = field(default_factory=dict)


@dataclass
class Restriction:
    """A turn restriction relation: from way → via node → to way."""

    osm_id: int
    kind: str  # e.g. no_left_turn, only_straight_on
    from_way: int
    via_node: int
    to_way: int


@dataclass
class OsmData:
    nodes: dict[int, Node]
    ways: list[Way]
    restrictions: list[Restriction]

    def control_nodes(self, control_tags: list[str]) -> list[Node]:
        return [n for n in self.nodes.values() if n.tags.get("highway") in control_tags]


def build_query(cfg: Config, box: BBox | None = None) -> str:
    classes = "|".join(cfg.drivable_classes)
    controls = "|".join(cfg.control_node_tags)
    bbox = (box or cfg.bbox).as_overpass()
    return f"""
[out:json][timeout:180];
(
  way["highway"~"^({classes})$"]({bbox});
  node["highway"~"^({controls})$"]({bbox});
  relation["type"="restriction"]({bbox});
);
out body;
>;
out skel qt;
"""


def fetch_overpass(cfg: Config, force: bool = False) -> dict:
    return fetch_elements(cfg, lambda box: build_query(cfg, box), "overpass", force)


def fetch_elements(cfg: Config, build, cache_prefix: str, force: bool = False) -> dict:
    """Run `build(bbox)` against Overpass for the city bbox, cached by query hash under
    raw_dir. When every mirror fails on the whole box (dense cities such as Manhattan time
    the servers out) the box is split into quadrants, twice if need be, and the element
    lists merged by id."""
    query = build(cfg.bbox)
    raw_dir = cfg.path("raw_dir")
    raw_dir.mkdir(parents=True, exist_ok=True)
    key = hashlib.sha1(query.encode()).hexdigest()[:12]
    cache = raw_dir / f"{cache_prefix}_{key}.json"
    if cache.exists() and not force:
        return json.loads(cache.read_text())
    payload = _fetch_split(cfg, build, cfg.bbox, 0, 2)
    cache.write_text(json.dumps(payload))
    return payload


def _fetch_split(cfg: Config, build, box: BBox, depth: int, max_depth: int) -> dict:
    try:
        return overpass_post(cfg, build(box)).json()
    except RuntimeError:
        if depth >= max_depth:
            raise
        print(f"overpass: splitting {box.as_overpass()} into quadrants")
        elements: dict[tuple[str, int], dict] = {}
        for q in box.quadrants():
            for el in _fetch_split(cfg, build, q, depth + 1, max_depth).get("elements", []):
                elements[(el["type"], int(el["id"]))] = el
        return {"elements": list(elements.values())}


def overpass_post(
    cfg: Config, query: str, timeout: int = 600, rounds: int = 2
) -> requests.Response:
    """POST to the configured Overpass server, falling back through the mirrors on 5xx and
    trying the whole list again after a pause before giving up."""
    import time

    src = cfg.raw["sources"]
    headers = {"User-Agent": src["user_agent"]}
    urls = [src["overpass_url"], *src.get("overpass_fallback_urls", [])]
    last: Exception | None = None
    for attempt in range(rounds):
        if attempt:
            print("overpass: every mirror failed, waiting 30 s before another round")
            time.sleep(30.0)
        for url in urls:
            try:
                resp = requests.post(url, data={"data": query}, headers=headers, timeout=timeout)
                if resp.status_code >= 500:
                    print(f"overpass: {url} returned {resp.status_code}, trying the next mirror")
                    last = requests.HTTPError(f"{resp.status_code} from {url}", response=resp)
                    continue
                resp.raise_for_status()
                return resp
            except requests.RequestException as exc:  # timeouts, connection errors
                print(f"overpass: {url} failed ({exc.__class__.__name__}), trying the next mirror")
                last = exc
    raise RuntimeError(f"all Overpass servers failed: {last}")


def parse_overpass(
    payload: dict, drivable: list[str], overrides: dict | None = None, fills: list | None = None
) -> OsmData:
    """`overrides` replaces tags by way id; each `fills` rule ({match: {tag: value},
    fill: {tag: value}}) adds tags to every way whose tags match, only where the way has
    no value of its own (local knowledge for untagged ways, e.g. Bend's downtown
    one-ways have two lanes)."""
    overrides = overrides or {}
    fills = fills or []
    nodes: dict[int, Node] = {}
    ways: list[Way] = []
    restrictions: list[Restriction] = []
    for el in payload.get("elements", []):
        t = el.get("type")
        if t == "node":
            # Overpass emits a tagged node once from `out body` and again, tagless, from the
            # `>; out skel` recursion. Keep the union of tags.
            existing = nodes.get(el["id"])
            tags = dict(el.get("tags", {}))
            if existing is not None:
                tags = {**existing.tags, **tags}
            nodes[el["id"]] = Node(el["id"], el["lat"], el["lon"], tags)
        elif t == "way":
            tags = dict(el.get("tags", {}))
            for rule in fills:
                if all(tags.get(k) == str(v) for k, v in rule.get("match", {}).items()):
                    for k, v in rule.get("fill", {}).items():
                        tags.setdefault(k, str(v))
            tags.update(overrides.get(str(el["id"]), {}))
            hw = tags.get("highway")
            if hw in drivable and len(el.get("nodes", [])) >= 2:
                ways.append(Way(el["id"], hw, list(el["nodes"]), tags))
        elif t == "relation" and el.get("tags", {}).get("type") == "restriction":
            r = _parse_restriction(el)
            if r:
                restrictions.append(r)
    return OsmData(nodes, ways, restrictions)


def _parse_restriction(el: dict) -> Restriction | None:
    kind = el["tags"].get("restriction") or el["tags"].get("restriction:motorcar")
    if not kind:
        return None
    frm = via = to = None
    for m in el.get("members", []):
        if m["role"] == "from" and m["type"] == "way":
            frm = m["ref"]
        elif m["role"] == "via" and m["type"] == "node":
            via = m["ref"]
        elif m["role"] == "to" and m["type"] == "way":
            to = m["ref"]
    if frm is None or via is None or to is None:
        return None  # via-way restrictions are rare in Bend; skip in v1
    return Restriction(el["id"], kind, frm, via, to)


def load_or_fetch(cfg: Config, force: bool = False) -> OsmData:
    payload = fetch_overpass(cfg, force=force)
    ov = cfg.raw.get("overrides", {})
    return parse_overpass(payload, cfg.drivable_classes, ov.get("ways"), ov.get("fills"))


def save_build_json(data: OsmData, path: Path) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(
        json.dumps(
            {
                "nodes": {k: [v.lat, v.lon, v.tags] for k, v in data.nodes.items()},
                "ways": [[w.osm_id, w.highway, w.node_ids, w.tags] for w in data.ways],
                "restrictions": [vars(r) for r in data.restrictions],
            }
        )
    )
