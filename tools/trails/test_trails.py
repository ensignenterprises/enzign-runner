"""Run with: python3 -m unittest discover tools/trails"""
import array
import contextlib
import datetime
import io
import json
import os
import pathlib
import subprocess
import tempfile
import time
import unittest
import unittest.mock
import urllib.error

import build
import draw
import hikes
import publish
import trails

DEGREE = 111_195


def place(east, north):
    """Meters from a made-up spot on the equator, where degrees are square."""
    return east / DEGREE, north / DEGREE


def way(first, *places, **tags):
    nodes = [(first + index if not isinstance(at, tuple) or len(at) == 2 else at[2], *place(*at[:2])) for index, at in enumerate(places)]
    return {"highway": "path", **{key.replace("__", ":"): value for key, value in tags.items()}}, nodes


def names(ways, relations=None):
    found = trails.found_trails(ways, relations or {}, trails.network(ways, roads=True))
    return sorted((name, round(trails.length(line)), len(sides)) for _, name, _, line, sides in found)


class Reading(unittest.TestCase):
    def test_reads_opl(self):
        ways, relations = trails.read_opl([
            "n1 v1 x1 y1\n",
            "w5 v1 dV Thighway=path,name=Eagle%20%Peak Nn1x-71.5y44.25,n2x-71.6y44.5,n3xy\n",
            "r7 v1 dV Ttype=route,route=hiking Mw5@,n1@start%2c%,w6@alternate\n",
        ])
        self.assertEqual(ways, {5: ({"highway": "path", "name": "Eagle Peak"}, [(1, -71.5, 44.25), (2, -71.6, 44.5)])})
        self.assertEqual(relations[7][1], [("w", 5, ""), ("n", 1, "start,"), ("w", 6, "alternate")])

    def test_keeps_trails_and_leaves_out_the_rest(self):
        def keeps(name="Ridge Trail", **tags):
            return trails.is_trail(way(1, (0, 0), (1, 0), name=name, **tags)[0])
        self.assertTrue(keeps())
        self.assertTrue(keeps("Old Mill Road", foot="designated"))
        for name in ["Reserve Street Trail", "Railroad Creek Trail", "Road to Mars", "Highway 12 Trail", "Beaten Path", "Eagle Peak"]:
            self.assertTrue(keeps(name), name)
        for name in ["Yogo Trail", "Dodge Brook Road (Class A Trail)", "National Forest Development Road 1851 Trail"]:
            self.assertTrue(keeps(name) and keeps(name, highway="track"), name)
        self.assertTrue(keeps("Fish Creek Divide", highway="track", foot="yes"))
        for name in ["171st Avenue Southwest", "Old Mill Road (Class VI)", "National Forest Development Road 7205", "Forest Service Road 2401A",
                     "FS 4019", "FSR 78000", "#2144", "73468", "County Road 118", "Jeep Trail", "Old B&M Railroad", "Milwaukee Road Railroad Grade",
                     "Ex Milwaukee Road ROW", "Road 16457", "3rd Street North"]:
            self.assertFalse(keeps(name), name)
        self.assertFalse(keeps("Fish Creek Divide", highway="track"))
        # OpenStreetMap allows 255 letters, and none of them may stall the build.
        started = time.perf_counter()
        for part in [" (a)", " 1", " n", " road", " forest road 1", "("]:
            keeps("Road" + part * 60 + " x")
            keeps("Forest" + part * 60 + " x")
        self.assertLess(time.perf_counter() - started, 0.5)
        self.assertTrue(keeps(access="private", foot="yes"))
        # The East Rosebud Trail asks for a permit, and is open.
        self.assertTrue(keeps(access="permit", motor_vehicle="no"))
        self.assertFalse(keeps(access="permit", motor_vehicle="no", foot="no"))
        for tags in [{"access": "permit"}, {"access": "permit", "motorcycle": "yes"}, {"foot": "permit", "motor_vehicle": "no"}]:
            self.assertFalse(keeps(**tags), tags)
        self.assertFalse(keeps("Gate 13", access="permit", motor_vehicle="no"))
        self.assertFalse(keeps("Range Trail", highway="service", access="permit", motor_vehicle="no"))
        self.assertTrue(keeps(snowmobile="designated", foot="yes"))
        # Trails that are skied in winter, but not the runs of a ski area.
        self.assertTrue(keeps("Bozeman Creek Trail", piste__type="nordic", piste__grooming="classic;skating"))
        self.assertTrue(keeps("New World Gulch", piste__type="skitour"))
        for name, tags in [
            ("Down River Loop", {"piste__type": "nordic"}), ("Avalanche Brook Ski Trail", {"piste__type": "nordic"}),
            ("Mudgetts Pond Trail", {"piste__type": "nordic", "highway": "track"}),
            ("Old Mill Road", {"highway": "track"}), ("Corridor 18", {}), ("Ridge Trail", {"access": "private"}),
            ("Ridge Trail", {"foot": "no"}), ("Ridge Trail", {"footway": "sidewalk"}), ("Ridge Trail", {"golf": "cartpath"}),
            ("Ridge Trail", {"snowmobile": "designated"}), ("Ridge Trail", {"piste__type": "downhill"}), ("", {}),
        ]:
            self.assertFalse(keeps(name, **tags), (name, tags))

    def test_reads_an_outline(self):
        text = "none\n1\n 1 2\n 3 4\n 1 2\nEND\n!2\n 9 9\nEND\nEND\n"
        self.assertEqual(build.outline(text), [[(1, 2), (3, 4), (1, 2)]])


