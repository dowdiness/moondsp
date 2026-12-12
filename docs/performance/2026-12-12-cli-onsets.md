# CLI onset export

Block capture removed the whole-song event limit and reduced peak RSS by
13,760 KiB compared with the fixed-budget prototype on Kalimba Garden.
The WAV matched the baseline byte for byte. The report matched with and
without export. Both capture designs produced identical JSONL, with all
918 dispatches in 5,581,715 frames.

| Native release | Peak RSS (KiB) | Wall (s) | User CPU (s) |
|---|---:|---:|---:|
| `40ac15dc`, WAV | 99,476 | 6.44 | 4.38 |
| Whole-song prototype, WAV and events | 112,356 | 4.51 | 4.42 |
| Block renderer, WAV | 99,612 | 4.71 | 4.55 |
| Block renderer, WAV and events | 98,596 | 4.67 | 4.50 |

Each row is one fresh process on a shared Linux x86-64 orb with `moon`
0.1.20261207 (454d7df). Load varied, including concurrent tests during the
baseline. These single runs do not establish a speed difference. Run from the repository root,
omitting `--events events.jsonl` for the WAV-only rows:

```sh
NEW_MOON_MOD=0 moon build cmd/main --target native --release
/usr/bin/time -f '%M %e %U' _build/native/release/build/cmd/main/main.exe \
  render examples/kalimba-garden.mini --format json --out song.wav --events events.jsonl
```

Waiting for the whole render to finish required reserving 1,048,576 frame
indices and Sound references (12 MiB here) or growing a list during dispatch.
Frame count alone cannot bound simultaneous dispatches. `render_with_blocks`
lets the CLI drain between blocks and reuse 512 slots (6 KiB excluding array
headers and retained sounds). The scheduler can dispatch from two queries:
the previous query's carried notes and the current query. Each is bounded by
Mini's 256-event admission budget. A step every 24,000 / 16,384 frames exercises
both paths: step 87 at 127.44140625 rounds up to frame 128 and step 88 at
128.90625 rounds up to frame 129. Both reach the second block's drain.
Only the main pass with `--events` allocates these arrays. The report count
supplies the sequence number. In the generated native release `main.c`, the
observer and `OnsetBlock.record` call only array length, bounds panic and
reference counting primitives. This audit covers the observer, not the entire
player. JSON serialization and buffered file writes run after `process()`.

For `bpm(480); s("hh*256").fast(8).gain(0)` with `--cycles 32 --tail 0`,
WAV, report and 65,536 JSON lines matched the whole-song prototype before
and after unifying the CLI render API. With `--cycles 512 --tail 0.000021` and events
alone, all 1,048,577 dispatches fit. The first 1,048,576 lines matched the
prototype at its limit; the last hit was at frame 12,288,000.

That longer run peaked at 148,112 KiB, down from 244,252 KiB when converting
the cursor's retained PCM array to a `ReadOnlyArray` copied the entire mix.
The renderer now returns a read-only view over its completed fixed buffer.
PCM storage still grows with duration.
