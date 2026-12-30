"""Turns OpenStreetMap paths into a list of trails with their length, climb and
an estimated difficulty. Standard library only. build.py runs it on a state.

Distances are meters, places are (longitude, latitude) as in GeoJSON.
"""
import array
import collections
import heapq
import math
import re

WALKABLE = {"path", "footway", "track", "bridleway", "steps", "cycleway", "pedestrian"}
# May join the parts of a trail, but are no trails themselves.
ROADS = {"living_street", "primary", "primary_link", "residential", "road", "secondary", "secondary_link", "service",
         "tertiary", "tertiary_link", "trunk", "trunk_link", "unclassified"}
OPEN = {"yes", "designated", "permissive", "official"}
CLOSED = {"no", "private", "military", "customers", "permit", "discouraged"}
# A road, railroad or its number, unless it is also marked for walking.
ROAD_NAME = re.compile(
    r"\b(road|rd|street|st|avenue|ave|lane|ln|drive|dr|highway|hwy|driveway|circle|court|way extension|railroad|railway|row|grade)\.?"
    r"( \([^()]*\)| [nsew]| (north|south|east|west)(east|west)?| #?\d+\w*)*$"
    r"|^((forest|forestry|national forest|county|fire|logging)\b.* road\b.*\d.*|(f[sr]r?|nfs?|nfsr|usfs|blm|cr)[ #-]*\d+\w*|[#\d][\w-]*)$", re.I)
TRAIL_NAME = re.compile(r"\b(trails?|trl|path|footpath|loop|walk|greenway)\b", re.I)
# Also "Dodge Brook Road (Class A Trail)", which New Hampshire keeps for walking.
ENDS_AS_TRAIL = re.compile(r"\b(trails?|trl|path|footpath|greenway)\W*$", re.I)
SNOWMOBILE_NAME = re.compile(r"^(snowmobile|corridor \d|(primary|secondary) \d|sled )|snowmobile trail", re.I)
SKI_NAME = re.compile(r"\b(ski|skiing|xc|x-c|nordic|snowshoe)\b", re.I)

SHORTEST = 400
# Paths that end this close to each other were meant to meet.
GAP = 15
# How far a trail may go on along other public ways, such as across a road or
# where another trail carries the name.
SHARED = 1500
# The same for names that many trails have.
SHARED_COMMON = 150
# Many forests have one of these, so two in one place can be different trails.
COMMON_NAME = re.compile(r"^(the )?(red|orange|yellow|green|blue|purple|white|black|brown|pink|gr[ae]y|silver|gold|nature|main|loop|access|spur|connector|cutoff)"
                         r"( (dot|diamond|blaze[ds]?|loop|nature))*( (trail|path|loop|connector|spur|cutoff))?$")
# Between two heights along a trail.
STEP = 20
# Heights saved with each trail, for its elevation chart. Long ones have one for
# each kilometer, or a range of mountains would look like a single hill.
SAMPLES, MOST_SAMPLES = 64, 512


# --- Reading OpenStreetMap -------------------------------------------------

def unescape(text):
    return re.sub(r"%([0-9a-fA-F]+)%", lambda m: chr(int(m[1], 16)), text)


def read_opl(lines):
    """Ways and relations of an OPL file whose ways carry their places."""
    ways, relations = {}, {}
    for line in lines:
        kind = line[:1]
        if kind not in ("w", "r"):
            continue
        fields = {part[0]: part[1:] for part in line.rstrip("\n").split(" ") if part}
        tags = {}
        for pair in fields.get("T", "").split(","):
            if pair:
                key, _, value = pair.partition("=")
                tags[unescape(key)] = unescape(value)
        if kind == "w":
            nodes = []
            for node in fields.get("N", "").split(","):
                match = re.fullmatch(r"n(-?\d+)x(-?[\d.]+)y(-?[\d.]+)", node)
                # A node outside the state's file has no place.
                if match:
                    nodes.append((int(match[1]), float(match[2]), float(match[3])))
            if len(nodes) > 1:
                ways[int(fields["w"])] = (tags, nodes)
        else:
            members = []
            for member in fields.get("M", "").split(","):
                match = re.match(r"([nwr])(\d+)@(.*)", member)
                if match:
                    members.append((match[1], int(match[2]), unescape(match[3])))
            relations[int(fields["r"])] = (tags, members)
    return ways, relations


