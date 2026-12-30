# Add a hike

The app gets its trails from OpenStreetMap. This folder is for whole hikes that go
along several of them, such as a loop over two peaks.

**Is a path missing, or its name wrong?** Fix it on
[OpenStreetMap](https://www.openstreetmap.org/fixthemap). Every map that uses it
gets better, and this app gets it with the next update of its files.

## How

**In the app:** open Hiking, tap the map with a plus, and tap along the paths. Give
the hike a name, save it, then tap Share and Everyone. GitHub opens with all of it
filled in.

**With an AI agent:** ask it to add the hike, or all the hikes of a park. Its guide is
[`.agents/skills/add-hikes/SKILL.md`](../.agents/skills/add-hikes/SKILL.md), which Codex,
Claude Code and others find by themselves. Point any other one there.

**By hand:**

1. Draw the hike as one line on [geojson.io](https://geojson.io). A point at each
   turn and junction is enough. The tool follows the mapped paths between them.
2. Save it as `trails/<country>/<state>/<name>.geojson`, such as
   `trails/us/new-hampshire/eagle-peak-loop.geojson`, with only a name and, if it
   helps, up to 500 letters of notes:

   ```json
   {
     "type": "Feature",
     "properties": { "name": "Eagle Peak Loop", "notes": "Park at the ranger station." },
     "geometry": { "type": "LineString", "coordinates": [[-71.253, 44.257], [-71.256, 44.26]] }
   }
   ```

3. Open a pull request. GitHub shows the file as a map.

Is only a piece of a trail mapped under its name? Give the hike the same name and go
along all of that piece. The app then lists the hike in its place.

## Rules

- **Draw it, don't record it.** A recording shows where and when you were, and
  everything here is public for good. Start at the trailhead, not at home.
- Only paths that are open to everyone.
- Your own words and line. Don't copy from AllTrails, guidebooks or other maps.
- What you add is under the
  [Open Database License](https://opendatacommons.org/licenses/odbl/1-0/), like the
  map it is based on.

Length, climb and difficulty are worked out by the app's tools. To check your file:

```sh
tools/trails/hikes.py
```
