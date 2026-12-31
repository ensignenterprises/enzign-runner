# Enzign Runner

A private, open-source running and hiking app for iPhone, with Android in progress.

It shows how each part of a run or hike went: uphill, downhill and flat, with pace,
heart rate and calories for each. Sharing a run takes one tap, and the person
you send it to doesn't need the app.

**Status:** the iPhone app is being tested on TestFlight and isn't in the App Store
yet. The Android app is in progress, in Google Play's internal testing. It records runs
and hikes and shares them with a group or a friend. An Apple Watch app is planned. See [the roadmap](docs/roadmap.md).

## Privacy

We never get your runs. You choose what each friend sees. There is no account,
server of ours, analytics or ads. On iPhone, maps come from Apple, which sees the area you
look at but not your route. On Android they come from
[OpenFreeMap](https://openfreemap.org), which sees the same. Trails are searched on
your phone. Saving one tells GitHub and the elevation host which region or trail it
was, but not who or where you are.

A picture or text you share has no coordinates. A friend with the app can get your
times, and also the map if you turn that on. The route near your start and finish is
always left out, and then the distance and time leave it out too. A hike shows the
trail from the map and never your recording.

A [group](docs/groups.md) shares by itself, through a small server that one member runs
on a computer of their own. You choose what the group sees, and what each person in it
sees instead. Results are locked for the people they are for, so the server can't read
them, and neither can we. The host sees who is in the group and when phones connect.

A hike you draw and share has only its
line along mapped paths, its name and your notes.

A trail's page asks the US National Weather Service for the weather there. It
sees about where that trail is, but not where you are.

## Trails

Trails come from [OpenStreetMap](https://www.openstreetmap.org/copyright). Their
length, climb and difficulty are worked out from maps, so they are estimates.
Is a hike missing? [Add it](trails/README.md).

## Develop

```sh
tools/swift.sh test --package-path apps/ios/RunnerKit
```

This uses Swift if you have it, or Docker if you don't. The Android app needs
Java 21, Go 1.27 and the Android SDK with its NDK:

```sh
cd apps/android && ./gradlew :core:test :app:assembleDebug
```

Both apps are tested against the same made-up runs, in [`testdata`](testdata/README.md).

## License

[Apache-2.0](LICENSE). Published by Enzign Enterprises. Trail data, including
the hikes in `trails/`, is © OpenStreetMap contributors under the
[Open Database License](https://opendatacommons.org/licenses/odbl/1-0/).
