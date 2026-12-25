# Enzign Runner

A private, open-source running and hiking app for iPhone, Apple Watch and Android.

It shows how each part of a run or hike went: uphill, downhill and flat, with pace,
heart rate and calories for each. Sharing a run takes one tap, and the person
you send it to doesn't need the app.

**Status:** early development. There is nothing to install yet. The analysis
engine and Apple Health import come first; see [the roadmap](docs/roadmap.md).

## Privacy

The app never uploads your runs. There is no account, server, analytics or ads.
Maps come from Apple, which sees the area you look at but not your route. A
shared run contains no coordinates, and the route near your start and finish
is left out.

## Develop

```sh
tools/swift.sh test --package-path apps/ios/RunnerKit
```

This uses Swift if you have it, or Docker if you don't.

## License

[Apache-2.0](LICENSE). Published by Enzign Enterprises.
