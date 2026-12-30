# Sample runs

Both apps must give the same numbers for the same run.

- `runs.json` describes made-up runs: legs with a known slope and speed, and what the sensors missed.
- `analysis.json` is what the iPhone app says about them, in SI units.
- `shared.json` is what a friend gets of them with a map, with a made-up key for hiding the start and finish.

The Swift and the Kotlin tests build each run and compare. After changing the analysis on purpose,
run `tools/swift.sh test --package-path apps/ios/RunnerKit`, copy the new files from `out` here, and
change the Kotlin code until its tests pass too.

Never add a real run.

# A sample letter

`group-letter.json` is a locked letter in a [group](../docs/groups.md), with made-up
keys and every step on the way. Both apps have to open it in their tests. The server's
tests make it: `go test ./group -run Example -update` in `server`.
