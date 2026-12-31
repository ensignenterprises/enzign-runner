# Working on Enzign Runner

A private, open-source running and hiking app. It splits each outing into uphill, downhill
and flat sections and makes it easy to share. See [the roadmap](docs/roadmap.md)
for what's next.

## Rules

1. **We never get anyone's runs. People choose what each friend or group
   sees.** No account, server of ours, analytics, ads or remote logging. A run
   leaves the phone only when its owner sends it, or for a group they joined,
   which runs on a member's own computer. Apple Maps, and OpenFreeMap on Android,
   sees the area on screen, so load a map only on a screen that shows one, and
   never in a list. Trail downloads show GitHub and the elevation host which
   region or trail someone saves, so search on the phone and download only when
   asked. The National Weather Service sees about where an opened trail is, so
   ask it only on that trail's page, and never for where the phone is.
2. **Shared runs never show where someone lives.** Pictures and texts have no
   coordinates. Only `SharedOuting` may have a map, when its owner chose it. The
   route near the start and finish is removed, and the numbers leave it out too.
   See [the format](docs/shared-outings.md).
3. **Say what is estimated.** Never show an estimate as a measurement.
4. **No real runs in the repo,** including tests, issues and screenshots. Tests
   build synthetic runs.
5. **Trails come from OpenStreetMap.** Show its credit wherever its data shows,
   and never copy trails from AllTrails, guidebooks or other maps.
6. **Apache-2.0.** Add only dependencies with compatible licenses, and credit
   them in `NOTICE`.

## Where things go

| Path | Contents |
| --- | --- |
| `apps/ios/RunnerKit/Sources/RunnerCore` | Analysis, map, history and sharing logic. Foundation only, so it builds and tests on Linux. `Map` holds real coordinates, so nothing in it may reach `Sharing`. `Friends` is what people send each other, and the only way out for a map. `Groups` sends it by itself, as `docs/groups.md` says. |
| `apps/ios/RunnerKit/Sources/RunnerHealth` | Reads runs from Apple Health. Keep it thin; logic belongs in `RunnerCore`. |
| `apps/ios/RunnerKit/Sources/RunnerSeal` | Signs and locks what people send, with Apple's cryptography. Its tests run only on a Mac. |
| `apps/ios/App` | The iPhone app (SwiftUI), one folder per screen. `Design` holds colors and shared parts; `Samples` holds made-up runs for debug builds. |
| `apps/ios/UITests` | Walks through the app and saves screenshots, which CI keeps as `screens`. |
| `apps/ios/App/Drawing` | Drawing a hike and sharing it. Only the line along mapped paths may leave the phone, never the recording it came from. |
| `apps/ios/App/Welcome` | The first screen, which asks to agree to the terms. `Legal.swift` has the addresses of the terms and the privacy policy and the version of the terms, and `Legal.kt` in `welcome` has them on Android. Change both together. |
| `apps/ios/App/Trails/TrailMap.json` | The look of the offline map, in MapLibre's style format. Colors such as `@paper` come from the theme. |
| `apps/android/core` | The Android app's logic in Kotlin. No Android classes, so it tests without a phone. It follows `RunnerCore`, and has the cryptography of `RunnerSeal` too. |
| `apps/android/app` | The Android app (Jetpack Compose): sensors, the recording service, groups and the screens. Its build makes the tunnel out of `server/phone`. Android must never back runs up to Google Drive. |
| `server/phone/` | The apps' end of a group's tunnel. `tools/build-tunnel.sh` makes a library out of it. |
| `server/` | The server of a [group](docs/groups.md), in Go, which a member runs. It must never be able to read a result. |
| `testdata/` | Made-up runs and what the analysis says about them. [Both apps must agree](testdata/README.md). |
| `trails/` | Hikes that people added, as GeoJSON. [How to add one](trails/README.md). |
| `.agents/skills/` | Guides for AI agents. To add hikes, follow [`add-hikes`](.agents/skills/add-hikes/SKILL.md), whichever agent you are. `.claude/skills` links to them. |
| `tools/` | Scripts used by people and CI. |
| `tools/trails/` | Makes the trail list and map of a state from OpenStreetMap, which the app downloads from the `trail-maps` release. |

Icons are Lucide, stored as `Icons/<name>` in the asset catalog on iOS, and made
for Android with `tools/android-icons.py`. Use an icon and a number before a sentence.

On iOS people choose a color theme, so take every color from `Theme` and never write
one into a screen. Each has one job, listed in `Design/AppTheme.swift`: the accent
marks only the one main action on a screen, as gold does on Android. Color never says
something alone.

Units inside the code are SI: meters, seconds, meters per second, Celsius.
Convert only when formatting. Times are seconds from the start of the run.

## Checks

`tools/swift.sh test --package-path apps/ios/RunnerKit` runs the tests, with
Docker if Swift isn't installed. The app and `RunnerHealth` build only on
macOS, which CI covers. Look at its screenshots after changing a screen.

`./gradlew :core:test` in `apps/android` tests the Kotlin code, with Java 21. A
change to the analysis goes in both apps, or `testdata` fails.

`go test ./...` in `server` tests the group server, with Go 1.27 (`mise x go@1.27.5`).

`./gradlew :app:lintRelease :app:assemblePreview -PallowPlaceholderPages` checks the Android app and builds one
to test on a phone, signed with this computer's debug key. Both need Go 1.27 and the NDK.

CI skips the iPhone job when only files listed in the `changes` job of `ci.yml`
changed. Add a path there only if the iPhone app can't use it.

`python3 -m unittest discover tools/trails` tests the trail tools, and
`tools/trails/hikes.py` checks the hikes in `trails/`.

## Release

A release build fails while `Legal.swift` or `Legal.kt` has a placeholder for a page. CI's own
builds, which nobody gets, allow it.

Run the `ios-release` workflow on `main` to send a build to TestFlight.

Merging a change to the Android app runs the `android-release` workflow, which sends a
build to Google Play's internal testing. It can also be run by hand on `main`. Moving a
build to a wider track is done in Play Console.

Merging a change to a hike or the trail tools runs the `trail-maps` workflow. It makes
every published state again and puts it in the release, without an app update. People get
it when they refresh the state in the app. If download.geofabrik.de is away, it uses the
map data of the last publishing, which is in the release `trail-sources`. Run it by hand
for newer trails, or with a state's path on download.geofabrik.de, such as
`north-america/us/idaho`, to add one.
