#!/usr/bin/env python3
"""Puts the states that build.py made where the app downloads them: the GitHub
release "trail-maps". States that are there already stay. Needs gh. The
trail-maps workflow runs it when a hike or these tools change.

    tools/trails/publish.py
"""
import argparse
import json
import pathlib
import subprocess
import sys
import tempfile

import build

REPO, TAG = "ensignenterprises/enzign-runner", "trail-maps"
NOTES = ("Trails and maps that the app downloads. Made by tools/trails from OpenStreetMap data, © OpenStreetMap contributors, "
         "under the Open Database License (https://www.openstreetmap.org/copyright). Heights: USGS 3DEP and others, "
         "through Terrain Tiles.")


def merged(there, here):
    """All states, each as it was made last."""
    states = {state["id"]: state for state in there}
    for state in here:
        if state["made"] >= states.get(state["id"], {}).get("made", ""):
            states[state["id"]] = state
    return sorted(states.values(), key=lambda state: state["name"])


def shrunk(there, here):
    """States that lost more than a tenth of their trails. More likely
    something went wrong than that so many are gone."""
    counts = {state["id"]: state["count"] for state in there}
    return [f"{state['name']} would go from {counts[state['id']]} to {state['count']} trails"
            for state in here if state["count"] < 0.9 * counts.get(state["id"], 0)]


def gh(*command):
    return subprocess.run(["gh", *command, "--repo", REPO], check=True, capture_output=True, text=True).stdout


def main():
    options = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    options.add_argument("--fewer", action="store_true", help="publish even if many trails are gone")
    options = options.parse_args()
    release = build.WORK / "release"
    here = [json.loads(file.read_text()) for file in sorted(release.glob("*.region.json"))]
    if not here:
        sys.exit("Run tools/trails/build.py first.")
    if TAG not in [one["tagName"] for one in json.loads(gh("release", "list", "--limit", "200", "--json", "tagName"))]:
        gh("release", "create", TAG, "--latest=false", "--title", "Trail maps", "--notes", NOTES)
    assets = {one["name"] for one in json.loads(gh("release", "view", TAG, "--json", "assets"))["assets"]}
    with tempfile.TemporaryDirectory() as folder:
        catalog, there = pathlib.Path(folder) / "catalog.json", []
        if catalog.name in assets:
            gh("release", "download", TAG, "--pattern", catalog.name, "--dir", folder)
            there = json.loads(catalog.read_text())["regions"]
        if (lost := shrunk(there, here)) and not options.fewer:
            sys.exit(f"{', '.join(lost)}. If that is right, use --fewer.")
        states = merged(there, here)
        # The catalog goes last, so it never names a file that isn't there.
        for name in [state[kind]["name"] for state in states for kind in ("trails", "map")]:
            if name in assets:
                continue
            if not (release / name).exists():
                sys.exit(f"{name} is in the catalog, but neither published nor here.")
            print(f"Uploading {name}")
            gh("release", "upload", TAG, str(release / name))
        catalog.write_text(json.dumps({"version": build.VERSION, "regions": states}, separators=(",", ":"), ensure_ascii=False))
        gh("release", "upload", TAG, str(catalog), "--clobber")
    print(f"Published {', '.join(state['name'] for state in states)}.")


if __name__ == "__main__":
    main()
