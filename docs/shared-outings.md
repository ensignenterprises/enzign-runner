# Shared runs and hikes

What one person sends to another, as a file or through a group. Both apps read
and write the same format. The iPhone's code is `SharedOuting.swift`, and its
tests are `FriendsTests.swift`.

## The rule

**With a map, every number is only about the part that the map shows.**

Hiding the ends of a route isn't enough. If a file said 6.1 miles and its line
were 5.2 miles long, the rest would tell how far the door is from the end of the
line. Rounding doesn't help, because a few runs from the same door narrow it
down. So with a map, the distance, time, climb and heart rate leave out what is
hidden, and the clock starts where the line does. Without a map, the numbers are
about the whole outing, because nothing says where it was.

Two outings that differ only in the hidden part must make the same file. Best
times over a distance are the exception. They can lie in the hidden part, but
never cover more than what shows.

- **A run** shows its route without the area around the start and finish. The
  hidden circles are the same as in a shared picture, with the same random shift
  that stays on the phone.
- **A hike** shows the trail as it is on the map, and where on it someone was. It
  never has the recording. When it began and ended within 60 m of an end of the
  trail, it shows from exactly 60 m on, for everybody: a door can be 45 m from
  the parking lot. When someone came onto the trail in the middle, the hidden
  circles count there too.
- **One run has one set of numbers.** Once somebody has a run without a map, it
  can't go out with one anymore. Once somebody has it with a map, everybody gets
  the numbers of that map. Two versions would tell how much is hidden. So the app
  keeps what it sent first, and everybody else gets a part of the same. Working it
  out again could give other numbers, such as after a trail's map got better.
- **The day** has no time of day.
- **A hike that a friend sent as a file** is never passed on.

This counts for pictures and texts too. The app remembers it before anything leaves
the phone, under every id that the run has or had, and only forgets it when the
share sheet says that nothing was sent. Android doesn't say that, so there a run counts
as sent once its share sheet opens.

Distance, rests, heights, climb and heart rate of a line come only from readings on that
line. Only the
barometer's starting height uses the whole run: it is the usual difference to the GPS, so
it has the error of the GPS in it and nothing about the ground. The whole run also says
whether the GPS or the steps measure its distance, and how far apart two points of a line
can be. Neither says where someone was.

Something is left. A friend who gets the same way on one day without a map and on
another day with one can compare the two, if they guess that it was the same way.
A recap of a week with only that run in it has its whole distance, and so does a
picture from before the app remembered what was sent.

## What people choose

| | Runs | Hikes |
| --- | --- | --- |
| Time | always | always |
| Map | off | on |
| Flyover, which needs the map | off | on |
| Heart rate | off | off |

The Android app doesn't know trails or heart rate yet, so its hikes go without a map,
and nothing it sends has a heart rate. It shows the maps it gets, and no flyover.

## The file

JSON in UTF-8, at most 1 MB, with the extension `enzignrun`. Unknown fields are
ignored. An app refuses a `version` that is newer than its own.

The file is an envelope that shows who it is from:

| Field | Meaning |
| --- | --- |
| `version` | 1 |
| `outing` | The outing below, as text |
| `key` | The sender's public key in Base64: P-256, uncompressed as in X9.63 (65 bytes) |
| `signature` | ECDSA with SHA-256 over the UTF-8 bytes of `outing`, as DER in Base64 |

The private key is made by the phone and never leaves it. A person's `id` is the
first 16 bytes of the SHA-256 of their public key, written as a UUID. An app
refuses a file whose signature is wrong, or whose `by.id` belongs to another key.
So nobody can send something as another person.

The outing:

| Field | Meaning |
| --- | --- |
| `version` | 1 |
| `id` | UUID, the same each time this outing is sent. Not the id from Apple Health or Health Connect. |
| `by` | `id`, which belongs to the key above, and `name`, up to 40 letters |
| `activity` | `run` or `hike` |
| `day` | Such as `2026-10-04`, where it was |
| `meters`, `seconds`, `moving`, `climb`, `heart` | SI units and beats per minute, in whole numbers. Pauses are left out, and `moving` also leaves out a hike's rests. `meters`, `climb` and `heart` can be missing. |
| `bests` | `meters`, `seconds` and `isRace` for each distance that records are kept for |
| `lines` | The route of a run, a line for each part without a gap: `line`, `times` and `heights` |
| `trail` | The trail of a hike, as in the trail lists |
| `trailTime` | About how many seconds the whole trail took: once around a loop, or from the lower end to the higher one. In either direction when the ends differ by less than 30 m. Timed between two places, 60 m from its ends, and scaled to all of it, so show it as an estimate. Missing when only a part was hiked, and on a trail under 1200 m, where too much would be missing. |
| `walks` | Where on the trail someone was, a walk for each part that shows: `meters` along the trail and `times` |

`line` is Google's polyline format with five decimals. `times`, `heights` and
`meters` in `walks` are lists of whole numbers in the same format, each number as
the change from the one before. `walks` have a place every 10 seconds or more, at
even times. `times` go on from one part to the next, without
the gap between them.

Everything in a file can be made up by someone, so check it all before showing
it. `isSound` lists the limits.
