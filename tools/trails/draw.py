#!/usr/bin/env python3
"""Draws hikes over mapped paths from the places they pass, for trails/.

    tools/trails/draw.py north-america/us/colorado --find "maroon"
    tools/trails/draw.py north-america/us/colorado --plan hikes.json --dry
    tools/trails/draw.py north-america/us/colorado --plan hikes.json

The plan is a list of hikes. `miles` is how long the park or forest says the line
is, and is only compared:

    [{"name": "Four Pass Loop", "notes": "...", "miles": 26,
      "stops": ["Maroon Lake", "West Maroon Pass", "Frigid Air Pass", "Maroon Lake"]}]

A stop is the name of a peak, lake, pass, waterfall, trailhead, parking lot or
other place, or "<latitude>, <longitude>". A kind in front picks one of several, such
as "peak: Crystal". "start: <trail>" is where a trail meets a road, for the many
trailheads that have no name, and "trail: <trail>" is its middle. Needs Docker.
"""
import argparse
import collections
import datetime
import itertools
import json
import math
import pathlib
import re
import sys
import unicodedata

import build
import hikes
import trails

# What a stop can be, and how far from it a path may be, in meters. A summit
# that no path reaches must not pass for one that a hike goes to.
KINDS = {
    "peak": (("natural", {"peak", "volcano"}), 100),
    "pass": (("natural", {"saddle"}), 150),
    "lake": (("natural", {"water"}), 200),
    "waterfall": (("waterway", {"waterfall"}), 200),
    "trailhead": (("highway", {"trailhead"}), 250),
    "parking": (("amenity", {"parking"}), 300),
    "station": (("railway", {"station", "halt"}), 300),
    "camp": (("tourism", {"camp_site", "alpine_hut", "wilderness_hut"}), 300),
    "place": (("tourism", {"viewpoint", "attraction", "information", "picnic_site"}), 200),
    "sight": (("natural", {"arch", "cave_entrance", "rock", "cliff", "spring", "hot_spring", "glacier", "valley"}), 200),
    "old": (("historic", {"ruins", "mine", "building", "monument", "archaeological_site"}), 200),
    "locality": (("place", {"locality", "hamlet", "isolated_dwelling"}), 300),
}
# From the end of a trail to the road where people leave their car, in meters.
PARKED = 150
# People rather walk along a path than along the road next to it.
ROAD = 1.5
# How much of a hike one trail of the list may be before it is the same hike.
SAME = 0.9


def read_places(lines):
    """(kind, name, outline) of everything that can be a stop. The OPL lines
    carry the places of their ways, and relations come after those."""
    ways = {}
    for line in lines:
        fields = {part[0]: part[1:] for part in line.rstrip("\n").split(" ") if part}
        tags = dict(pair.split("=", 1) for pair in fields.get("T", "").split(",") if "=" in pair)
        tags = {trails.unescape(key): trails.unescape(value) for key, value in tags.items()}
        if line[:1] == "n" and "x" in fields:
            outline = [(float(fields["x"]), float(fields["y"]))]
        elif line[:1] == "w":
            outline = [(float(x), float(y)) for x, y in re.findall(r"n\d+x(-?[\d.]+)y(-?[\d.]+)", fields.get("N", ""))]
            ways[fields["w"]] = outline
        elif line[:1] == "r":
            # Lakes with an island or a long shore.
            outline = [spot for way in re.findall(r"w(\d+)@", fields.get("M", "")) for spot in ways.get(way, ())]
        else:
            continue
        kind = next((kind for kind, ((key, values), _) in KINDS.items() if tags.get(key) in values), None)
        if tags.get("mountain_pass") == "yes":
            kind = "pass"
        for name in {tags[key] for key in ("name", "alt_name", "official_name", "old_name") if tags.get(key)}:
            for one in name.split(";"):
                if kind and outline and trails.plain(one):
                    yield kind, one.strip(), outline