def read_towns(lines):
    """(place, name) of cities, towns and villages."""
    towns = []
    for line in lines:
        match = re.search(r" T(\S+) x(-?[\d.]+) y(-?[\d.]+)", line) if line[:1] == "n" else None
        tags = dict(pair.split("=", 1) for pair in match[1].split(",")) if match else {}
        if tags.get("place") in ("city", "town", "village") and "name" in tags:
            towns.append(((float(match[2]), float(match[3])), unescape(tags["name"])))
    return towns


def is_open(tags):
    """Whether people may walk there. Unmarked paths count as open, as on
    other hiking maps."""
    foot, access = tags.get("foot"), tags.get("access")
    if foot in CLOSED:
        return False
    # Some trails into a wilderness ask hikers for a permit. Anything else with
    # one can be a base, a ranch or a path for motorcycles.
    if access == "permit" and tags.get("motor_vehicle") == "no" and tags.get("highway") == "path" and ENDS_AS_TRAIL.search(tags.get("name", "")):
        access = None
    return foot in OPEN or (access not in CLOSED and tags.get("motorroad") != "yes")


def is_ski_run(tags):
    """Whether a way is only there for skiing. Many summer trails, such as
    Bozeman Creek, are groomed or toured on in winter and stay trails."""
    kind, name = tags.get("piste:type"), tags["name"]
    if kind not in ("downhill", "nordic", "skitour"):
        return False
    if kind == "downhill" or tags["highway"] == "track" or SKI_NAME.search(name):
        return True
    # Ski areas name their loops and runs too, so those need a trail's name.
    return kind == "nordic" and not ENDS_AS_TRAIL.search(name)


def is_trail(tags):
    """Whether a named way is something to hike, not a sidewalk or a road."""
    kind, name = tags.get("highway"), tags.get("name", "")
    if kind not in WALKABLE or not name or not is_open(tags):
        return False
    if tags.get("footway") in ("sidewalk", "crossing", "traffic_island", "access_aisle"):
        return False
    if "golf" in tags or tags.get("golf_cart") in OPEN or tags.get("indoor") == "yes":
        return False
    walks = tags.get("foot") in OPEN or tags.get("route") in ("hiking", "foot") or "sac_scale" in tags
    if SNOWMOBILE_NAME.search(name):
        return False
    if tags.get("snowmobile") == "designated" and not walks:
        return False
    if not walks and is_ski_run(tags):
        return False
    # Tracks are for vehicles, and forests have thousands of them.
    if not walks:
        is_road = ROAD_NAME.search(name) and not ENDS_AS_TRAIL.search(name)
        if is_road or name.casefold() == "jeep trail" or (kind == "track" and not TRAIL_NAME.search(name)):
            return False
    return True


# --- Shapes ----------------------------------------------------------------

def meters(a, b):
    squeeze = math.cos(math.radians((a[1] + b[1]) / 2))
    return 111_195 * math.hypot((b[0] - a[0]) * squeeze, b[1] - a[1])


def length(line):
    return sum(meters(a, b) for a, b in zip(line, line[1:]))


