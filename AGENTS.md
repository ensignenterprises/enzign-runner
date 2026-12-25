# Working on Enzign Runner

A private, open-source running and hiking app. It splits each outing into uphill, downhill
and flat sections and makes it easy to share. See [the roadmap](docs/roadmap.md)
for what's next.

## Rules

1. **We never upload runs.** No account, server, analytics, ads or remote
   logging. A run leaves the phone only when its owner shares it. Apple Maps
   sees the area on screen, so load a map only on a screen that shows one, and
   never in a list.
2. **Shared runs never show where someone lives.** Shared output has no
   coordinates, and the route near the start and finish is removed.
3. **Say what is estimated.** Never show an estimate as a measurement.
4. **No real runs in the repo,** including tests, issues and screenshots. Tests
   build synthetic runs.
5. **Apache-2.0.** Add only dependencies with compatible licenses, and credit
   them in `NOTICE`.

## Where things go

| Path | Contents |
| --- | --- |
| `apps/ios/RunnerKit/Sources/RunnerCore` | Analysis, map, history and sharing logic. Foundation only, so it builds and tests on Linux. `Map` holds real coordinates, so nothing in it may reach `Sharing`. |
| `apps/ios/RunnerKit/Sources/RunnerHealth` | Reads runs from Apple Health. Keep it thin; logic belongs in `RunnerCore`. |
| `apps/ios/App` | The iPhone app (SwiftUI), one folder per screen. `Design` holds colors and shared parts; `Samples` holds made-up runs for debug builds. |
| `apps/ios/UITests` | Walks through the app and saves screenshots, which CI keeps as `screens`. |
| `tools/` | Scripts used by people and CI. |

Icons are Lucide, stored as `Icons/<name>` in the asset catalog. Gold marks only
the one main action on a screen. Use an icon and a number before a sentence.

Units inside the code are SI: meters, seconds, meters per second, Celsius.
Convert only when formatting. Times are seconds from the start of the run.

## Checks

`tools/swift.sh test --package-path apps/ios/RunnerKit` runs the tests, with
Docker if Swift isn't installed. The app and `RunnerHealth` build only on
macOS, which CI covers. Look at its screenshots after changing a screen.

## Release

Run the `ios-release` workflow on `main` to send a build to TestFlight.
