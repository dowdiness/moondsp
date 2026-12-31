# Sounds that nothing uses

A sound for other sounds, or for after a phrase, is calculated once when it is read, to tell what is wrong in it (#806).

`instrument/unused_benchmark_test.mbt`, wasm-gc, release build. The mean of two runs with the calculation and two without it,
on a machine that others used too:

| | read, without | read, with | prepare, without | prepare, with |
|---|---:|---:|---:|---:|
| no sound | 0.28, 0.40 µs | 0.29, 0.33 µs | 60, 74 µs | 63, 75 µs |
| 1 for a sound | 6.0, 8.3 µs | 7.8, 9.0 µs | 60, 86 µs | 76, 70 µs |
| 32 for a sound | 188, 385 µs | 334, 284 µs | 60, 95 µs | 72, 69 µs |
| 1 for a note | 21, 24 µs | 23, 35 µs | 64, 66 µs | 61, 87 µs |
| 32 for a note | 639, 681 µs | 605, 756 µs | 106, 137 µs | 152, 137 µs |

"Read" is `@instrument.read` and happens at each edit. For 32 sounds the calculation takes at most about 0.15 ms, which is
within what the runs differ by. "Prepare" is `Player::compile` of the same score with those sounds above it, which
this change does not touch.

A new player takes 12 to 14 ms, also with 32 sounds for a sound: it makes nothing for them. With 32 for a note it takes 17 to
20 ms, with this change and without it, as it gets a pool ready for every sound that a note can play.

With 1 or 32 such sounds, valid and not used, the WAV of a score is the same byte for byte, and only
the length of the text uses more of a limit.
