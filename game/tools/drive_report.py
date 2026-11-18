#!/usr/bin/env python3
"""Sum up a drive from its session record (user://sessions/<stamp>_<city>.jsonl, or the copies
quest.sh sessions pulls to game/export/quest_sessions/).

    python3 game/tools/drive_report.py <file.jsonl | directory> [--all]

With a directory, the newest file is read (--all: every file). Prints, per drive: the
frame rate minute by minute with stalls, traffic (cars and the preset), where the main
thread's time went, ride roughness; the moments traffic was changed or thinned; the
bumpiest roads from jolt events; infractions and praise by rule and by road. Reads the
older `xr_fps` events as well as `perf`.
"""
import collections
import json
import pathlib
import sys


def load(path):
    out = []
    with open(path) as f:
        for line in f:
            line = line.strip()
            if line:
                try:
                    out.append(json.loads(line))
                except json.JSONDecodeError:
                    pass
    return out


def minute_table(events):
    rows = [e for e in events if e.get("type") in ("perf", "xr_fps")]
    if not rows:
        print("  no perf samples")
        return
    t0 = rows[0]["t"]
    buckets = collections.OrderedDict()
    for e in rows:
        m = int((e["t"] - t0) // 60)
        buckets.setdefault(m, []).append(e)
    print("  min   fps  low  stalls longest   cars traffic_ms process physics  ride_rms  traffic preset")
    for m, es in buckets.items():
        fps = [e["fps"] for e in es]
        stalls = sum(e.get("stalls", 0) for e in es)
        longest = max(e.get("longest_stall_ms", 0) for e in es)
        cars = [e["traffic_cars"] for e in es if "traffic_cars" in e]
        tms = [e["traffic_ms"] for e in es if "traffic_ms" in e]
        pms = [e["process_ms"] for e in es if "process_ms" in e]
        phms = [e["physics_ms"] for e in es if "physics_ms" in e]
        ride = [e["ride_rms"] for e in es if "ride_rms" in e]
        preset = es[-1].get("traffic", "")
        avg = lambda v: (sum(v) / len(v)) if v else None
        fmt = lambda v, w=6, d=1: (("%" + str(w) + "." + str(d) + "f") % v) if v is not None else " " * (w - 1) + "-"
        print("  %3d %s %s %6d %7d %s %s %s %s %s  %s" % (
            m, fmt(avg(fps), 5), fmt(min(fps), 5), stalls, longest, fmt(avg(cars), 6, 0), fmt(avg(tms), 10, 2),
            fmt(avg(pms), 7), fmt(avg(phms), 7), fmt(avg(ride), 9, 2), preset))


def changes(events):
    last = None
    out = []
    for e in events:
        if e.get("type") in ("perf", "xr_fps"):
            tr = e.get("traffic", "")
            if tr != last and last is not None:
                out.append((e["t"], "traffic set to: " + tr))
            last = tr
        elif e.get("type") == "traffic_thinned":
            out.append((e["t"], "traffic thinned to %d cars (frame rate guard)" % e.get("cars", 0)))
    return out


def jolts(events):
    by_road = collections.defaultdict(list)
    for e in events:
        if e.get("type") == "jolt":
            by_road[e.get("road") or "(off road)"].append(e)
    rows = sorted(by_road.items(), key=lambda kv: -len(kv[1]))
    if not rows:
        print("  no jolt events (older record, or a smooth drive)")
        return
    print("  jolts  worst m/s^2  at mph  road  (example position)")
    for road, es in rows[:12]:
        worst = max(es, key=lambda e: abs(e["accel_mps2"]))
        print("  %5d  %11.1f  %6d  %s  %s" % (len(es), abs(worst["accel_mps2"]), worst.get("speed_mph", 0), road, worst.get("position")))
    hits = [e for e in events if e.get("type") == "hit"]
    if hits:
        print("  things the car body hit (what, mph, road, position):")
        for e in hits[:20]:
            print("    %-12s %4d  %s  %s" % (e.get("what"), e.get("speed_mph", 0), e.get("road", ""), e.get("position")))
    worst_spots = sorted((e for e in events if e.get("type") == "perf" and e.get("ride_max", 0) >= 6.0), key=lambda e: -e["ride_max"])[:8]
    if worst_spots:
        print("  worst 10 s windows (ride_max m/s^2, road, position):")
        for e in worst_spots:
            print("    %5.1f  %s  %s" % (e["ride_max"], e.get("ride_max_road", ""), e.get("ride_max_position")))


def rules(events):
    inf = [e for e in events if e.get("type") == "infraction"]
    pr = [e for e in events if e.get("type") == "praise"]
    print("  %d infractions, %d praise" % (len(inf), len(pr)))
    by_rule = collections.Counter(e.get("rule") for e in inf)
    for rule, n in by_rule.most_common():
        roads = collections.Counter(e.get("road", "") for e in inf if e.get("rule") == rule)
        print("    %-20s %3d   %s" % (rule, n, ", ".join("%s (%d)" % kv for kv in roads.most_common(3))))


def report(path):
    events = load(path)
    if not events:
        print("%s: empty" % path)
        return
    start = events[0]
    duration = events[-1]["t"] - events[0]["t"]
    print("=" * 100)
    print("%s\n  city %s, vehicle %s, %s UTC, %.0f min of record, %d events" % (
        path, start.get("city"), start.get("vehicle"), start.get("utc"), duration / 60.0, len(events)))
    print("\nFrame rate and load by minute")
    minute_table(events)
    ch = changes(events)
    if ch:
        print("\nChanges")
        for t, text in ch:
            print("  t=%6.0f s  %s" % (t - events[0]["t"], text))
    print("\nBumps")
    jolts(events)
    br = [e for e in events if e.get("type") == "perf" and "brake_max" in e]
    if br:
        print("\nBraking (brake pedal as read, 1.00 = fully pressed; deceleration in g)")
        top = max(e["brake_max"] for e in br)
        dec = max(e.get("decel_max_g", 0) for e in br)
        print("  hardest press %.2f, hardest stop %.2f g (full pedal on the sedan is about 1 g)" % (top, dec))
        if top < 0.9:
            print("  the pedal never read fully pressed: check the brake calibration")
    print("\nRules")
    rules(events)


def main(argv):
    if len(argv) < 2:
        print(__doc__)
        return 1
    target = pathlib.Path(argv[1])
    if target.is_dir():
        files = sorted(target.glob("*.jsonl"), key=lambda p: p.stat().st_mtime)
        if not files:
            print("no .jsonl files in %s" % target)
            return 1
        files = files if "--all" in argv else files[-1:]
    else:
        files = [target]
    for f in files:
        report(f)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