class Graph:
    """The ways of one trail, cut where they meet."""

    def __init__(self, ways):
        self.places = {}
        self.edges = []  # (from, to, [node ids], meters)
        self.at = collections.defaultdict(list)
        uses = collections.Counter()
        for nodes in ways:
            for index, (node, x, y) in enumerate(nodes):
                self.places[node] = (x, y)
                uses[node] += 2 if index in (0, len(nodes) - 1) else 1
        seen = set()
        for nodes in ways:
            ids = [node[0] for node in nodes]
            start = 0
            for index in range(1, len(ids)):
                if uses[ids[index]] > 1:
                    piece = ids[start:index + 1]
                    start = index
                    key = min(tuple(piece), tuple(reversed(piece)))
                    if key not in seen:
                        seen.add(key)
                        self.add(piece)

    def add(self, piece):
        size = length([self.places[node] for node in piece])
        number = len(self.edges)
        self.edges.append((piece[0], piece[-1], piece, size))
        self.at[piece[0]].append(number)
        self.at[piece[-1]].append(number)

    def parts(self):
        """Sets of nodes that hang together."""
        left, parts = set(self.at), []
        while left:
            open_, part = [left.pop()], set()
            while open_:
                node = open_.pop()
                part.add(node)
                for number in self.at[node]:
                    for other in self.edges[number][:2]:
                        if other in left:
                            left.remove(other)
                            open_.append(other)
            parts.append(part)
        return parts

    def join(self, links, reach):
        """Connects parts along other public ways of up to `reach` meters.
        Never straight across land, which can be private or a cliff. Returns
        the parts left."""
        parts = self.parts()
        if len(parts) == 1:
            return parts
        part_of = {node: i for i, part in enumerate(parts) for node in part}
        sizes = [sum(self.edges[n][3] for n in {n for node in part for n in self.at[node]}) for part in parts]
        ends = [[n for n in part if len(self.at[n]) == 1] or list(part) for part in parts]
        gaps = []
        for i in range(len(parts)):
            for j in range(i + 1, len(parts)):
                away, a, b = min((meters(self.places[a], self.places[b]), a, b) for a in ends[i] for b in ends[j])
                if away <= GAP:
                    gaps.append((away, [a, b], i, j))
        for i, nodes in enumerate(ends):
            for end in nodes:
                away, came = links.search(end, reach)
                for node, distance in away.items():
                    j = part_of.get(node, i)
                    # A short piece far from the rest is more likely another trail.
                    if j != i and distance <= max(SHARED_COMMON, min(sizes[i], sizes[j]) / 2):
                        gaps.append((distance, links.way_back(node, came), i, j))
        root = list(range(len(parts)))

        def find(i):
            while root[i] != i:
                i = root[i]
            return i
        for _, piece, i, j in sorted(gaps, key=lambda gap: gap[0]):
            if find(i) != find(j):
                root[find(i)] = find(j)
                self.places.update((node, links.places[node]) for node in piece if node in links.places)
                self.add(piece)
        return self.parts()

    def way_back(self, node, came):
        """The nodes from a place `search` reached back to where it began."""
        line = []
        while node in came:
            number, before = came[node]
            piece = self.edges[number][2]
            piece = piece if piece[0] == node else piece[::-1]
            line += piece if not line else piece[1:]
            node = before
        return line

    def main(self, part):
        """The one line that covers most of a part, and the edges left over."""
        numbers = {number for node in part for number in self.at[node]}
        odd = [node for node in part if len(self.at[node]) % 2]
        if len(odd) <= 2:
            return self.walk(min(odd) if odd else min(part)), []
        # Side paths: the longest way through without going back.
        ends = odd if len(odd) <= 40 else self.furthest(min(odd), odd)
        best = (0, None, None)
        for start in ends:
            away, came = self.search(start)
            end = max(odd, key=lambda node: away.get(node, 0))
            if away.get(end, 0) > best[0]:
                best = (away[end], end, came)
        _, node, came = best
        line, used = self.way_back(node, came)[::-1], set()
        while node in came:
            number, node = came[node]
            used.add(number)
        return line, [self.edges[number][2] for number in sorted(numbers - used)]

    def furthest(self, start, among):
        away, _ = self.search(start)
        return sorted(among, key=lambda node: -away.get(node, 0))[:12]

    def search(self, start, limit=math.inf, goal=None):
        """How far everything is, up to `limit` or until `goal` is reached."""
        away, came, open_ = {start: 0}, {}, [(0, start)]
        while open_:
            distance, node = heapq.heappop(open_)
            if distance > away[node]:
                continue
            if node == goal:
                break
            for number in self.at[node]:
                a, b, _, size = self.edges[number]
                other = b if a == node else a
                if distance + size < min(away.get(other, math.inf), limit):
                    away[other] = distance + size
                    came[other] = (number, node)
                    heapq.heappush(open_, (distance + size, other))
        return away, came

    def walk(self, start):
        """Every edge once, without lifting the pen."""
        left = {node: list(numbers) for node, numbers in self.at.items()}
        used, stack, out = set(), [(start, None)], []
        while stack:
            node, number = stack[-1]
            while left[node] and left[node][-1] in used:
                left[node].pop()
            if left[node]:
                edge = left[node].pop()
                used.add(edge)
                a, b = self.edges[edge][:2]
                stack.append((b if a == node else a, edge))
            else:
                out.append(stack.pop())
        line = []
        for (node, number), (after, _) in zip(out, out[1:]):
            piece = self.edges[number][2]
            piece = piece if (piece[0] == node and piece[-1] == after) else piece[::-1]
            line += piece if not line else piece[1:]
        return line


