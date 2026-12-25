# Working on Enzign Runner

A private, open-source running and hiking app. It splits each outing into uphill, downhill
and flat sections and makes it easy to share. See [the roadmap](docs/roadmap.md)
for what's next.

## Rules

1. **Runs stay on the device.** No account, server, analytics, ads or remote
   logging. A run leaves the phone only when its owner shares it.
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
| `apps/ios/RunnerKit/Sources/RunnerCore` | Analysis and sharing logic. Foundation only, so it builds and tests on Linux. |
| `apps/ios/RunnerKit/Sources/RunnerHealth` | Reads runs from Apple Health. Keep it thin; logic belongs in `RunnerCore`. |
| `tools/` | Scripts used by people and CI. |

Units inside the code are SI: meters, seconds, meters per second, Celsius.
Convert only when formatting. Times are seconds from the start of the run.

## Checks

`tools/swift.sh test --package-path apps/ios/RunnerKit` runs the tests, with
Docker if Swift isn't installed. `RunnerHealth` compiles only on macOS, which
CI covers.
