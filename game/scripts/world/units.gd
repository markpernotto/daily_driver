class_name Units
extends RefCounted
## Distance text in the city's own units: "metric" (m, km), "imperial" (ft, mi) or "uk"
## (yards, mi). Speeds are mph for imperial and uk; metric cities will want km/h here too.

const FT_PER_M := 3.28084
const YD_PER_M := 1.09361
const MI_PER_M := 0.000621371


## The city's units string from tiles.json ("metric" when missing).
static func mode(world: TileWorld) -> String:
	return str(world.meta.get("city", {}).get("units", "metric"))


## True for the units that quote speeds in mph.
static func imperial(world: TileWorld) -> bool:
	var m := mode(world)
	return m == "imperial" or m == "uk"


## "500 ft", "0.4 mi" / "300 yards", "0.4 mi" / "120 m", "1.2 km".
static func distance(m: float, units: String) -> String:
	if units == "imperial":
		var ft := m * FT_PER_M
		if ft < 1000.0:
			return "%d ft" % int(roundf(ft / 50.0) * 50.0) if ft >= 100.0 else "%d ft" % int(roundf(ft / 10.0) * 10.0)
		return "%.1f mi" % (m * MI_PER_M)
	if units == "uk":
		var yd := m * YD_PER_M
		if yd < 800.0:
			return "%d yards" % int(roundf(yd / 50.0) * 50.0) if yd >= 100.0 else "%d yards" % int(roundf(yd / 10.0) * 10.0)
		return "%.1f mi" % (m * MI_PER_M)
	if m < 1000.0:
		return "%d m" % int(roundf(m / 10.0) * 10.0)
	return "%.1f km" % (m / 1000.0)


## Spoken form: "500 feet", "300 yards", "a quarter mile", "1.2 miles".
static func spoken(m: float, units: String) -> String:
	if units == "imperial" or units == "uk":
		var short := m * (FT_PER_M if units == "imperial" else YD_PER_M)
		var word := "feet" if units == "imperial" else "yards"
		var limit := 1000.0 if units == "imperial" else 800.0
		if short < limit:
			return "%d %s" % [int(roundf(short / 50.0) * 50.0), word] if short >= 100.0 else "%d %s" % [int(roundf(short / 10.0) * 10.0), word]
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