class Joining(unittest.TestCase):
    def test_puts_the_pieces_of_a_trail_in_order(self):
        ways = {
            1: way(10, (1000, 0, 2), (2000, 0, 3), name="Ridge Trail"),
            2: way(20, (3000, 0, 4), (2000, 0, 3), name="Ridge trail"),
            # Along a road for a bit.
            3: way(30, (3100, 0, 5), (4000, 0), name="Ridge Trail"),
            5: way(50, (3000, 0, 4), (3100, 0, 5), highway="residential"),
            # The same name far away is another trail.
            4: way(40, (90_000, 0), (91_000, 0), name="Ridge Trail"),
        }
        self.assertEqual(names(ways), [("Ridge Trail", 1000, 0), ("Ridge Trail", 3000, 0)])

    def test_crosses_a_highway_but_no_motorway(self):
        trunk = {"highway": "trunk"}
        for tags, joins in [(trunk, True), ({"highway": "trunk_link"}, True), ({"highway": "motorway"}, False), (trunk | {"foot": "no"}, False),
                            (trunk | {"motorroad": "yes"}, False), (trunk | {"motorroad": "yes", "foot": "yes"}, True)]:
            ways = {1: way(10, (0, 0, 1), (1000, 0, 2), name="Pond Trail"), 2: way(20, (1060, 0, 3), (2000, 0, 4), name="Pond Trail"),
                    3: way(30, (1000, 0, 2), (1060, 0, 3), **tags)}
            graph = trails.network(ways, roads=True)
            self.assertEqual(4 in graph.search(1)[0], joins, tags)

    def test_never_makes_up_a_way(self):
        ways = {1: way(10, (0, 0), (2000, 0, 1), name="Ridge Trail"), 2: way(20, (2060, 0, 2), (4000, 0), name="Ridge Trail")}
        apart = [("Ridge Trail", 1940, 0), ("Ridge Trail", 2000, 0)]
        self.assertEqual(names(ways), apart)
        for tags in [{"access": "private"}, {"foot": "no"}, {"highway": "service", "service": "driveway"}, {"highway": "motorway"}]:
            self.assertEqual(names(ways | {3: way(30, (2000, 0, 1), (2060, 0, 2), **tags)}), apart, tags)
        # Around it on a public path.
        around = way(40, (2000, 0, 1), (2030, 40), (2060, 0, 2))
        self.assertEqual(names(ways | {4: around}), [("Ridge Trail", 4040, 0)])
        # Two ends that were meant to meet.
        ways[2] = way(20, (2010, 0, 2), (4000, 0), name="Ridge Trail")
        self.assertEqual(names(ways), [("Ridge Trail", 4000, 0)])

    def test_follows_the_trail_that_carries_it(self):
        ways = {
            1: way(10, (0, 0), (2000, 0, 1), name="Ridge Trail"),
            2: way(20, (2000, 0, 1), (2500, 0, 2), name="Creek Trail"),
            3: way(30, (2500, 0, 2), (5000, 0), name="Ridge Trail"),
        }
        self.assertIn(("Ridge Trail", 5000, 0), names(ways))
        # Many forests have a blue trail, so two of them stay apart.
        for tags, _ in ways.values():
            tags["name"] = tags["name"].replace("Ridge", "Blue")
        self.assertEqual([one for one in names(ways) if one[0] == "Blue Trail"], [("Blue Trail", 2000, 0), ("Blue Trail", 2500, 0)])

    def test_the_main_line_leaves_side_ways_out(self):
        ways = {
            1: way(10, (0, 0), (1000, 0, 1), name="Peak Trail"), 2: way(20, (1000, 0, 1), (3000, 0), name="Peak Trail"),
            3: way(30, (1000, 0, 1), (1000, 200), name="Peak Trail"),
        }
        self.assertEqual(names(ways), [("Peak Trail", 3000, 1)])

    def test_a_loop_comes_back(self):
        ways = {1: way(10, (0, 0, 1), (1000, 0), (1000, 1000), (0, 1000), (0, 0, 1), name="Lake Loop")}
        (_, _, _, line, _), = trails.found_trails(ways, {}, trails.network(ways, roads=True))
        self.assertEqual(line[0], line[-1])
        self.assertEqual(round(trails.length(line)), 4000)

    def test_a_route_names_paths_that_have_none(self):
        ways = {1: way(10, (0, 0), (1000, 0, 1)), 2: way(20, (1000, 0, 1), (2000, 0)), 3: way(30, (1000, 0, 1), (1000, 900))}
        route = ({"type": "route", "route": "hiking", "name": "Two Ponds"}, [("w", 1, ""), ("w", 2, ""), ("w", 3, "alternative")])
        self.assertEqual(names(ways, {9: route}), [("Two Ponds", 2000, 0)])
        # Most of it is in another state.
        away = (route[0], route[1][:1] + [("w", 50, ""), ("w", 51, "")])
        self.assertEqual(names(ways, {9: away}), [])


    def test_two_names_for_the_same_paths(self):
        ways = {1: way(10, (0, 0), (1000, 0, 1), name="Ledge Trail"), 2: way(20, (1000, 0, 1), (2000, 0), name="Ledge Trail"),
                3: way(30, (2000, 0, 20), (4000, 0), name="Falls Trail")}
        ski = ({"type": "route", "route": "hiking", "name": "Ledge X-C"}, [("w", 1, ""), ("w", 2, "")])
        both = ({"type": "route", "route": "hiking", "name": "Grand Traverse"}, [("w", 1, ""), ("w", 2, ""), ("w", 3, "")])
        found = trails.found_trails(ways, {8: ski, 9: both}, trails.network(ways, roads=True))
        self.assertEqual({name for _, name, *_ in found}, {"Ledge Trail", "Falls Trail", "Grand Traverse"})
        self.assertEqual(len({key for key, *_ in found}), 3)


