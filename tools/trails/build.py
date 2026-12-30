#!/usr/bin/env python3
"""Makes the trail list and map of one state for the app to download.

    tools/trails/build.py north-america/us/new-hampshire

The name is the state's path on download.geofabrik.de. Needs Docker, and puts
the files in out/trails/release for publish.py.
"""
import argparse
import datetime
import gzip
import hashlib
import http.client
import json
import os
import pathlib
import socket
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

import hikes
import trails

ROOT = pathlib.Path(__file__).resolve().parents[2]
WORK = ROOT / "out" / "trails"
IMAGE = "enzign-trails"
ELEVATION = "https://elevation-tiles-prod.s3.amazonaws.com/skadi"
WORLD = "https://build.protomaps.com"
STATES = "https://download.geofabrik.de"
# What the last publishing was made from. `publish.py --copies` puts it there.
COPIES = "https://github.com/ensignenterprises/enzign-runner/releases/download/trail-sources"
# Deeper zooms double the size without adding paths.
MAX_ZOOM = 15
VERSION = 1
# Seconds between tries. Free hosts turn people away for a while when they are
# busy, and that stopped the publishing of every state.
WAITS = (5, 20, 60, 120, 240)


def ask(url, method="GET", timeout=120):
    # Some hosts turn away Python's own name.
    return urllib.request.urlopen(urllib.request.Request(url, method=method, headers={"User-Agent": "trail-map-builder"}), timeout=timeout)


def addresses(url):
    """What each address of a host says. Python tells only about the last one,
    and "Network is unreachable" there just means that this computer has no IPv6."""
    parts = urllib.parse.urlsplit(url)
    try:
        found = socket.getaddrinfo(parts.hostname, parts.port or 443, type=socket.SOCK_STREAM)
    except OSError as error:
        return f"{parts.hostname}: {error}"
    said = []
    for family, kind, _, _, address in found:
        with socket.socket(family, kind) as one:
            one.settimeout(3)
            try:
                one.connect(address)
                said.append(f"{address[0]}: answers")
            except OSError as error:
                said.append(f"{address[0]}: {error}")
    return ", ".join(said)


def is_no(error):
    """Whether a host answered that it won't, so asking again is no use."""
    return isinstance(error, urllib.error.HTTPError) and error.code != 429 and error.code < 500


def patiently(work, url, waits=WAITS):
    """Does `work` again when the host is away or busy, but not when it says no."""
    for wait in (*waits, None):
        try:
            return work()
        except (OSError, http.client.HTTPException) as error:
            if is_no(error) or wait is None:
                raise
            reason = error if isinstance(error, urllib.error.HTTPError) else f"{error} ({addresses(url)})"
            print(f"{url}: {reason}. Trying again in {wait} s", file=sys.stderr, flush=True)
            time.sleep(wait)


def fetch(url, file, waits=WAITS, timeout=120):
    """Downloads once. A file is only there when it is complete."""
    def download():
        with ask(url, timeout=timeout) as response, open(part, "wb") as out:
            while chunk := response.read(1 << 20):
                out.write(chunk)
            size = response.headers.get("Content-Length")
            if size and out.tell() != int(size):
                raise http.client.IncompleteRead(b"", int(size) - out.tell())
    if not file.exists():
        file.parent.mkdir(parents=True, exist_ok=True)
        part = file.with_suffix(file.suffix + ".part")
        patiently(download, url, waits)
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
            patiently(lambda: ask(url, "HEAD"), url).close()
            return url
        except urllib.error.HTTPError as error:
            if error.code not in (403, 404):
                raise
    sys.exit("No world map from the last week.")


def cut_map(world, work):
    def cut():
        try:
            run("pmtiles", "extract", world, "/d/map.pmtiles", "--region=/d/state.geojson", f"--maxzoom={MAX_ZOOM}", folder=work)
        except subprocess.CalledProcessError as error:
            # Says so itself when the map is gone, and then waiting is no use.
            ask(world, "HEAD").close()
            raise OSError(f"pmtiles stopped with {error.returncode}") from None
    patiently(cut, world)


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


def source(path, end, file):
    """Downloads one of the files of a state. Its host turns some computers away
    for longer than it makes sense to wait, and then a copy will do: a hike goes
    along the paths of last week just as well."""
    away = None
    # Both files from the same place, and only one wait for a host that is away.
    if not any(file.parent.glob("*.copied")):
        try:
            return fetch(f"{STATES}/{path}{end}", file, WAITS[:2], timeout=30)
        # Not every OSError: a full disk is no reason to take older paths.
        except (urllib.error.URLError, http.client.HTTPException, ConnectionError, TimeoutError) as error:
            if is_no(error):
                raise
            away = error
    name = f"{slug(path)}{file.name.removeprefix('state')}"
    # The second is there when the last publishing stopped while it changed the names.
    for copy in (name, f"next-{name}"):
        try:
            fetch(f"{COPIES}/{copy}", file)
        except urllib.error.HTTPError as error:
            if not is_no(error):
                raise
            continue
        copied(file).touch()
        print(f"{STATES} is away, so this uses the copy {copy}", file=sys.stderr, flush=True)
        return file
    # A new state has none yet.
    raise away or FileNotFoundError(f"There is no copy of {name}")


def copied(file):
    """Marks a file as a copy, which must not replace the copy it came from."""
    return file.with_name(f"{file.name}.copied")


def slug(path):
    """us-montana for north-america/us/montana"""
    return path.split("/", 1)[-1].replace("/", "-")


