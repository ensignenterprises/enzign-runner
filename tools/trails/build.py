#!/usr/bin/env python3
"""Makes the trail list and map of one state for the app to download.

    tools/trails/build.py north-america/us/new-hampshire

The name is the state's path on download.geofabrik.de. Needs Docker, and puts
the files in out/trails/release for publish.sh.
"""
import argparse
import datetime
import gzip
import json
import os
import pathlib
import subprocess
import sys
import urllib.error
import urllib.request

import hikes
import trails

ROOT = pathlib.Path(__file__).resolve().parents[2]
WORK = ROOT / "out" / "trails"
IMAGE = "enzign-trails"
RELEASE = "https://github.com/ensignenterprises/enzign-runner/releases/download/trail-maps"
ELEVATION = "https://elevation-tiles-prod.s3.amazonaws.com/skadi"
WORLD = "https://build.protomaps.com"
# Deeper zooms double the size without adding paths.
MAX_ZOOM = 15
VERSION = 1


def ask(url, method="GET"):
    # Some hosts turn away Python's own name.
    return urllib.request.urlopen(urllib.request.Request(url, method=method, headers={"User-Agent": "trail-map-builder"}), timeout=120)


def fetch(url, file):
    """Downloads once. A file is only there when it is complete."""
    if not file.exists():
        file.parent.mkdir(parents=True, exist_ok=True)
        part = file.with_suffix(file.suffix + ".part")
        with ask(url) as response, open(part, "wb") as out:
            while chunk := response.read(1 << 20):
                out.write(chunk)
        part.rename(file)
    return file


def run(*command, folder):
    subprocess.run(["docker", "run", "--rm", "-u", f"{os.getuid()}:{os.getgid()}", "-v", f"{folder}:/d", IMAGE, *command],
                   check=True, stdout=subprocess.DEVNULL)


def outline(text):
    """The rings of a .poly file, without holes."""
    rings, ring = [], None
    for line in text.splitlines()[1:]:
        parts = line.split()
        if len(parts) == 2 and ring is not None:
            ring.append((float(parts[0]), float(parts[1])))
        elif parts == ["END"]:
            if ring:
                rings.append(ring)
            ring = None
        elif parts:
            ring = None if parts[0].startswith("!") else []
    return rings


def newest_world():
    for days in range(8):
        date = (datetime.date.today() - datetime.timedelta(days=days)).strftime("%Y%m%d")
        url = f"{WORLD}/{date}.pmtiles"
        try:
            ask(url, "HEAD").close()
            return url
        except urllib.error.HTTPError:
            continue
    sys.exit("No world map from the last week.")


def heights():
    def read(south, west):
        name = f"{'N' if south >= 0 else 'S'}{abs(south):02}{'E' if west >= 0 else 'W'}{abs(west):03}"
        try:
            return gzip.decompress(fetch(f"{ELEVATION}/{name[:3]}/{name}.hgt.gz", WORK / "elevation" / f"{name}.hgt.gz").read_bytes())
        except urllib.error.HTTPError as error:
            if error.code in (403, 404):
                return None
            raise
    return trails.Heights(read)


def read_lines(file):
    with open(file, encoding="utf8") as lines:
        yield from lines


def published():
    """The catalog that apps use now, so that other states stay in it."""
    try:
        with ask(f"{RELEASE}/catalog.json") as response:
            return json.load(response)["regions"]
    except urllib.error.HTTPError as error:
        if error.code == 404:
            return []
        raise


