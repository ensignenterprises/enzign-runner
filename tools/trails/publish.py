#!/usr/bin/env python3
"""Puts the states that build.py made where the app downloads them: the GitHub
release "trail-maps". States that are there already stay. Needs gh. The
trail-maps workflow runs it when a hike or these tools change.

    tools/trails/publish.py

Before that, --copies keeps what they were made from in the release
"trail-sources", for when the host of the map data is away.
"""
import argparse
import datetime
import json
import pathlib
import subprocess
import sys
import tempfile
import time

REPO, TAG, SOURCES = "ensignenterprises/enzign-runner", "trail-maps", "trail-sources"
# The app reads the first. The second is the new one until everything is there.
CATALOG, NEXT = "catalog.json", "next-catalog.json"
NOTES = ("Trails and maps that the app downloads. Made by tools/trails from OpenStreetMap data, © OpenStreetMap contributors, "
         "under the Open Database License (https://www.openstreetmap.org/copyright). Heights: USGS 3DEP and others, "
         "through Terrain Tiles.")
SOURCE_NOTES = ("What the trail maps were last made from, for when download.geofabrik.de is away. OpenStreetMap data cut out by Geofabrik, "
                "© OpenStreetMap contributors, under the Open Database License (https://www.openstreetmap.org/copyright).")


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


def missing(states, assets):
    """The files of these states that aren't in the release, or only in part."""
    files = [state[kind] for state in states for kind in ("trails", "map")]
    return [file["name"] for file in files
            if (assets.get(file["name"], {}).get("state"), assets.get(file["name"], {}).get("size")) != ("uploaded", file["bytes"])]


def gh(*command):
    return subprocess.run(["gh", *command], check=True, capture_output=True, text=True).stdout


def in_release(tag=TAG):
    return {one["name"]: one for one in json.loads(gh("release", "view", tag, "--json", "assets", "--repo", REPO))["assets"]}


def swap(assets, name=CATALOG):
    """Makes the next catalog the one the app reads. GitHub can't replace a
    file, and an upload in between could fail, so this only changes names."""
    if name in assets:
        gh("api", "-X", "DELETE", assets[name]["apiUrl"])
    for wait in (1, 5, 15, 30, None):
        try:
            gh("api", "-X", "PATCH", assets[f"next-{name}"]["apiUrl"], "-f", f"name={name}")
            return
        except subprocess.CalledProcessError:
            if wait is None:
                raise
            time.sleep(wait)


def published():
    """What is in the release, and the states in its catalog."""
    assets = in_release()
    if CATALOG not in assets and NEXT in assets:
        # The last time stopped between the two steps of the swap.
        swap(assets)
        assets = in_release()
    if CATALOG not in assets and assets:
        sys.exit(f"The release has files but no {CATALOG}, so other states would be lost.")
    if not assets:
        return assets, []
    with tempfile.TemporaryDirectory() as folder:
        # Through GitHub's API. The public address can give an old one for a while.
        gh("release", "download", TAG, "--pattern", CATALOG, "--dir", folder, "--repo", REPO)
        return assets, json.loads((pathlib.Path(folder) / CATALOG).read_text())["regions"]


def publish(release, here, version, fewer=False):
    assets, there = published()
    if (lost := shrunk(there, here)) and not fewer:
        sys.exit(f"{', '.join(lost)}. If that is right, use --fewer.")
    states = merged(there, here)
    with tempfile.TemporaryDirectory() as folder:
        for name in missing(states, assets):
            if not (release / name).exists():
                sys.exit(f"{name} is in the catalog, but neither published nor here.")
            print(f"Uploading {name}")
            gh("release", "upload", TAG, str(release / name), "--clobber", "--repo", REPO)
        # The catalog goes last, so it never names a file that isn't there.
        new = pathlib.Path(folder) / NEXT
        new.write_text(json.dumps({"version": version, "regions": states}, separators=(",", ":"), ensure_ascii=False))
        gh("release", "upload", TAG, str(new), "--clobber", "--repo", REPO)
        assets = in_release()
        if bad := missing(states, assets):
            sys.exit(f"Not complete in the release: {', '.join(bad)}. The app keeps the lists it has.")
        if (assets[NEXT]["state"], assets[NEXT]["size"]) != ("uploaded", new.stat().st_size):
            sys.exit("The new catalog is not complete. The app keeps the lists it has.")
        swap(assets)
    return states


def make_release(tag, title, notes):
    if tag not in [one["tagName"] for one in json.loads(gh("release", "list", "--limit", "200", "--json", "tagName", "--repo", REPO))]:
        gh("release", "create", tag, "--latest=false", "--title", title, "--notes", notes, "--repo", REPO)


def keep_copies(work):
    """Puts the newest files of each state in their own release, as build.source
    looks for them."""
    import build
    make_release(SOURCES, "Trail sources", SOURCE_NOTES)
    there = in_release(SOURCES)
    for state in sorted(work.iterdir()):
        for name in ("state.osm.pbf", "state.poly"):
            files = sorted(state.glob(f"*/{name}"))
            kept = f"{state.name}{name.removeprefix('state')}"
            if not files or build.copied(files[-1]).exists():
                continue
            if kept not in there and there.get(f"next-{kept}", {}).get("state") == "uploaded":
                # The last time stopped between the two steps of the swap.
                swap(there, kept)
                there = in_release(SOURCES)
            size, made = files[-1].stat().st_size, files[-1].stat().st_mtime
            # Someone else can have kept a newer one since this download.
            if kept in there and datetime.datetime.fromisoformat(there[kept]["createdAt"]).timestamp() > made:
                continue
            with tempfile.TemporaryDirectory() as folder:
                # GitHub takes the name of the file. The old copy stays until this one is complete.
                file = pathlib.Path(folder) / f"next-{kept}"
                file.symlink_to(files[-1].resolve())
                print(f"Keeping {kept}")
                gh("release", "upload", SOURCES, str(file), "--clobber", "--repo", REPO)
            assets = in_release(SOURCES)
            if (assets[file.name]["state"], assets[file.name]["size"]) != ("uploaded", size):
                sys.exit(f"The copy {kept} is not complete. The old one stays.")
            swap(assets, kept)


def main():
    options = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    options.add_argument("--fewer", action="store_true", help="publish even if many trails are gone")
    options.add_argument("--states", action="store_true", help="only finish a publishing that was cut off, and list the states for build.py")
    options.add_argument("--copies", action="store_true", help="only keep a copy of the map data that build.py downloaded")
    options = options.parse_args()
    if options.states:
        for state in published()[1]:
            print(f"north-america/{state['id']}")
        return
    # Only here, so that a mistake in the other tools can't stop the repair above.
    import build
    if options.copies:
        return keep_copies(build.WORK)
    release = build.WORK / "release"
    here = [json.loads(file.read_text()) for file in sorted(release.glob("*.region.json"))]
    if not here:
        sys.exit("Run tools/trails/build.py first.")
    make_release(TAG, "Trail maps", NOTES)
    states = publish(release, here, build.VERSION, options.fewer)
    print(f"Published {', '.join(state['name'] for state in states)}.")


if __name__ == "__main__":
    main()