def simplified(line, tolerance):
    """Fewer points, none further than `tolerance` meters from the line."""
    if len(line) < 3:
        return list(line)
    keep, open_ = {0, len(line) - 1}, [(0, len(line) - 1)]
    while open_:
        a, b = open_.pop()
        worst, at = 0, None
        squeeze = math.cos(math.radians(line[a][1]))
        ax, ay = line[a][0] * squeeze, line[a][1]
        dx, dy = line[b][0] * squeeze - ax, line[b][1] - ay
        size = dx * dx + dy * dy
        for index in range(a + 1, b):
            px, py = line[index][0] * squeeze - ax, line[index][1] - ay
            share = max(0, min(1, (px * dx + py * dy) / size)) if size else 0
            off = 111_195 * math.hypot(px - share * dx, py - share * dy)
            if off > worst:
                worst, at = off, index
        if worst > tolerance:
            keep.add(at)
            open_ += [(a, at), (at, b)]
    return [line[index] for index in sorted(keep)]


def packed(line):
    """Google's polyline format with five decimals, about a meter."""
    out, before = [], (0, 0)
    for x, y in line:
        now = (round(y * 1e5), round(x * 1e5))
        for change in (now[0] - before[0], now[1] - before[1]):
            bits = ~(change << 1) if change < 0 else change << 1
            while bits >= 32:
                out.append(chr((32 | bits & 31) + 63))
                bits >>= 5
            out.append(chr(bits + 63))
        before = now
    return "".join(out)


# --- Heights ---------------------------------------------------------------

class Heights:
    """Elevation files of one degree, such as N44W072. `read` returns the
    bytes of one, or None."""

    def __init__(self, read, keeps=6):
        self.read, self.keeps, self.open = read, keeps, collections.OrderedDict()

    def tile(self, south, west):
        key = (south, west)
        if key not in self.open:
            data = self.read(south, west)
            values = None
            if data:
                values = array.array("h")
                values.frombytes(data)
                values.byteswap()
            self.open[key] = values
            if len(self.open) > self.keeps:
                self.open.popitem(last=False)
        self.open.move_to_end(key)
        return self.open[key]

    def at(self, place):
        x, y = place
        south, west = math.floor(y), math.floor(x)
        values = self.tile(south, west)
        if values is None:
            return None
        side = math.isqrt(len(values))
        column, row = (x - west) * (side - 1), (south + 1 - y) * (side - 1)
        left, top = min(int(column), side - 2), min(int(row), side - 2)
        right, down = column - left, row - top
        near = [values[(top + j) * side + left + i] for j in (0, 1) for i in (0, 1)]
        if min(near) < -500:
            return None
        return ((near[0] * (1 - right) + near[1] * right) * (1 - down)
                + (near[2] * (1 - right) + near[3] * right) * down)


def evenly(line, step):
    """Places along a line every `step` meters, with both ends."""
    total = length(line)
    count = max(1, round(total / step))
    out, index, before = [line[0]], 0, 0.0
    size = meters(line[0], line[1])
    for number in range(1, count):
        target = total * number / count
        while before + size < target and index < len(line) - 2:
            before += size
            index += 1
            size = meters(line[index], line[index + 1])
        share = (target - before) / size if size else 0
        a, b = line[index], line[index + 1]
        out.append((a[0] + (b[0] - a[0]) * share, a[1] + (b[1] - a[1]) * share))
    return out + [line[-1]]


def smooth(values, reach):
    """A weighted average that keeps the first and last value in place."""
    out = []
    for index in range(len(values)):
        near = min(reach, index, len(values) - 1 - index)
        weights = [near + 1 - abs(offset) for offset in range(-near, near + 1)]
        out.append(sum(w * values[index + o] for w, o in zip(weights, range(-near, near + 1))) / sum(weights))
    return out


def climb(heights, least=5):
    """Meters up and down. Smaller bumps than `least` are map error."""
    up = down = direction = 0
    low = high = heights[0]
    for value in heights[1:]:
        if direction > 0 and value <= high:
            if high - value >= least:
                up += high - low
                direction, low = -1, value
        elif direction < 0 and value >= low:
            if value - low >= least:
                down += high - low
                direction, high = 1, value
        else:
            low = min(low, value) if direction <= 0 else low
            high = max(high, value) if direction >= 0 else high
            if direction == 0:
                direction = 1 if value - low >= least else -1 if high - value >= least else 0
    return (up + (high - low if direction > 0 else 0), down + (high - low if direction < 0 else 0))


