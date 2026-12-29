# Sample runs

Both apps must give the same numbers for the same run.

- `runs.json` describes made-up runs: legs with a known slope and speed, and what the sensors missed.
- `analysis.json` is what the iPhone app says about them, in SI units.

The Swift and the Kotlin tests build each run and compare. After changing the analysis on purpose,
run `tools/swift.sh test --package-path apps/ios/RunnerKit`, copy `out/analysis.json` here, and
change the Kotlin code until its tests pass too.

Never add a real run.
