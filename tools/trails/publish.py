#!/usr/bin/env python3
"""Puts the states that build.py made where the app downloads them: the GitHub
release "trail-maps". States that are there already stay. Needs gh.

    tools/trails/publish.py
"""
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


def gh(*command):
    return subprocess.run(["gh", *command, "--repo", REPO], check=True, capture_output=True, text=True).stdout


def main():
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