def level(distance, up, tags=()):
    """1 easy, 2 moderate, 3 hard. The score is the one Shenandoah National
    Park uses: the square root of twice the climb in feet times the miles."""
    score = math.sqrt(2 * up / 0.3048 * distance / 1609.344)
    found = 1 if score < 50 else 2 if score < 100 else 3
    scrambles = {"demanding_mountain_hiking", "alpine_hiking", "demanding_alpine_hiking", "difficult_alpine_hiking"}
    return 3 if scrambles & set(tags) else found


# --- Where a trail is ------------------------------------------------------

def is_park(tags):
    return bool(tags.get("name")) and (
        tags.get("leisure") in ("park", "nature_reserve")
        or tags.get("boundary") in ("protected_area", "national_park") or tags.get("landuse") == "recreation_ground")


def rings(ways):
    """The outlines that ways make end to end. One with a gap is closed straight."""
    left, at = dict(enumerate(ways)), collections.defaultdict(set)
    for number, nodes in left.items():
        at[nodes[0][0]].add(number)
        at[nodes[-1][0]].add(number)
    out = []
    while left:
        ring = list(left.pop(min(left)))
        for _ in range(2):
            while ring[0][0] != ring[-1][0]:
                number = next((n for n in sorted(at[ring[-1][0]]) if n in left), None)
                if number is None:
                    break
                nodes = left.pop(number)
                ring += (nodes if nodes[0][0] == ring[-1][0] else nodes[::-1])[1:]
            ring.reverse()
        if ring[0][0] != ring[-1][0]:
            ring.append(ring[0])
        out.append([node[1:] for node in ring])
    return out


