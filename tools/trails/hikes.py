#!/usr/bin/env python3
"""Hikes that people added, such as a loop over several trails.

Each is a GeoJSON file in trails/<country>/<state>, which GitHub shows as a map.
Run this file to check them all: tools/trails/hikes.py
"""
import json
import math
import pathlib
import re
import sys

import trails

# From a point of the file to the closest mapped path.
REACH = 75
# Meters. Longer than any trail in one state, so a point must be wrong.
LONGEST = 2_000_000
FOLDER = pathlib.Path(__file__).resolve().parents[2] / "trails"


def read(file):
    """The hike in a file. Raises ValueError with what is wrong."""
    try:
        data = json.loads(file.read_text(encoding="utf8"))
    except (UnicodeDecodeError, json.JSONDecodeError) as error:
        raise ValueError(f"not a JSON file ({error})") from None
    if not isinstance(data, dict) or data.get("type") != "Feature":
        raise ValueError('must be one GeoJSON "Feature"')
    extra = set(data) - {"type", "properties", "geometry"}
    about, shape = data.get("properties"), data.get("geometry")
    if not isinstance(about, dict) or not isinstance(shape, dict):
        raise ValueError("needs properties and a geometry")
    # Times, heights or a device name would come from a recording.
    extra |= set(about) - {"name", "notes"} | set(shape) - {"type", "coordinates"}
    if extra:
        raise ValueError(f"has more than a name, notes and a line: {', '.join(sorted(extra))}")
    name, notes = about.get("name"), about.get("notes", "")
    if not isinstance(name, str) or not 3 <= len(name.strip()) <= 80 or not trails.plain(name):
        raise ValueError("needs a name of 3 to 80 letters")
    if not isinstance(notes, str) or len(notes) > 500:
        raise ValueError("notes can have 500 letters at most")
    if re.search(r"https?:|www\.|@", name + notes):
        raise ValueError("has a link or an address in its text")
    line = shape.get("coordinates")
    if shape.get("type") != "LineString" or not isinstance(line, list) or not 2 <= len(line) <= 2000:
        raise ValueError("needs a LineString of 2 to 2000 points")
    for point in line:
        if not isinstance(point, list) or len(point) != 2 or not all(type(n) in (int, float) and math.isfinite(n) for n in point):
            raise ValueError("each point needs a longitude and a latitude, and nothing else")
        if abs(point[0]) > 180 or abs(point[1]) > 85:
            raise ValueError("has a point that is not on the map")
    if trails.length(line) > LONGEST:
        raise ValueError(f"is longer than {LONGEST // 1000} km, so a point may be wrong")
    return {"name": name.strip(), "notes": notes.strip(), "line": [tuple(point) for point in line]}


def matched(line, links, near):
    """The stops of a hike along mapped ways. Only they are published, never the points
    in the file, so nobody's own recording can get through. Each point has to be
    at a path, so a way from someone's door doesn't get through either."""
    stops = []
    for place in line:
        away, node = near.closest(place)
        if node is None:
            raise ValueError(f"{place[1]:.5f}, {place[0]:.5f} is far from any mapped path")
        if away > REACH:
            raise ValueError(f"{place[1]:.5f}, {place[0]:.5f} is {round(away)} m from any mapped path")
        if not stops or stops[-1] != node:
            stops.append(node)
    if len(stops) < 2:
        raise ValueError("is too short")
    nodes = stops[:1]
    for a, b in zip(stops, stops[1:]):
        straight = trails.meters(links.places[a], links.places[b])
        away, came = links.search(b, max(300, 3 * straight))
        if a not in away:
            raise ValueError(f"no mapped path leads on from {links.places[a][1]:.5f}, {links.places[a][0]:.5f}")
        nodes += links.way_back(a, came)[1:]
    return nodes


def pieces(nodes, numbers):
    """For each step of a hike, the two mapped points of the way it is between.
    `numbers` are the stops that `cut_everywhere` put in between."""
    inside = {stop: frozenset(ends) for (*ends, _), stop in numbers.items()}
    return [inside.get(a) or inside.get(b) or frozenset((a, b)) for a, b in zip(nodes, nodes[1:])]


class Near:
    """Finds the stop on a path closest to a place."""
    SIZE = 0.002

    def __init__(self, network):
        self.network, self.places, self.cells = network, network.places, {}
        for node in network.at:
            x, y = self.places[node]
            self.cells.setdefault((math.floor(x / self.SIZE), math.floor(y / self.SIZE)), []).append(node)

    def closest(self, place):
        column, row = math.floor(place[0] / self.SIZE), math.floor(place[1] / self.SIZE)
        nodes = [node for x in range(column - 2, column + 3) for y in range(row - 2, row + 3) for node in self.cells.get((x, y), ())]
        away, stop = min(((trails.meters(self.places[node], place), node) for node in nodes), default=(math.inf, None))
        if stop is None or stop >= 0:
            return away, stop
        # Someone who points close to a junction or a bend of this path means
        # that. Stops that were only put in between have numbers below zero.
        along, _ = self.network.search(stop, 40)
        return away, min(((size, node) for node, size in along.items() if node >= 0), default=(0, stop))[1]


