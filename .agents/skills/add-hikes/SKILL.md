---
name: add-hikes
description: Add hikes to the app, such as a loop over several trails, a summit by its usual route, or all well-known hikes of a park or state. Use when someone asks to add, draw or combine hikes or trails, to add a state, or to fix a hike in trails/.
---

# Add hikes

The app lists every named trail in OpenStreetMap by itself. What it can't know is which
trails people combine into one hike. That is your part: find out which hikes a place has,
say which places each one passes, and check what comes out. Don't write coordinates by
hand. `tools/trails/draw.py` finds the way along mapped paths.

Everything runs from the top folder of the repo and needs Docker and Python 3.12. A state
is its path on download.geofabrik.de, such as `north-america/us/colorado`.

## 1. List the hikes

Work region by region: each national and state park, wilderness, mountain range and town.
For each, think of the loops, the summits by their usual routes, the lakes and waterfalls,
the ways from one trailhead to another, and the trips of several days. Asked for all hikes,
go on until every region is done, and say which ones you did.

- **Which hikes exist, and about how long they are,** is a fact that you may look up. Prefer
  the park, forest or land manager.
- **Never copy** a line, a GPX file, a description or a list from AllTrails, guidebooks,
  apps or other maps. Lines come only from OpenStreetMap, and words are your own.
- Leave out what is closed for good, private without permission, or not a path. Leave out
  climbs that need a rope.
- Skip a hike that is one trail the app has already. `draw.py` says so.

## 2. Write a plan

A JSON file outside the repo:

```json
[{"name": "Four Pass Loop", "miles": 26,
  "notes": "Four passes above 12,400 ft. Most people take two to four days.",
  "stops": ["lake: Maroon Lake", "pass: West Maroon Pass", "pass: Frigid Air Pass",
            "pass: Trail Rider Pass", "pass: Buckskin Pass", "lake: Maroon Lake"]}]
```

**`stops`** are the places it passes, in order. The tool goes the shortest way between them,
so add a stop wherever the hike goes another way. Find their names with

```sh
tools/trails/draw.py north-america/us/colorado --find "maroon"
```

| Stop | Means |
| --- | --- |
| `peak: Longs Peak`, `lake: The Loch`, `pass: …`, `waterfall: …`, `trailhead: …`, `parking: …`, `station: …`, `place: …` | A place on the map. Without a kind, any of them |
| `start: Herman Gulch Trail` | The end of that trail at a road, for a trailhead without a name |
| `trail: Lion Head Trail` | About the middle of that trail, to send the hike along it |
| `44.2580, -71.2533` | Latitude and longitude, within 75 m of a path. Take it from `--find`, never from memory |

**Direction:** begin at the trailhead. There and back is drawn one way, because the app
counts the way back itself. A loop ends with the stop it began with.

**`miles`** is the length that the land manager gives, for the line as you draw it: one way
for a hike there and back. It isn't saved. The tool compares it, which is the best sign of a
wrong turn, so don't take it from the tool's own answer.

**`name`** is what people call the hike. When several ways lead there, add the way: "Mount
Elbert by Black Cloud". No two hikes of a state have the same name.

**`notes`** are at most 500 letters, and may be left out. Say only what changes someone's
plan: a scramble or a drop, a permit or a closed season, no water, two ends far apart. Only
what you know for sure, and nothing the app shows already, such as length and climb. No links.

## 3. Draw and check

```sh
tools/trails/draw.py north-america/us/colorado --plan hikes.json --dry
```

It takes a few minutes for a state. For each hike, read the line of trail names as well as
the numbers:

- **NOT DRAWN** says why. A path that is missing on the map has to be added to
  [OpenStreetMap](https://www.openstreetmap.org/fixthemap) first. Never move a summit or a
  stop to get around that. Leave the hike out and say so.
- **is 9 mi instead of 5**: a stop is another place with that name, or the way goes along
  another trail. Add a kind or a stop. If the map is right and your number was wrong, look
  the number up again and correct it.
- **the list already has it**: leave it out, unless that name says nothing to people who look
  for this hike.
- **of the loop go back over the same path**: fine for the way to a lake and back, and otherwise it
  needs a stop on the other side.
- **is along roads**: fine for the last bit to a trailhead, and otherwise a wrong turn.
- **up** and **top**: a summit hike has to reach about the height of the summit.

Then run it without `--dry`. It writes `trails/<country>/<state>/<name>.geojson`.

## 4. Finish

```sh
tools/trails/hikes.py
python3 -m unittest discover tools/trails
tools/trails/build.py north-america/us/colorado --no-map
```

The last one makes the list as the app gets it, and must not say "Left out". Then open a
pull request with only the new files. Say how many hikes there are in each region, which
ones you left out and why, and where the lengths come from. Merging it publishes them.

**A new state** needs no code. Its trails are published by running the `trail-maps` workflow
with the state's path, which only the owners can do. Hikes for it can go in before or after.