class Areas:
    """Parks by their outlines, and towns by their middle."""

    def __init__(self, ways, relations, towns):
        self.parks, self.towns = [], [(place, name) for place, name in towns]
        for tags, nodes in ways.values():
            if is_park(tags) and nodes[0][0] == nodes[-1][0]:
                self.add(tags["name"], [[node[1:] for node in nodes]])
        for tags, members in relations.values():
            listed = [i for kind, i, role in members if kind == "w"]
            inside = [ways[i][1] for i in listed if i in ways]
            # An outline that crosses the state line is closed along it.
            if is_park(tags) and inside and len(inside) * 2 >= len(listed):
                self.add(tags["name"], rings(inside))
        self.parks.sort(key=lambda park: park[0])

    def add(self, name, outline):
        xs, ys = [x for ring in outline for x, _ in ring], [y for ring in outline for _, y in ring]
        box = (min(xs), min(ys), max(xs), max(ys))
        self.parks.append(((box[2] - box[0]) * (box[3] - box[1]), box, outline, name))

    def name(self, line):
        """The smallest park around most of a trail, or else the nearest town."""
        spots = [line[len(line) * share // 4 - (share == 4)] for share in range(5)]
        for _, box, outline, name in self.parks:
            inside = sum(self.holds(box, outline, spot) for spot in spots)
            if inside >= 3:
                return name
        middle = line[len(line) // 2]
        near = min(((meters(place, middle), name) for place, name in self.towns), default=(math.inf, None))
        return near[1] if near[0] < 50_000 else None

    @staticmethod
    def holds(box, outline, spot):
        x, y = spot
        if not (box[0] <= x <= box[2] and box[1] <= y <= box[3]):
            return False
        inside = False
        for ring in outline:
            for (ax, ay), (bx, by) in zip(ring, ring[1:]):
                if (ay > y) != (by > y) and x < (bx - ax) * (y - ay) / (by - ay) + ax:
                    inside = not inside
        return inside


# --- The list --------------------------------------------------------------

def plain(name):
    return re.sub(r"[^a-z0-9]+", " ", name.casefold()).strip()


def network(ways, roads=False):
    """Every path that people may walk, for finding the way between two places.
    With `roads`, also along those."""
    kinds = WALKABLE | ROADS if roads else WALKABLE
    return Graph([nodes for tags, nodes in ways.values() if tags.get("highway") in kinds and is_open(tags)
                  and (roads or tags.get("footway") != "sidewalk") and tags.get("service") != "driveway"])


def cut_everywhere(graph, numbers, step=30):
    """The same paths with a stop at every bend and every `step` meters, so that
    a way can begin anywhere. Graphs that share `numbers` share their stops."""
    fine = Graph([])
    fine.places = dict(graph.places)
    for _, _, piece, _ in graph.edges:
        for a, b in zip(piece, piece[1:]):
            # The same stops whichever way the path is drawn.
            low, high = min(a, b), max(a, b)
            start, end = fine.places[low], fine.places[high]
            count, stops = max(1, math.ceil(meters(start, end) / step)), [low]
            for index in range(1, count):
                stop = numbers.setdefault((low, high, index), -1 - len(numbers))
                fine.places[stop] = tuple(p + (q - p) * index / count for p, q in zip(start, end))
                stops.append(stop)
            for one, other in zip(stops, stops[1:] + [high]):
                fine.add([one, other])
    return fine


def found_trails(ways, relations, links):
    """(id, name, scales, main line, side lines) for each trail, as places.
    `links` is the network that may join their parts."""
    groups, names = collections.defaultdict(set), collections.defaultdict(collections.Counter)
    for number, (tags, members) in relations.items():
        name = tags.get("name", "")
        if tags.get("route") not in ("hiking", "foot", "walking") or tags.get("type") != "route" or not plain(name):
            continue
        # Other ways to the same place would make it a web.
        listed = [(i, role) for kind, i, role in members if kind == "w"]
        inside = {i for i, role in listed if i in ways and is_open(ways[i][0])
                  and role not in ("alternative", "alternate", "excursion", "approach", "connection")}
        # Most of it is in another state.
        if len(inside) * 2 < len(listed):
            continue
        groups[plain(name)] |= inside
        names[plain(name)][name] += len(inside)
    for number, (tags, _) in ways.items():
        if is_trail(tags) and plain(tags["name"]):
            groups[plain(tags["name"])].add(number)
            names[plain(tags["name"])][tags["name"]] += 1

    out = {}
    for key, members in sorted(groups.items()):
        graph = Graph([ways[way][1] for way in sorted(members)])
        for part in graph.join(links, SHARED_COMMON if COMMON_NAME.match(key) else SHARED):
            line, sides = graph.main(part)
            if len(line) < 2:
                continue
            here = [way for way in members if any(node[0] in part for node in ways[way][1])]
            scales = {ways[way][0]["sac_scale"] for way in here if "sac_scale" in ways[way][0]}
            place = lambda nodes: [graph.places[node] for node in nodes]
            # The name is part of it, because two trails can share a path.
            trail = (f"w{min(here)}-{key.replace(' ', '-')}", names[key].most_common(1)[0][0], scales,
                     place(line), [place(side) for side in sides])
            # A route over the same paths under another name, such as for skiing.
            # The name on the paths themselves is the one on the signs.
            signed = sum(plain(ways[way][0].get("name", "")) == key for way in here)
            if signed >= out.get(frozenset(here), (0,))[0]:
                out[frozenset(here)] = (signed, trail)
    return [trail for _, trail in out.values()]


def scales(ways):
    """How hard the ways with a hiking scale are, by the two ends of each piece."""
    return {frozenset((a[0], b[0])): tags["sac_scale"] for tags, nodes in ways.values() if "sac_scale" in tags
            for a, b in zip(nodes, nodes[1:])}


def described(trail, heights, areas, turns=True):
    """What the app shows about a trail. None when it is too short.
    `turns` lets it begin at the lower end."""
    key, name, scales, line, sides = trail
    distance = length(line)
    if distance < SHORTEST:
        return None
    is_loop = meters(line[0], line[-1]) < 30 and distance > 500
    entry = {"id": key, "name": name, "where": areas.name(line), "meters": round(distance), "loop": is_loop}
    found = [heights.at(place) for place in evenly(line, STEP)]
    if None not in found:
        # The elevation model is coarser than a trail on a slope is wide.
        ground = smooth(found, 4)
        if turns and not is_loop and ground[0] > ground[-1]:
            line, ground = line[::-1], ground[::-1]
        up, down = climb(ground)
        count = min(MOST_SAMPLES, max(SAMPLES, round(distance / 1000)))
        samples = [ground[round(i * (len(ground) - 1) / (count - 1))] for i in range(count)] if len(ground) > count else ground
        # There and back, unless it comes back by itself.
        entry |= {
            "up": round(up), "down": round(down), "heights": [round(value) for value in samples],
            "level": level(distance if is_loop else 2 * distance, up if is_loop else up + down, scales),
        }
    entry["line"] = packed(simplified(line, 4))
    if sides:
        entry["sides"] = [packed(simplified(side, 4)) for side in sides if length(side) > 30]
    return entry
