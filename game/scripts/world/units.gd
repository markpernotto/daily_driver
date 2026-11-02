class_name Units
extends RefCounted
## Distance text in the city's own units. Speeds are always mph in the HUD today; metric
## cities will want km/h here too.

const FT_PER_M := 3.28084
const MI_PER_M := 0.000621371


static func imperial(world: TileWorld) -> bool:
	return str(world.meta.get("city", {}).get("units", "metric")) == "imperial"


## "500 ft", "0.4 mi" / "120 m", "1.2 km".
static func distance(m: float, use_imperial: bool) -> String:
	if use_imperial:
		var ft := m * FT_PER_M
		if ft < 1000.0:
			return "%d ft" % int(roundf(ft / 50.0) * 50.0) if ft >= 100.0 else "%d ft" % int(roundf(ft / 10.0) * 10.0)
		return "%.1f mi" % (m * MI_PER_M)
	if m < 1000.0:
		return "%d m" % int(roundf(m / 10.0) * 10.0)
	return "%.1f km" % (m / 1000.0)


## Spoken form: "500 feet", "a quarter mile", "1.2 miles".
static func spoken(m: float, use_imperial: bool) -> String:
	if use_imperial:
		var ft := m * FT_PER_M
		if ft < 1000.0:
			return "%d feet" % int(roundf(ft / 50.0) * 50.0) if ft >= 100.0 else "%d feet" % int(roundf(ft / 10.0) * 10.0)
		var mi := m * MI_PER_M
		if absf(mi - 0.25) < 0.05:
			return "a quarter mile"
		if absf(mi - 0.5) < 0.07:
			return "half a mile"
		if absf(mi - 1.0) < 0.1:
			return "one mile"
		return "%.1f miles" % mi
	if m < 1000.0:
		return "%d meters" % int(roundf(m / 10.0) * 10.0)
	return "%.1f kilometers" % (m / 1000.0)