def main():
    options = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    options.add_argument("state", help="such as north-america/us/new-hampshire")
    options.add_argument("--no-map", action="store_true", help="only the list, to look at its quality")
    options = options.parse_args()
    path = options.state.strip("/")
    region = path.split("/", 1)[1] if "/" in path else path
    slug, today = region.replace("/", "-"), datetime.date.today().strftime("%Y%m%d")
    name = " ".join(word if word in ("of", "and") else word.capitalize() for word in region.split("/")[-1].split("-"))
    work, release = WORK / slug / today, WORK / "release"
    work.mkdir(parents=True, exist_ok=True)
    release.mkdir(parents=True, exist_ok=True)

    subprocess.run(["docker", "build", "-q", "-t", IMAGE, str(pathlib.Path(__file__).parent)], check=True, stdout=subprocess.DEVNULL)
    print(f"Downloading {name}")
    fetch(f"https://download.geofabrik.de/{path}-latest.osm.pbf", work / "state.osm.pbf")
    rings = outline(fetch(f"https://download.geofabrik.de/{path}.poly", work / "state.poly").read_text())

    print("Reading OpenStreetMap")
    run("osmium", "tags-filter", "--overwrite", "-o", "/d/paths.osm.pbf", "/d/state.osm.pbf",
        "w/highway=" + ",".join(sorted(trails.WALKABLE)), "r/route=hiking,foot,walking", folder=work)
    run("osmium", "tags-filter", "--overwrite", "-o", "/d/areas.osm.pbf", "/d/state.osm.pbf",
        "wr/leisure=park,nature_reserve", "wr/boundary=protected_area,national_park", "wr/landuse=recreation_ground",
        "n/place=city,town,village", folder=work)
    run("osmium", "add-locations-to-ways", "--overwrite", "-o", "/d/paths.opl", "/d/paths.osm.pbf", folder=work)
    run("osmium", "add-locations-to-ways", "-n", "--overwrite", "-o", "/d/areas.opl", "/d/areas.osm.pbf", folder=work)
    ways, relations = trails.read_opl(read_lines(work / "paths.opl"))
    areas = trails.Areas(*trails.read_opl(read_lines(work / "areas.opl")), trails.read_towns(read_lines(work / "areas.opl")))

    print("Measuring trails")
    ground = heights()
    network = trails.network(ways)
    found = trails.found_trails(ways, relations, network)
    # One elevation file after the other, because few fit in memory.
    found.sort(key=lambda trail: (int(trail[3][0][1]), int(trail[3][0][0]), trail[0]))
    entries = [entry for entry in (trails.described(trail, ground, areas) for trail in found) if entry]
    added, problems = hikes.entries(ROOT / "trails" / region, network, ground, areas)
    for problem in problems:
        print(f"Left out: {problem}", file=sys.stderr)
    entries = added + entries
    text = json.dumps({"version": VERSION, "region": region, "name": name, "trails": entries},
                      separators=(",", ":"), ensure_ascii=False)
    list_file = release / f"{slug}-{today}.trails.json.gz"
    list_file.write_bytes(gzip.compress(text.encode(), 9, mtime=0))
    print(f"{len(entries)} trails ({len(added)} added by people), {list_file.stat().st_size / 1e6:.1f} MB")
    if options.no_map:
        return 1 if problems else 0

    print("Cutting the map")
    shape = {"type": "MultiPolygon", "coordinates": [[ring] for ring in rings]}
    (work / "state.geojson").write_text(json.dumps({"type": "Feature", "properties": {}, "geometry": shape}))
    run("pmtiles", "extract", newest_world(), "/d/map.pmtiles", "--region=/d/state.geojson", f"--maxzoom={MAX_ZOOM}", folder=work)
    map_file = release / f"{slug}-{today}.pmtiles"
    (work / "map.pmtiles").replace(map_file)
    if map_file.stat().st_size >= 2 << 30:
        sys.exit("The map is over GitHub's 2 GiB limit. Split the state.")
    print(f"Map: {map_file.stat().st_size / 1e6:.0f} MB")

    entry = {
        "id": region, "name": name, "count": len(entries),
        "trails": {"name": list_file.name, "bytes": list_file.stat().st_size},
        "map": {"name": map_file.name, "bytes": map_file.stat().st_size},
        # About a kilometer, enough to tell which state someone is in.
        "outline": [trails.packed(trails.simplified(ring, 1000)) for ring in rings],
    }
    catalog = release / "catalog.json"
    known = json.loads(catalog.read_text())["regions"] if catalog.exists() else published()
    regions = sorted([one for one in known if one["id"] != region] + [entry], key=lambda one: one["name"])
    catalog.write_text(json.dumps({"version": VERSION, "regions": regions}, separators=(",", ":"), ensure_ascii=False))
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