def state_file(path, work):
    """Downloads a state. `work` is where its files go."""
    work.mkdir(parents=True, exist_ok=True)
    subprocess.run(["docker", "build", "-q", "-t", IMAGE, str(pathlib.Path(__file__).parent)], check=True, stdout=subprocess.DEVNULL)
    return source(path, "-latest.osm.pbf", work / "state.osm.pbf")


def pick(work, name, *filters, points=False):
    """Puts a part of a downloaded state into <name>.opl, with the places of its
    ways. Under another name at first, so that two runs don't get in each other's way."""
    own = f"{name}-{os.getpid()}"
    run("osmium", "tags-filter", "--overwrite", "-o", f"/d/{own}.osm.pbf", "/d/state.osm.pbf", *filters, folder=work)
    run("osmium", "add-locations-to-ways", *(["-n"] if points else []), "--overwrite", "-o", f"/d/{own}.opl", f"/d/{own}.osm.pbf", folder=work)
    (work / f"{own}.osm.pbf").unlink()
    (work / f"{own}.opl").replace(work / f"{name}.opl")


def pick_ways(work):
    """The ways and routes that people can walk along."""
    pick(work, "paths", "w/highway=" + ",".join(sorted(trails.WALKABLE | trails.ROADS)), "r/route=hiking,foot,walking")


def pick_areas(work):
    """The parks and towns."""
    pick(work, "areas", "wr/leisure=park,nature_reserve", "wr/boundary=protected_area,national_park", "wr/landuse=recreation_ground",
         "n/place=city,town,village", points=True)


def read_areas(work):
    return trails.Areas(*trails.read_opl(read_lines(work / "areas.opl")), trails.read_towns(read_lines(work / "areas.opl")))


def read_lines(file):
    with open(file, encoding="utf8") as lines:
        yield from lines


def main():
    options = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    options.add_argument("state", help="such as north-america/us/new-hampshire")
    options.add_argument("--no-map", action="store_true", help="only the list, to look at its quality")
    options = options.parse_args()
    path = options.state.strip("/")
    region = path.split("/", 1)[1] if "/" in path else path
    now = datetime.datetime.now(datetime.UTC)
    # Later names sort after earlier ones, also on the same day.
    short, today, version = slug(path), now.strftime("%Y%m%d"), now.strftime("%Y%m%d%H%M%S")
    name = " ".join(word if word in ("of", "and") else word.capitalize() for word in region.split("/")[-1].split("-"))
    work, release = WORK / short / today, WORK / "release"
    release.mkdir(parents=True, exist_ok=True)

    print(f"Downloading {name}", flush=True)
    state_file(path, work)
    rings = outline(source(path, ".poly", work / "state.poly").read_text())

    print("Reading OpenStreetMap")
    pick_ways(work)
    pick_areas(work)
    (ways, relations), areas = trails.read_opl(read_lines(work / "paths.opl")), read_areas(work)

    print("Measuring trails", flush=True)
    ground = heights()
    paths, links = trails.network(ways), trails.network(ways, roads=True)
    found = trails.found_trails(ways, relations, links)
    # One elevation file after the other, because few fit in memory.
    found.sort(key=lambda trail: (int(trail[3][0][1]), int(trail[3][0][0]), trail[0]))
    entries = [entry for entry in (trails.described(trail, ground, areas) for trail in found) if entry]
    added, problems, replaced = hikes.entries(ROOT / "trails" / region, region, paths, links, ground, areas, found, trails.scales(ways))
    for problem in problems:
        print(f"Left out: {problem}", file=sys.stderr)
    entries = added + [entry for entry in entries if entry["id"] not in replaced]
    text = json.dumps({"version": VERSION, "region": region, "name": name, "trails": entries},
                      separators=(",", ":"), ensure_ascii=False)
    packed = gzip.compress(text.encode(), 9, mtime=0)
    list_file = release / f"{short}-{version}-{hashlib.sha256(packed).hexdigest()[:8]}.trails.json.gz"
    list_file.write_bytes(packed)
    print(f"{len(entries)} trails ({len(added)} added by people), {list_file.stat().st_size / 1e6:.1f} MB")
    if options.no_map:
        return 1 if problems else 0

    print("Cutting the map")
    shape = {"type": "MultiPolygon", "coordinates": [[ring] for ring in rings]}
    (work / "state.geojson").write_text(json.dumps({"type": "Feature", "properties": {}, "geometry": shape}))
    cut_map(newest_world(), work)
    # A name stands for one content for good, because phones and GitHub keep it.
    with open(work / "map.pmtiles", "rb") as file:
        map_file = release / f"{short}-{version}-{hashlib.file_digest(file, 'sha256').hexdigest()[:8]}.pmtiles"
    (work / "map.pmtiles").replace(map_file)
    if map_file.stat().st_size >= 2 << 30:
        sys.exit("The map is over GitHub's 2 GiB limit. Split the state.")
    print(f"Map: {map_file.stat().st_size / 1e6:.0f} MB")

    entry = {
        "id": region, "name": name, "count": len(entries), "made": now.isoformat(timespec="seconds"),
        "trails": {"name": list_file.name, "bytes": list_file.stat().st_size},
        "map": {"name": map_file.name, "bytes": map_file.stat().st_size},
        # About a kilometer, enough to tell which state someone is in.
        "outline": [trails.packed(trails.simplified(ring, 1000)) for ring in rings],
    }
    (release / f"{short}.region.json").write_text(json.dumps(entry, ensure_ascii=False))
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