class Measuring(unittest.TestCase):
    def test_climb_ignores_small_bumps(self):
        self.assertEqual(trails.climb([100, 150, 148, 200, 120]), (100, 80))
        self.assertEqual(trails.climb([100, 102, 99, 101, 100]), (0, 0))
        self.assertEqual(trails.climb([200, 100, 103, 160]), (60, 100))

    def test_reads_heights_between_points(self):
        # Rises a meter with each column, on a coarse grid of one degree.
        side = 11
        values = array.array("h", [column for _ in range(side) for column in range(side)])
        values.byteswap()
        heights = trails.Heights(lambda south, west: values.tobytes() if (south, west) == (44, -72) else None)
        self.assertAlmostEqual(heights.at((-71.75, 44.5)), 2.5)
        self.assertIsNone(heights.at((-70.5, 44.5)))

    def test_describes_a_trail(self):
        class Slope:
            def at(self, place):
                return 1000 - place[0] * DEGREE / 10
        areas = trails.Areas({}, {}, [(place(0, 5000), "Near"), (place(0, 90_000), "Far")])
        line = [place(0, 0), place(3000, 0)]
        entry = trails.described(("w1", "Slope Trail", set(), line, []), Slope(), areas)
        self.assertEqual((entry["meters"], entry["up"], entry["down"], entry["where"], entry["loop"]), (3000, 300, 0, "Near", False))
        # It starts at the lower end.
        self.assertLess(entry["heights"][0], entry["heights"][-1])
        self.assertEqual(entry["level"], 2)
        self.assertEqual(trails.described(("w1", "Slope Trail", {"alpine_hiking"}, line, []), Slope(), areas)["level"], 3)
        # Not too long for the list, and with enough heights to show its mountains.
        far = trails.described(("w1", "Long Trail", set(), [place(0, 0), place(200_000, 0)], []), Slope(), areas)
        self.assertEqual((far["meters"], len(far["heights"])), (200_000, 200))
        self.assertIsNone(trails.described(("w1", "Short", set(), [place(0, 0), place(100, 0)], []), Slope(), areas))

    def test_a_park_that_crosses_the_state_line_is_closed(self):
        park = {"leisure": "nature_reserve", "name": "Big Woods"}
        ways = {1: ({}, [(1, *place(0, 0)), (2, *place(9000, 0)), (3, *place(9000, 9000))]), 2: ({}, [(4, *place(0, 9000)), (1, *place(0, 0))])}
        areas = trails.Areas(ways, {5: (park, [("w", 1, "outer"), ("w", 2, "outer"), ("w", 3, "outer")])}, [])
        self.assertEqual(areas.name([place(4000 + step, 3000) for step in range(5)]), "Big Woods")
        self.assertIsNone(areas.name([place(20_000 + step, 3000) for step in range(5)]))

    def test_packs_lines_like_everyone_else(self):
        # The example from Google's documentation.
        self.assertEqual(trails.packed([(-120.2, 38.5), (-120.95, 40.7), (-126.453, 43.252)]), "_p~iF~ps|U_ulLnnqC_mqNvxq`@")