def read_trails(read):
    """("trail", name, [place]) with a place about in the middle of each trail,
    and ("start", name, [place]) for each end near a road. `read` gives the lines."""
    ways, ends = {}, collections.defaultdict(list)
    for line in read():
        if line[:1] != "w" or "name=" not in line:
            continue
        for tags, nodes in trails.read_opl([line])[0].values():
            if tags.get("highway") in trails.WALKABLE and tags.get("name") and trails.is_open(tags):
                ways.setdefault(trails.plain(tags["name"]), []).append((tags["name"], nodes[len(nodes) // 2][1:]))
                for node, *spot in (nodes[0], nodes[-1]):
                    ends[trails.plain(tags["name"]), node].append((tags["name"], tuple(spot)))
    for pieces in ways.values():
        while pieces:
            # Trails far from each other can have the same name.
            part, left = [pieces.pop()], [0]
            while left:
                _, spot = part[left.pop()]
                close = [one for one in pieces if trails.meters(one[1], spot) < 3000]
                pieces = [one for one in pieces if one not in close]
                left += range(len(part), len(part) + len(close))
                part += close
            middle = tuple(sum(spot[axis] for _, spot in part) / len(part) for axis in (0, 1))
            name, spot = min(part, key=lambda one: trails.meters(one[1], middle))
            yield "trail", name, [spot]
    # Where a trail goes on is no end. The rest by square, for all squares around.
    around, size = collections.defaultdict(list), 0.002
    for number, found in enumerate(ends.values()):
        if len(found) == 1:
            x, y = found[0][1]
            for column, row in itertools.product((-1, 0, 1), repeat=2):
                around[math.floor(x / size) + column, math.floor(y / size) + row].append((number, *found[0]))
    road, done = re.compile(rf"[T,]highway=({'|'.join(sorted(trails.ROADS | {'track'}))})(,| )"), set()
    for line in read():
        if line[:1] == "w" and road.search(line):
            called = re.search(r"[T,]name=([^, ]+)", line)
            called = trails.plain(trails.unescape(called[1])) if called else None
            for x, y in re.findall(r"n\d+x(-?[\d.]+)y(-?[\d.]+)", line):
                x, y = float(x), float(y)
                for number, name, spot in around.get((math.floor(x / size), math.floor(y / size)), ()):
                    if number not in done and trails.meters((x, y), spot) < PARKED and trails.plain(name) != called:
                        done.add(number)
                        yield "start", name, [spot]


def find(places, text):
    """The places that a stop can mean."""
    if match := re.fullmatch(r"\s*(-?\d+\.\d+)\s*,\s*(-?\d+\.\d+)\s*", text):
        return [("spot", text.strip(), [(float(match[2]), float(match[1]))])]
    kind, _, name = text.rpartition(":")
    kind, name = kind.strip().casefold(), trails.plain(name)
    if kind and kind not in (known := ["trail", "start", *KINDS]):
        raise ValueError(f"{text}: {kind} is none of {', '.join(known)}")
    # A trail only when asked for one, because many are called like the lake they go to.
    fits = [one for one in places if (one[0] == kind if kind else one[0] not in ("trail", "start"))]
    return [one for one in fits if trails.plain(one[1]) == name] or \
        [one for one in fits if f" {name} " in f" {trails.plain(one[1])} "]


def chosen(places, stops):
    """One place for each stop: the ones that make the shortest way."""
    columns = []
    for text in stops:
        if not (fits := find(places, text)):
            raise ValueError(f"nothing is called {text!r}. Try --find")
        columns.append(fits)
    # A loop ends at the very place where it began.
    round_trip = len(stops) > 2 and stops[0] == stops[-1]
    best = (math.inf, [])
    for start in ([one] for one in columns[0]) if round_trip else [columns[0]]:
        ways = [(0.0, [one]) for one in start]
        for column in [*columns[1:-1], start if round_trip else columns[-1]]:
            ways = [min(((size + trails.meters(way[-1][2][0], one[2][0]), [*way, one]) for size, way in ways), key=lambda way: way[0])
                    for one in column]
        best = min(best, *ways, key=lambda way: way[0])
    return best[1]


def near_to(lines, spots):
    """The ways of an OPL file around these places. A whole state takes more
    memory than most computers have."""
    # A degree is 111 km or less, and a way starts close to where a hike uses it.
    wide = 0.25
    for line in lines:
        if line[:1] == "w":
            match = re.search(r"n\d+x(-?[\d.]+)y(-?[\d.]+)", line)
            if not match or not any(west - wide < float(match[1]) < east + wide and south - wide < float(match[2]) < north + wide
                                    for west, south, east, north in spots):
                continue
        yield line


class Atlas:
    """The paths and trails around some hikes."""

    def __init__(self, ways, relations):
        self.paths, self.links = trails.network(ways), trails.network(ways, roads=True)
        self.scales, self.names = trails.scales(ways), {}
        for tags, nodes in ways.values():
            name = tags.get("name") or ("a road" if tags.get("highway") in trails.ROADS else "a path without a name")
            for a, b in zip(nodes, nodes[1:]):
                self.names.setdefault(frozenset((a[0], b[0])), name)
        self.listed = [(trail[1], corners(trail[3])) for trail in trails.found_trails(ways, relations, self.links)]


def corners(line):
    """The pieces between the places of a line, whichever way it goes."""
    return {frozenset(ends): trails.meters(*ends) for ends in zip(line, line[1:]) if ends[0] != ends[1]}


def route(atlas, stops, spots):
    """The stops of the network along a hike, those that were asked for, the
    network, its paths' own, and the numbers of the stops in between."""
    middle = [outline[0] for _, _, outline in spots]
    numbers = {}
    near = hikes.Near(trails.cut_everywhere(hikes.around(atlas.paths, [middle]), numbers))
    fine = trails.cut_everywhere(hikes.around(atlas.links, [middle]), numbers)
    on_path = {frozenset(edge[:2]) for edge in near.network.edges}
    liked = trails.Graph([])
    liked.places, liked.at = fine.places, fine.at
    liked.edges = [(a, b, piece, size if frozenset((a, b)) in on_path else size * ROAD) for a, b, piece, size in fine.edges]

    ends, there = [], None
    for index, (kind, name, outline) in enumerate(spots):
        if index > 1 and index == len(spots) - 1 and spots[index] is spots[0]:
            ends.append(ends[0])
            break
        shore = [near.closest(spot) for spot in outline]
        away, node = min(shore, key=lambda found: found[0])
        if there is None and node is not None:
            there = connected(fine, node)
        elif there and node not in there:
            # A piece of path that leads nowhere can be closer than the trail.
            shore = [(min(trails.meters(near.places[one], spot) for spot in outline[::1 + len(outline) // 40]), one)
                     for one in near.network.at if one in there]
            away, node = min(shore, default=(math.inf, None))
        most = KINDS[kind][1] if kind in KINDS else hikes.REACH
        if node is None or away > most:
            far = "more than 400 m" if node is None else "{} m away, at {:.5f}, {:.5f}".format(round(away), *near.places[node][::-1])
            raise ValueError(f"no mapped path comes close to {name} ({kind}, {outline[0][1]:.5f}, {outline[0][0]:.5f}). The closest is {far}")
        if len(outline) > 1:
            # A hike ends where it gets to a lake, not on the far side.
            other = near.places[ends[-1]] if ends else spots[index + 1][2][0]
            node = min((one for off, one in shore if one in there and off < min(most, away + 50)),
                       key=lambda one: trails.meters(near.places[one], other), default=node)
        if not ends or ends[-1] != node:
            ends.append(node)
    if len(ends) < 2:
        raise ValueError("all stops are in one place")
    nodes = ends[:1]
    for (a, b), text in zip(itertools.pairwise(ends), stops[1:]):
        away, came = liked.search(b, goal=a)
        if a not in away:
            raise ValueError(f"no mapped path leads to {text}")
        nodes += liked.way_back(a, came)[1:]
    return nodes, ends, fine, near, numbers


def connected(network, node):
    """Everywhere that ways lead to from here."""
    there, open_ = {node}, [node]
    while open_:
        for number in network.at[open_.pop()]:
            for other in network.edges[number][:2]:
                if other not in there:
                    there.add(other)
                    open_.append(other)
    return there


def turns(nodes, ends, links, near):
    """The few places of a way that `hikes.matched` needs to find it again, with
    all that were asked for."""
    so_far = [0.0]
    for a, b in itertools.pairwise(nodes):
        so_far.append(so_far[-1] + trails.meters(links.places[a], links.places[b]))
    keep = [0]
    for end in ends[1:]:
        keep.append(nodes.index(end, keep[-1] + 1))
    open_ = list(itertools.pairwise(keep))
    while open_:
        first, last = open_.pop()
        a, b = nodes[first], nodes[last]
        away, came = links.search(b, max(300, 3 * trails.meters(links.places[a], links.places[b])))
        # Another way can be just as long.
        if a in away and links.way_back(a, came) == nodes[first:last + 1]:
            continue
        # Only at a mapped point of a path, which is found again exactly.
        inside = [index for index in range(first + 1, last) if nodes[index] >= 0 and nodes[index] in near.network.at]
        if inside:
            middle = min(inside, key=lambda index: abs(so_far[index] - (so_far[first] + so_far[last]) / 2))
            keep.append(middle)
            open_ += [(first, middle), (middle, last)]
    return [[round(value, 5) for value in links.places[nodes[index]]] for index in sorted(set(keep))]


def drawn(atlas, hike, spots, heights, areas):
    """The GeoJSON of a hike, what the app will show, and what to know about it."""
    nodes, ends, links, near, numbers = route(atlas, hike["stops"], spots)
    points = turns(nodes, ends, links, near)
    # The way that build.py will find, which counts.
    again = hikes.matched([tuple(point) for point in points], links, near)
    line = [links.places[node] for node in again]
    meant, found = corners([links.places[node] for node in nodes]), corners(line)
    other = sum(size for piece, size in (meant | found).items() if (piece in meant) != (piece in found))
    if other > max(80, 0.005 * trails.length(line)):
        raise ValueError(f"comes out {other:.0f} m different from the way it was meant. Add a stop where it goes wrong")
    pieces = hikes.pieces(again, numbers)
    hard = {atlas.scales[piece] for piece in pieces if piece in atlas.scales}
    entry = trails.described((slug(hike["name"]), hike["name"], hard, line, []), heights, areas, turns=False)
    if entry is None:
        raise ValueError(f"is shorter than {trails.SHORTEST} m")

    along, warnings = [], []
    for piece, a, b in zip(pieces, again, again[1:]):
        size = trails.meters(links.places[a], links.places[b])
        name = atlas.names.get(piece, "a path without a name")
        if along and along[-1][0] == name:
            along[-1][1] += size
        else:
            along.append([name, size])
    paths = {frozenset(edge[:2]) for edge in near.network.edges}
    total = trails.length(line)
    road = sum(trails.meters(links.places[a], links.places[b]) for a, b in itertools.pairwise(again) if frozenset((a, b)) not in paths)
    if road > 0.15 * total:
        warnings.append(f"{100 * road / total:.0f}% is along roads")
    twice = total - sum(corners(line).values())
    if entry["loop"] and twice > 0.3 * total:
        warnings.append(f"{twice / 1609.344:.1f} mi of the loop go back over the same path")
    own = corners([links.places[node] for node in again if node >= 0])
    size = sum(own.values()) or 1
    for name, listed in atlas.listed:
        both = sum(meters for piece, meters in own.items() if piece in listed)
        if both > SAME * size and both > SAME * sum(listed.values()) and trails.plain(name) != trails.plain(hike["name"]):
            warnings.append(f"the list already has it as {name!r}")
    if miles := hike.get("miles"):
        if abs(total / 1609.344 - miles) > max(0.4, 0.15 * miles):
            warnings.append(f"is {total / 1609.344:.1f} mi instead of {miles}")
    about = {"name": hike["name"]} | ({"notes": hike["notes"]} if hike.get("notes") else {})
    return {"type": "Feature", "properties": about, "geometry": {"type": "LineString", "coordinates": points}}, entry, along, warnings


def slug(name):
    letters = unicodedata.normalize("NFKD", name).encode("ascii", "ignore").decode().replace("'", "")
    return trails.plain(letters).replace(" ", "-")


def written(feature):
    """As people would write it, with one point on a line."""
    points = ",\n".join(f"      [{x}, {y}]" for x, y in feature["geometry"]["coordinates"])
    about = json.dumps(feature["properties"], ensure_ascii=False, indent=2).replace("\n", "\n  ")
    return (f'{{\n  "type": "Feature",\n  "properties": {about},\n  "geometry": {{\n    "type": "LineString",\n'
            f'    "coordinates": [\n{points}\n    ]\n  }}\n}}\n')


def newest(slug_):
    """Yesterday's download is good enough to draw on."""
    days = sorted(file.parent for file in (build.WORK / slug_).glob("*/state.osm.pbf"))
    return days[-1] if days else build.WORK / slug_ / datetime.datetime.now(datetime.UTC).strftime("%Y%m%d")


def made(file, work):
    """Whether a file of an earlier run is still right, which saves a minute."""
    sources = [work / "state.osm.pbf", *pathlib.Path(__file__).parent.glob("*.py")]
    return file.exists() and file.stat().st_mtime > max(source.stat().st_mtime for source in sources)


def main():
    options = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    options.add_argument("state", help="such as north-america/us/colorado")
    options.add_argument("--find", metavar="TEXT", help="list the places and trails with this in their name")
    options.add_argument("--plan", type=pathlib.Path, metavar="FILE", help="draw the hikes of this file")
    options.add_argument("--dry", action="store_true", help="only say how they come out")
    options = options.parse_args()
    # A state takes minutes, so say each hike when it is done, also into a file.
    sys.stdout.reconfigure(line_buffering=True)
    if not options.find and not options.plan:
        sys.exit("Say what to --find, or give a --plan.")
    path = options.state.strip("/")
    region = path.split("/", 1)[1] if "/" in path else path
    work = newest(region.replace("/", "-"))
    build.state_file(path, work)
    if not made(work / "paths.opl", work):
        build.pick_ways(work)
    if not made(work / "areas.opl", work):
        build.pick_areas(work)
    if not made(work / "places.opl", work):
        build.pick(work, "places", "n/mountain_pass=yes", *(f"nwr/{key}={','.join(sorted(values))}" for (key, values), _ in KINDS.values()))
    places = [*read_places(build.read_lines(work / "places.opl")), *read_trails(lambda: build.read_lines(work / "paths.opl"))]

    if options.find:
        for kind, name, outline in sorted(places, key=lambda one: (one[0], one[1])):
            if trails.plain(options.find) in trails.plain(name):
                print(f"{kind}: {name}  ({outline[0][1]:.5f}, {outline[0][0]:.5f})")
        return 0

    plan, folder = json.loads(options.plan.read_text(encoding="utf8")), build.ROOT / "trails" / region
    heights, areas, failed, groups = build.heights(), build.read_areas(work), 0, {}
    for hike in plan:
        try:
            spots = chosen(places, hike["stops"])
            apart = trails.length([spot[2][0] for spot in spots]) / 1609.344
            if apart > 1.3 * hike.get("miles", math.inf):
                raise ValueError(f"the stops are {apart:.1f} mi apart, so one is another place with that name: "
                                 + "; ".join(f"{kind}: {name} ({spot[0][1]:.4f}, {spot[0][0]:.4f})" for kind, name, spot in spots))
        except ValueError as error:
            print(f"\n{hike['name']}\n  NOT DRAWN: {error}")
            failed += 1
            continue
        x, y = spots[0][2][0]
        groups.setdefault((math.floor(x), math.floor(y)), []).append((hike, spots))
    for group in groups.values():
        boxes = [(min(xs), min(ys), max(xs), max(ys)) for xs, ys in
                 (zip(*(spot[2][0] for spot in spots)) for _, spots in group)]
        failed += draw_all(group, Atlas(*trails.read_opl(near_to(build.read_lines(work / "paths.opl"), boxes))), heights, areas,
                           None if options.dry else folder)
    print(f"\n{len(plan) - failed} of {len(plan)} hikes {'can be ' if options.dry else ''}drawn")
    return 1 if failed else 0


def draw_all(group, atlas, heights, areas, folder):
    """Draws hikes that are close to each other, and says how many it couldn't."""
    failed = 0
    for hike, spots in group:
        try:
            feature, entry, along, warnings = drawn(atlas, hike, spots, heights, areas)
        except ValueError as error:
            print(f"\n{hike['name']}\n  NOT DRAWN: {error}")
            failed += 1
            continue
        miles, level = entry["meters"] / 1609.344, ["easy", "moderate", "hard"][entry.get("level", 1) - 1]
        print(f"\n{hike['name']}: {miles:.1f} mi {'loop' if entry['loop'] else 'one way'}, up {entry.get('up', 0) / 0.3048:.0f} ft, "
              f"top {max(entry.get('heights', [0])) / 0.3048:.0f} ft, {level}, {entry['where']}, {len(feature['geometry']['coordinates'])} points")
        print("  " + ", ".join(f"{name} {size / 1609.344:.1f}" for name, size in along if size > 80))
        for warning in warnings:
            print(f"  CHECK: {warning}")
        if folder:
            folder.mkdir(parents=True, exist_ok=True)
            (folder / f"{slug(hike['name'])}.geojson").write_text(written(feature), encoding="utf8")
    return failed


if __name__ == "__main__":
    sys.exit(main())