def around(network, lines):
    """The part of a network that hikes along these lines can use. Cutting up
    a whole state such as Montana takes more memory than most computers have."""
    boxes = []
    for line in lines:
        # As far as `matched` searches between two points.
        high = max(300, 3 * max(trails.meters(a, b) for a, b in zip(line, line[1:]))) / 111_195 + 0.01
        xs, ys = [x for x, _ in line], [y for _, y in line]
        wide = high / max(0.05, math.cos(math.radians(max(map(abs, ys)))))
        boxes.append((min(xs) - wide, min(ys) - high, max(xs) + wide, max(ys) + high))
    part = trails.Graph([])
    for _, _, piece, _ in network.edges:
        places = [network.places[node] for node in piece]
        xs, ys = [x for x, _ in places], [y for _, y in places]
        west, south, east, north = min(xs), min(ys), max(xs), max(ys)
        if any(west <= box[2] and east >= box[0] and south <= box[3] and north >= box[1] for box in boxes):
            part.places.update(zip(piece, places))
            part.add(piece)
    return part


def covers(name, line, trail):
    """Whether a hike is the whole of a trail that is mapped in pieces: it has
    the same name and goes along all of it."""
    _, called, _, main, sides = trail
    if trails.plain(called) != trails.plain(name):
        return False
    parts = {frozenset(ends) for piece in [main, *sides] for ends in zip(piece, piece[1:]) if ends[0] != ends[1]}
    # The hike has more stops, so a part is between two of the trail's own
    # places with no way around.
    bends, walked = set().union(*parts), set()
    marks = [index for index, spot in enumerate(line) if spot in bends]
    for start, end in zip(marks, marks[1:]):
        if trails.length(line[start:end + 1]) < trails.meters(line[start], line[end]) + 0.5:
            walked.add(frozenset((line[start], line[end])))
    return parts <= walked


def entries(folder, region, paths, links, heights, areas, mapped=(), scales=None):
    """What the app shows about each hike, the problems found, and the ids of
    the `mapped` trails that a hike takes the place of. Hikes begin and turn on
    `paths`, and can go along `links` in between. `scales` says how hard they are."""
    out, problems, found, replaced = [], [], [], set()
    for file in sorted(folder.glob("*.geojson")):
        try:
            found.append((file, read(file)))
        except ValueError as error:
            problems.append(f"{file.name}: {error}")
    # One area after the other, because a state full of hikes doesn't fit in memory.
    groups = {}
    for file, hike in found:
        x, y = hike["line"][0]
        groups.setdefault((math.floor(y), math.floor(x)), []).append((file, hike))
    for _, group in sorted(groups.items()):
        lines, numbers = [hike["line"] for _, hike in group], {}
        near = Near(trails.cut_everywhere(around(paths, lines), numbers))
        fine = trails.cut_everywhere(around(links, lines), numbers)
        for file, hike in group:
            try:
                nodes = matched(hike["line"], fine, near)
                line = [fine.places[node] for node in nodes]
                hard = {scales[piece] for piece in pieces(nodes, numbers) if piece in scales} if scales else set()
                entry = trails.described((f"{region}/{file.stem}", hike["name"], hard, line, []), heights, areas, turns=False)
                if entry is None:
                    raise ValueError("is too short")
            except ValueError as error:
                problems.append(f"{file.name}: {error}")
                continue
            if hike["notes"]:
                entry["notes"] = hike["notes"]
            out.append(entry)
            replaced |= {trail[0] for trail in mapped if covers(hike["name"], line, trail)}
    return sorted(out, key=lambda entry: entry["id"]), problems, replaced


def main():
    problems, names = [], {}
    files = sorted(path for path in FOLDER.rglob("*") if path.is_file() and path.name != "README.md")
    for file in files:
        where = file.relative_to(FOLDER)
        if file.suffix != ".geojson" or not re.fullmatch(r"[a-z0-9]+(-[a-z0-9]+)*", file.stem) or len(where.parts) < 3:
            problems.append(f"{where}: put it in <country>/<state>, with a name like eagle-peak-loop.geojson")
            continue
        try:
            key = (where.parent, trails.plain(read(file)["name"]))
        except ValueError as error:
            problems.append(f"{where}: {error}")
            continue
        if key in names:
            problems.append(f"{where}: has the same name as {names[key]}")
        names[key] = where
    for problem in problems:
        print(f"::error::{problem}" if "GITHUB_ACTIONS" in __import__("os").environ else problem)
    print(f"{len(files)} hikes, {len(problems)} problems")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