class Hikes(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = pathlib.Path(folder.name)
        ways = {
            1: way(10, (0, 0, 1), (1000, 0, 2), name="Creek Trail"), 2: way(20, (1000, 0, 2), (1000, 1000, 3)),
            3: way(30, (1000, 1000, 3), (0, 1000), (0, 0, 1)), 4: way(40, (5000, 0), (6000, 0)),
        }
        # A street from someone's door to the creek.
        ways[5] = way(50, (0, -900), (0, 0, 1), highway="residential")
        self.paths, self.links = trails.network(ways), trails.network(ways, roads=True)

    def write(self, line, properties=None, **change):
        shape = {"type": "LineString", "coordinates": [list(place(*point)) for point in line]}
        data = {"type": "Feature", "properties": properties or {"name": "Square Loop"}, "geometry": shape} | change
        (self.folder / "square-loop.geojson").write_text(json.dumps(data))

    def entries(self):
        return self.build()[:2]

    def build(self, mapped=(), scales=None):
        class Flat:
            def at(self, place):
                return 100
        return hikes.entries(self.folder, "us/x", self.paths, self.links, Flat(), trails.Areas({}, {}, []), mapped, scales)

    def test_follows_mapped_paths_and_not_the_points_given(self):
        # Up to 40 m off, as a recording would be.
        self.write([(5, 30), (990, -40), (1030, 980), (20, 1010), (0, 20)], {"name": "Square Loop", "notes": "Bring water."})
        (entry,), problems = self.entries()
        self.assertEqual(problems, [])
        self.assertEqual((entry["id"], entry["meters"], entry["loop"], entry["notes"]), ("us/x/square-loop", 4000, True, "Bring water."))
        self.assertEqual(entry["line"], trails.packed([place(*at) for at in [(0, 0), (1000, 0), (1000, 1000), (0, 1000), (0, 0)]]))

    def test_takes_the_place_of_a_piece_with_its_name(self):
        creek = [place(0, 0), place(1000, 0)]
        piece = ("w1-creek-trail", "Creek 'Trail'", set(), creek, [])
        self.write([(0, 0), (1000, 0), (1000, 1000)], {"name": "Creek Trail"})
        self.assertEqual(self.build([piece])[2], {"w1-creek-trail"})
        self.assertEqual(self.build([("w1", "Creek Trail", set(), creek[::-1], [])])[2], {"w1"})
        # Another name, the same name elsewhere, a side path that the hike leaves
        # out, and a loop that it goes to every corner of but not all the way around.
        loop = [place(*at) for at in [(0, 0), (1000, 0), (1000, 1000), (0, 1000), (0, 0)]]
        self.write([(0, 0), (1000, 0), (1000, 1000), (0, 1000)], {"name": "Creek Trail"})
        for other in [("w1", "Steep Trail", set(), creek, []), ("w1", "Creek Trail", set(), [place(5000, 0), place(6000, 0)], []),
                      ("w1", "Creek Trail", set(), creek, [[place(0, 0), place(0, 1000)]]), ("w1", "Creek Trail", set(), loop, [])]:
            self.assertEqual(self.build([other])[2], set())

    def test_can_turn_in_the_middle_of_a_straight_path(self):
        self.write([(0, 0), (510, 10), (0, 5)])
        (entry,), problems = self.entries()
        self.assertEqual(problems, [])
        self.assertAlmostEqual(entry["meters"], 1020, delta=30)

    def test_another_path_close_by_changes_nothing(self):
        # It ends 30 m from the middle of the creek trail and leads nowhere.
        self.paths, self.links = [trails.network({
            1: way(10, (0, 0, 1), (1000, 0, 2)), 2: way(20, (500, 30), (500, 900)),
        }, roads=roads) for roads in (False, True)]
        self.write([(0, 0), (500, 5), (1000, 0)])
        (entry,), problems = self.entries()
        self.assertEqual((problems, entry["meters"]), ([], 1000))

    def test_cuts_up_only_the_paths_around_a_hike(self):
        ways = {1: way(10, (0, 0, 1), (1000, 0, 2)), 2: way(20, (90_000, 0), (99_000, 0)),
                # Passes by, with no point close to the hike.
                3: way(30, (500, -60_000), (500, 60_000))}
        network = trails.network(ways)
        self.assertEqual({edge[2][0] for edge in hikes.around(network, [[place(0, 0), place(1000, 0)]]).edges}, {1, 30})

    def test_leaves_out_what_is_not_on_a_path(self):
        self.write([(0, 0), (1000, 0), (1000, -400)])
        found, problems = self.entries()
        self.assertEqual(found, [])
        self.assertIn("from any mapped path", problems[0])
        self.write([(0, 0), (1000, 0), (5000, 0)])
        self.assertIn("no mapped path leads on", self.entries()[1][0])
        self.write([(0, 0), (50_000, 0)])
        self.assertIn("far from any mapped path", self.entries()[1][0])

    def test_leaves_out_the_way_from_home(self):
        self.write([(0, -900), (0, 0), (1000, 0)])
        found, problems = self.entries()
        self.assertEqual(found, [])
        self.assertRegex(problems[0], "from any mapped path")

    def test_refuses_anything_from_a_recording(self):
        line = [(0, 0), (1000, 0)]
        for change in [
            {"properties": {"name": "Loop", "time": "2026-12-27T10:00:00Z"}}, {"bbox": [0, 0, 1, 1]}, {"type": "FeatureCollection"},
            {"properties": {"name": "x"}}, {"properties": {"name": "See www.example.com"}}, {"properties": {"name": "Loop", "notes": "a" * 501}},
            {"geometry": {"type": "LineString", "coordinates": [[0, 0, 120], [0.01, 0, 121]]}},
            {"geometry": {"type": "LineString", "coordinates": [[0, 0], [0, float("nan")]]}},
            {"geometry": {"type": "LineString", "coordinates": [[0, 0], [500, 0]]}}, {"geometry": {"type": "LineString", "coordinates": [[0, 0], [100, 0]]}},
            {"geometry": {"type": "Point", "coordinates": [0, 0]}},
        ]:
            self.write(line, **change)
            with self.assertRaises(ValueError, msg=str(change)):
                hikes.read(self.folder / "square-loop.geojson")

    def test_the_hikes_in_the_repo_are_fine(self):
        self.assertEqual(hikes.main(), 0)


    def test_a_scramble_is_never_easy(self):
        ways = {1: way(10, (0, 0, 1), (1000, 0, 2), sac_scale="alpine_hiking"), 2: way(20, (1000, 0, 2), (2000, 0, 3))}
        self.paths = self.links = trails.network(ways)
        # Also between two points of the map, where the hike has none of its own.
        for line, level in [([(0, 0), (1500, 0)], 3), ([(120, 0), (900, 0)], 3), ([(1000, 0), (2000, 0)], 1)]:
            self.write(line)
            self.assertEqual(self.build(scales=trails.scales(ways))[0][0]["level"], level)


class Drawing(unittest.TestCase):
    """A square with a lake, a road along its south side, and a summit off it."""

    def setUp(self):
        ways = {
            1: way(10, (0, 0, 1), (1000, 0, 2), name="South Trail"), 2: way(20, (1000, 0, 2), (1000, 1000, 3), name="East Trail"),
            3: way(30, (1000, 1000, 3), (0, 1000, 4), name="North Trail"), 4: way(40, (0, 1000, 4), (0, 0, 1), name="West Trail"),
            5: way(50, (1000, 1000, 3), (1500, 1500), (2000, 1600), name="Summit Trail", sac_scale="alpine_hiking"),
            6: way(60, (-900, -10), (0, -10), (1000, -10), highway="residential", name="South Street"), 7: way(70, (0, 0, 1), (0, -10, 61)),
        }
        self.atlas = draw.Atlas(ways, {})
        spot = lambda *at: [place(*at)]
        self.places = [("trailhead", "Square", spot(5, 5)), ("lake", "Round Lake", spot(1100, 1000) + spot(1020, 1000)),
                       ("lake", "Round Lake", spot(90_000, 0)), ("peak", "Big Peak", spot(2010, 1600)), ("peak", "Far Peak", spot(2000, 2000)),
                       ("trail", "North Trail", spot(500, 1000)), ("trail", "West Trail", spot(0, 500)),
                       ("trail", "East Trail", spot(1000, 500))]

    def draw(self, *stops, **more):
        class Flat:
            def at(self, place):
                return 100
        spots = draw.chosen(self.places, stops)
        return draw.drawn(self.atlas, {"name": "Big Hike", "stops": stops} | more, spots, Flat(), trails.Areas({}, {}, []))

    def test_combines_trails_and_finds_them_again(self):
        feature, entry, along, warnings = self.draw("Square", "trail: West Trail", "lake: Round Lake", "Big Peak", miles=2.0)
        self.assertEqual(([name for name, _ in along], warnings), (["West Trail", "North Trail", "Summit Trail"], []))
        self.assertAlmostEqual(entry["meters"], 2000 + 707 + 510, delta=5)
        self.assertEqual(entry["level"], 3)
        # What build.py makes of the file.
        with tempfile.TemporaryDirectory() as folder:
            file = pathlib.Path(folder) / "big-hike.geojson"
            file.write_text(draw.written(feature))
            (again,), problems, _ = hikes.entries(file.parent, "us/x", self.atlas.paths, self.atlas.links, unittest.mock.Mock(at=lambda _: 100),
                                                  trails.Areas({}, {}, []))
        self.assertEqual((problems, again["line"]), ([], entry["line"]))

    def test_a_loop_comes_back_to_its_start(self):
        _, entry, along, _ = self.draw("Square", "trail: West Trail", "Round Lake", "Square")
        self.assertTrue(entry["loop"])
        self.assertAlmostEqual(entry["meters"], 4000, delta=5)

    def test_goes_the_way_of_its_stops_when_another_is_as_long(self):
        for stop, name in [("trail: West Trail", "West Trail"), ("trail: East Trail", "East Trail")]:
            feature, _, along, _ = self.draw("Square", stop, "Round Lake")
            self.assertIn(name, [name for name, _ in along])
            self.assertEqual(len(feature["geometry"]["coordinates"]), 3)

    def test_never_goes_to_a_summit_without_a_path(self):
        with self.assertRaisesRegex(ValueError, "no mapped path comes close to Far Peak"):
            self.draw("Square", "Far Peak")

    def test_says_what_looks_wrong(self):
        self.assertIn("instead of 5", self.draw("Square", "Round Lake", miles=5)[3][0])
        self.assertEqual(self.draw("trail: West Trail", "Square", "trail: West Trail")[3], ["0.3 mi of the loop go back over the same path"])
        self.assertIn("the list already has it as 'Summit Trail'", self.draw("Round Lake", "Big Peak")[3])
        with self.assertRaisesRegex(ValueError, "nothing is called 'Nowhere'"):
            self.draw("Square", "Nowhere")
        with self.assertRaisesRegex(ValueError, "is none of"):
            self.draw("Square", "hill: Big Peak")

    def test_reads_places_with_all_their_names(self):
        lines = ["n1 v1 Tnatural=peak,name=Big%20%Peak,alt_name=Old%20%Peak;Bigger x1.0 y2.0", "n2 v1 Tshop=yes,name=Shop x1.0 y2.0",
                 "n3 v1 Tmountain_pass=yes,name=High%20%Pass x1.0 y2.0", "w5 v1 T Nn1x1.0y2.0,n2x1.5y2.0", "r7 v1 Tnatural=water,name=Lake Mw5@outer"]
        self.assertEqual(sorted((kind, name, len(outline)) for kind, name, outline in draw.read_places(lines)),
                         [("lake", "Lake", 2), ("pass", "High Pass", 1), ("peak", "Big Peak", 1), ("peak", "Bigger", 1), ("peak", "Old Peak", 1)])

    def test_finds_where_a_trail_starts(self):
        lines = ["w1 v1 Thighway=path,name=Creek%20%Trail Nn1x0.0y0.0,n2x0.01y0.0", "w2 v1 Thighway=path,name=Creek%20%Trail Nn2x0.01y0.0,n3x0.02y0.0",
                 "w3 v1 Thighway=service Nn8x0.0y0.0005,n9x-0.01y0.0005", "w4 v1 Thighway=track Nn6x0.01y0.0,n7x0.01y0.01"]
        found = list(draw.read_trails(lambda: lines))
        self.assertEqual([one for one in found if one[0] == "start"], [("start", "Creek Trail", [(0.0, 0.0)])])
        self.assertEqual([name for kind, name, _ in found if kind == "trail"], ["Creek Trail"])


class Downloading(unittest.TestCase):
    def setUp(self):
        for name in ("time.sleep", "build.addresses"):
            patch = unittest.mock.patch(name)
            patch.start()
            self.addCleanup(patch.stop)
        self.errors = io.StringIO()
        self.enterContext(contextlib.redirect_stderr(self.errors))

    def test_tries_again_when_the_host_is_away(self):
        work = unittest.mock.Mock(side_effect=[urllib.error.URLError("refused"), urllib.error.HTTPError("", 503, "busy", {}, None), "file"])
        self.assertEqual(build.patiently(work, "https://x.org/a"), "file")
        self.assertEqual(self.errors.getvalue().count("Trying again"), 2)

    def test_gives_up_in_the_end_and_at_once_when_it_is_not_there(self):
        away = unittest.mock.Mock(side_effect=urllib.error.URLError("refused"))
        with self.assertRaises(urllib.error.URLError):
            build.patiently(away, "https://x.org/a")
        self.assertEqual(away.call_count, len(build.WAITS) + 1)
        gone = unittest.mock.Mock(side_effect=urllib.error.HTTPError("", 404, "gone", {}, None))
        with self.assertRaises(urllib.error.HTTPError):
            build.patiently(gone, "https://x.org/a")
        self.assertEqual(gone.call_count, 1)

    def test_a_map_that_is_gone_stops_at_once(self):
        failed = subprocess.CalledProcessError(1, "pmtiles")
        with unittest.mock.patch("build.run", side_effect=failed) as run, unittest.mock.patch("build.ask") as ask:
            ask.side_effect = urllib.error.HTTPError("", 404, "gone", {}, None)
            with self.assertRaises(urllib.error.HTTPError):
                build.cut_map("https://x.org/a", pathlib.Path())
            self.assertEqual(run.call_count, 1)
            ask.side_effect, run.side_effect = None, [failed, None]
            build.cut_map("https://x.org/a", pathlib.Path())
            # Busy is not the same as not there.
            ask.side_effect = urllib.error.HTTPError("", 503, "busy", {}, None)
            with self.assertRaises(urllib.error.HTTPError):
                build.newest_world()

    def test_a_download_that_was_cut_off_is_not_kept(self):
        def answer(size):
            response = unittest.mock.MagicMock(headers={"Content-Length": "4"})
            response.__enter__.return_value = response
            response.read.side_effect = [b"abcd"[:size], b""]
            return response
        with tempfile.TemporaryDirectory() as folder, unittest.mock.patch("build.ask", side_effect=[answer(2), answer(4)]):
            self.assertEqual(build.fetch("https://x.org/a", pathlib.Path(folder) / "a").read_bytes(), b"abcd")


    def source(self, answers, end="-latest.osm.pbf", folder=None):
        """What build.source does when each host, or the end of an address, gives this
        error or text: the file, whether it is a copy, and the addresses it asked."""
        asked = []

        def answer(url, method="GET", timeout=120):
            asked.append(url)
            says = next((says for part, says in answers.items() if part in url), "")
            if isinstance(says, Exception):
                raise says
            response = unittest.mock.MagicMock(headers={})
            response.__enter__.return_value = response
            response.read.side_effect = [says.encode(), b""]
            return response
        file = folder / f"state{end.removeprefix('-latest')}"
        with unittest.mock.patch("build.ask", side_effect=answer):
            build.source("north-america/us/new-hampshire", end, file)
        return file.read_text(), build.copied(file).exists(), asked

    def test_takes_the_copy_when_the_host_is_away(self):
        def error(code):
            return urllib.error.HTTPError("", code, "", {}, None)
        host, copy, following = "geofabrik.de", "/us-new-hampshire", "/next-us-new-hampshire"
        refused, gone = urllib.error.URLError("refused"), error(404)

        def folder():
            return pathlib.Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.assertEqual(self.source({host: "new"}, folder=folder()),
                         ("new", False, ["https://download.geofabrik.de/north-america/us/new-hampshire-latest.osm.pbf"]))
        for away in [refused, error(503), TimeoutError(), ConnectionResetError()]:
            text, is_copy, asked = self.source({host: away, copy: "old"}, folder=folder())
            self.assertEqual((text, is_copy, asked[-1]), ("old", True, f"{build.COPIES}/us-new-hampshire.osm.pbf"), away)
        # Publishing stopped while it changed the names.
        self.assertEqual(self.source({host: refused, following: "next", copy: gone}, folder=folder())[:2], ("next", True))
        # A mistyped state, a new one without a copy, and a full disk.
        for answers, raised in [({host: gone, copy: "old"}, gone), ({host: refused, copy: gone, following: gone}, refused)]:
            with self.assertRaises(OSError) as caught:
                self.source(answers, folder=folder())
            self.assertIs(caught.exception, raised)
        full = OSError(28, "No space left on device")
        with self.assertRaises(OSError) as caught:
            self.source({host: full, copy: "old"}, folder=folder())
        self.assertIs(caught.exception, full)

    def test_waits_only_once_for_a_host_that_is_away(self):
        with tempfile.TemporaryDirectory() as folder:
            answers = {"geofabrik.de": urllib.error.URLError("refused"), "/us-new-hampshire": "old"}
            self.assertEqual(len(self.source(answers, folder=pathlib.Path(folder))[2]), 4)
            self.assertEqual(self.source(answers, ".poly", pathlib.Path(folder)), ("old", True, [f"{build.COPIES}/us-new-hampshire.poly"]))


class Publishing(unittest.TestCase):
    def test_keeps_other_states_and_the_newest_of_each(self):
        def state(name, made, file):
            return {"id": f"us/{name.lower()}", "name": name, "made": made, "trails": {"name": file}}
        there = [state("Vermont", "2026-12-02", "v2"), state("Maine", "2026-12-01", "m1")]
        here = [state("Maine", "2026-12-03", "m3"), state("Vermont", "2026-12-01", "v1"), state("Alaska", "2026-12-01", "a1")]
        self.assertEqual([one["trails"]["name"] for one in publish.merged(there, here)], ["a1", "m3", "v2"])
        self.assertEqual(publish.merged([], here[:1]), here[:1])

    def test_notices_when_many_trails_are_gone(self):
        def state(name, count):
            return {"id": f"us/{name.lower()}", "name": name, "count": count}
        there = [state("Maine", 1000), state("Vermont", 1000)]
        self.assertEqual(publish.shrunk(there, [state("Maine", 900), state("Alaska", 1)]), [])
        self.assertEqual(publish.shrunk(there, [state("Maine", 1100), state("Vermont", 899)]), ["Vermont would go from 1000 to 899 trails"])


class Release:
    """Stands in for GitHub. `breaks` is the command that fails, such as "PATCH"."""

    def __init__(self, files, breaks=None):
        self.files, self.breaks, self.parts, self.created = dict(files), breaks, set(), "2026-12-02T00:00:00Z"

    def __call__(self, *command):
        name = next((name for name in self.files if f"api/{name}" in command), None)
        if self.breaks in command or any(str(self.breaks) == pathlib.Path(part).name for part in command):
            raise subprocess.CalledProcessError(1, command)
        if "view" in command:
            return json.dumps({"assets": [{"name": name, "size": len(text), "apiUrl": f"api/{name}", "createdAt": self.created,
                                           "state": "starter" if name in self.parts else "uploaded"} for name, text in self.files.items()]})
        if "download" in command:
            (pathlib.Path(command[command.index("--dir") + 1]) / "catalog.json").write_text(self.files["catalog.json"])
        elif "list" in command:
            return "[]"
        elif "upload" in command:
            file = pathlib.Path(command[3])
            self.files[file.name] = file.read_text()
        elif "DELETE" in command:
            del self.files[name]
        elif "PATCH" in command:
            self.files[command[-1].removeprefix("name=")] = self.files.pop(name)
        return ""


class Replacing(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = pathlib.Path(folder.name)
        self.maine, self.vermont = self.state("Maine", 1), self.state("Vermont", 1)
        self.old = {"catalog.json": json.dumps({"regions": [self.maine, self.vermont]}), "Maine1.t": "list", "Maine1.m": "map",
                    "Vermont1.t": "list", "Vermont1.m": "map"}

    def state(self, name, made):
        for end, text in (("t", "list"), ("m", "map")):
            (self.folder / f"{name}{made}.{end}").write_text(text)
        return {"id": name, "name": name, "count": 10, "made": str(made),
                "trails": {"name": f"{name}{made}.t", "bytes": 4}, "map": {"name": f"{name}{made}.m", "bytes": 3}}

    def publish(self, release, *here):
        with unittest.mock.patch.object(publish, "gh", release), unittest.mock.patch("time.sleep"), contextlib.redirect_stdout(io.StringIO()):
            publish.publish(self.folder, list(here), build.VERSION)

    def made(self, release):
        return [state["made"] for state in json.loads(release.files["catalog.json"])["regions"]]

    def test_replaces_the_catalog_last(self):
        release = Release(self.old)
        self.publish(release, self.state("Maine", 2))
        self.assertEqual(self.made(release), ["2", "1"])
        self.assertNotIn("next-catalog.json", release.files)

    def test_a_failed_upload_changes_nothing(self):
        for breaks in ("Maine2.m", "next-catalog.json"):
            release = Release(self.old, breaks)
            with self.assertRaises(subprocess.CalledProcessError):
                self.publish(release, self.state("Maine", 2))
            self.assertEqual(self.made(release), ["1", "1"], breaks)

    def test_a_file_that_is_there_in_part_stops_it(self):
        release = Release(self.old)
        release.parts.add("Maine2.m")
        with self.assertRaises(SystemExit):
            self.publish(release, self.state("Maine", 2))
        self.assertEqual(self.made(release), ["1", "1"])

    def test_finishes_a_swap_that_was_cut_off(self):
        release = Release(self.old, "PATCH")
        with self.assertRaises(subprocess.CalledProcessError):
            self.publish(release, self.state("Maine", 2))
        self.assertNotIn("catalog.json", release.files)
        release.breaks = None
        # Before anything is built, which could fail too.
        with unittest.mock.patch.object(publish, "gh", release):
            self.assertEqual([state["name"] for state in publish.published()[1]], ["Maine", "Vermont"])
        self.assertEqual(self.made(release), ["2", "1"])
        self.publish(release, self.state("Vermont", 3))
        self.assertEqual(self.made(release), ["2", "3"])

    def test_never_starts_over_when_the_catalog_is_gone(self):
        del self.old["catalog.json"]
        with self.assertRaises(SystemExit):
            self.publish(Release(self.old), self.state("Maine", 2))
        release = Release({})
        self.publish(release, self.state("Maine", 2))
        self.assertEqual(self.made(release), ["2"])



class Keeping(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.work = pathlib.Path(folder.name)

    def download(self, name, text, day=3):
        """A file that was downloaded that day. The release has copies from day 2."""
        file = self.work / name
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text)
        at = datetime.datetime(2026, 12, day, 12, tzinfo=datetime.UTC).timestamp()
        os.utime(file, (at, at))
        return file

    def keep(self, release):
        with unittest.mock.patch.object(publish, "gh", release), unittest.mock.patch("time.sleep"), contextlib.redirect_stdout(io.StringIO()):
            publish.keep_copies(self.work)
        return release.files

    def test_keeps_the_newest_download_of_each_state(self):
        self.download("us-maine/20261201/state.osm.pbf", "old")
        self.download("us-maine/20261203/state.osm.pbf", "new")
        self.download("us-maine/20261203/state.poly", "edge")
        self.download("release/a.region.json", "{}")
        # A copy says nothing new.
        build.copied(self.download("us-vermont/20261203/state.osm.pbf", "copy")).touch()
        self.assertEqual(self.keep(Release({"us-maine.osm.pbf": "older"})), {"us-maine.osm.pbf": "new", "us-maine.poly": "edge"})
        self.assertTrue(build.COPIES.endswith(f"/{publish.REPO}/releases/download/{publish.SOURCES}"))

    def test_an_older_download_replaces_nothing(self):
        self.download("us-maine/20261201/state.osm.pbf", "old", day=1)
        self.assertEqual(self.keep(Release({"us-maine.osm.pbf": "newer"})), {"us-maine.osm.pbf": "newer"})

    def test_there_is_a_whole_copy_wherever_it_stops(self):
        self.download("us-maine/20261203/state.osm.pbf", "new")
        for breaks in ("next-us-maine.osm.pbf", "DELETE", "PATCH"):
            release = Release({"us-maine.osm.pbf": "old"}, breaks)
            with self.assertRaises(subprocess.CalledProcessError):
                self.keep(release)
            self.assertIn(release.files.get("us-maine.osm.pbf", release.files.get("next-us-maine.osm.pbf")), ("old", "new"))
            release.breaks = None
            self.assertIn(self.keep(release)["us-maine.osm.pbf"], ("old", "new"), breaks)
            self.assertNotIn("next-us-maine.osm.pbf" if breaks == "PATCH" else "", release.files)
        release = Release({"us-maine.osm.pbf": "old"})
        release.parts.add("next-us-maine.osm.pbf")
        with self.assertRaises(SystemExit):
            self.keep(release)
        self.assertEqual(release.files["us-maine.osm.pbf"], "old")


if __name__ == "__main__":
    unittest.main()
