#!/usr/bin/env bash
# Puts the files that build.py made where the app downloads them: the GitHub
# release "trail-maps". The catalog goes last, so it never names a missing file.
set -euo pipefail
cd "$(dirname "$0")/../../out/trails/release"
repo=ensignenterprises/enzign-runner tag=trail-maps
[ -f catalog.json ] || { echo "Run tools/trails/build.py first." >&2; exit 1; }
gh release view "$tag" --repo "$repo" >/dev/null 2>&1 || gh release create "$tag" --repo "$repo" --latest=false \
  --title "Trail maps" --notes "Trails and maps that the app downloads. Made by tools/trails from OpenStreetMap data, © OpenStreetMap contributors, under the Open Database License (https://www.openstreetmap.org/copyright). Heights: USGS 3DEP and others, through Terrain Tiles."
there="$(gh release view "$tag" --repo "$repo" --json assets --jq '.assets[].name')"
# Only what the catalog names, and not what is there already.
python3 -c 'import json; [print(r[k]["name"]) for r in json.load(open("catalog.json"))["regions"] for k in ("trails", "map")]' |
  while read -r file; do
    if grep -qxF "$file" <<<"$there"; then continue; fi
    [ -f "$file" ] || { echo "$file is in the catalog, but not here." >&2; exit 1; }
    echo "Uploading $file"
    gh release upload "$tag" "$file" --repo "$repo" </dev/null
  done
gh release upload "$tag" catalog.json --repo "$repo" --clobber
echo "Published."
