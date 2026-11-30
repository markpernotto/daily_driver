#!/bin/zsh
# Build the files people download from a GitHub Release.
#
#   game/tools/release.sh <version> <city> [city ...]      e.g. release.sh 0.1.0 bend manhattan
#
# Writes game/export/release/<version>/:
#   DailyDriver-<version>-mac.zip           the Mac app with the named cities
#   DailyDriver-<version>-quest-<city>.apk  one headset app per city (a headset build holds one)
#   SHA256SUMS.txt, CREDITS.txt
# The version goes into export_presets.cfg (commit that change). Headset apps are signed with
# the release key in ~/Library/Application Support/Godot/keystores/, made on the first run.
# Keep a copy of that key: an update signed with any other key will not install over the
# old app.
set -e
HERE=${0:A:h}
GAME=${HERE:h}
ROOT=${GAME:h}
GODOT=${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}
JAVA_HOME=${JAVA_HOME:-/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home}
PRESETS=$GAME/export_presets.cfg
TILES=$GAME/world/tiles
KEYDIR="$HOME/Library/Application Support/Godot/keystores"
KEYSTORE="$KEYDIR/dailydriver-release.keystore"
KEYPASS_FILE="$KEYDIR/dailydriver-release.pass"
KEYALIAS=dailydriver

version=$1; shift || true
cities=("$@")
if [[ -z $version || ${#cities} -eq 0 || ! $version =~ '^[0-9]+\.[0-9]+\.[0-9]+$' ]]; then
  echo "usage: game/tools/release.sh <version like 0.1.0> <city> [city ...]" >&2
  echo "cities with tiles: $(ls $TILES | tr '\n' ' ')" >&2
  exit 1
fi
for c in $cities; do
  [[ -f $TILES/$c/tiles.json ]] || { echo "no tiles for '$c' (uv run pipeline --city $c build)" >&2; exit 1; }
done
OUT=$GAME/export/release/$version
mkdir -p "$OUT"

# Release key, once.
if [[ ! -f $KEYSTORE ]]; then
  echo "making the release signing key (once): $KEYSTORE"
  mkdir -p "$KEYDIR"
  openssl rand -base64 24 | tr -d '/+=' > "$KEYPASS_FILE"
  chmod 600 "$KEYPASS_FILE"
  "$JAVA_HOME/bin/keytool" -genkeypair -keystore "$KEYSTORE" -alias $KEYALIAS -keyalg RSA \
    -keysize 4096 -validity 10000 -storepass "$(cat $KEYPASS_FILE)" -keypass "$(cat $KEYPASS_FILE)" \
    -dname "CN=Daily Driver, O=Facet Build LLC" >/dev/null
  chmod 600 "$KEYSTORE"
  echo "  back up both files in $KEYDIR somewhere safe."
fi
export GODOT_ANDROID_KEYSTORE_RELEASE_PATH=$KEYSTORE
export GODOT_ANDROID_KEYSTORE_RELEASE_USER=$KEYALIAS
export GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD=$(cat "$KEYPASS_FILE")

# Version into the presets (kept: it is part of the release). Android needs a rising
# integer: 0.1.0 -> 100, 1.2.3 -> 10203.
parts=(${(s:.:)version})
code=$(( parts[1] * 10000 + parts[2] * 100 + parts[3] ))
sed -i '' -e "s/^version\/code=.*/version\/code=$code/" -e "s/^version\/name=.*/version\/name=\"$version\"/" \
  -e "s/^application\/short_version=.*/application\/short_version=\"$version\"/" \
  -e "s/^application\/version=.*/application\/version=\"$version\"/" "$PRESETS"

# Each export swaps in its own exclude filter (every city not wanted); the preset file is
# put back afterwards with only the version change.
cp "$PRESETS" "$PRESETS.bak"
trap 'mv -f "$PRESETS.bak" "$PRESETS"' EXIT
exclude_all_but() {  # preset index, cities to keep...
  local idx=$1; shift
  local keep=("$@") others=() id
  for d in "$TILES"/*/; do
    id=${${d%/}:t}
    (( ${keep[(Ie)$id]} )) || others+=("world/tiles/$id/*")
  done
  awk -v sect="[preset.$idx]" -v f="${(j:, :)others}" '
    $0 == sect { inside = 1 } /^\[preset\.[0-9]+\]$/ && $0 != sect { inside = 0 }
    inside && /^exclude_filter=/ { print "exclude_filter=\"" f "\""; next } { print }' \
    "$PRESETS.bak" > "$PRESETS"
}

echo "== Mac app: ${(j:, :)cities}"
exclude_all_but 1 $cities
rm -rf "$GAME/export/DailyDriver.app"
"$GODOT" --headless --path "$GAME" --export-release macOS export/DailyDriver.app 2>&1 | grep -E "ERROR|DONE|error" | tail -5
( cd "$GAME/export" && rm -f "$OUT/DailyDriver-$version-mac.zip" && ditto -c -k --keepParent DailyDriver.app "$OUT/DailyDriver-$version-mac.zip" )

for c in $cities; do
  echo "== Quest app: $c"
  exclude_all_but 0 $c
  "$GODOT" --headless --path "$GAME" --export-release Quest "$OUT/DailyDriver-$version-quest-$c.apk" 2>&1 | grep -E "ERROR|DONE|error" | tail -5
done

mv -f "$PRESETS.bak" "$PRESETS"; trap - EXIT

# Credits travel with the files (ODbL asks for the credit wherever the data goes).
{
  echo "Daily Driver $version  (Facet Build, LLC; code MIT, see LICENSE in the repository)"
  echo
  for c in $cities; do
    python3 -c "import json,sys; m=json.load(open(sys.argv[1])); print(m['city']['name'] + ': map data ' + m['attribution'])" "$TILES/$c/tiles.json"
  done
  echo
  echo "Map data is available under the Open Database License: https://www.openstreetmap.org/copyright"
  echo "The map files inside these builds are a derived database under the same licence; the"
  echo "pipeline in the repository rebuilds them from OpenStreetMap."
  echo "Built with Godot Engine (MIT, https://godotengine.org/license) and the Godot OpenXR"
  echo "Vendors plugin (Apache 2.0)."
} > "$OUT/CREDITS.txt"
( cd "$OUT" && shasum -a 256 *.zip *.apk > SHA256SUMS.txt )
echo
ls -lh "$OUT"
