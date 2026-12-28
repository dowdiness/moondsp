# Stereo sample playback, 2026-12-13

[ADR-0046](../decisions/0046-stereo-samples.md) keeps one cursor per voice.
The sampler pays for a second graph lane even when playing mono. In this
probe the one-voice mono median was 1.3% above `1eac3524` on Native and
5.6% below it on Wasm. Stereo cost 76% more than mono on Native and 41%
more on Wasm, with a wide native stereo spread. These are measurements on a shared
Linux x86-64 Xeon 2.60 GHz orb, not callback deadlines or embedded results.

## Store exchange and reclamation

Before adopting the occupied-interval index, we compared its prototype with
the explicit free-block table. Both had 64 slots, 256 Float scalars and 260
descriptors. The index adds 260 Int32 IDs (1,040 bytes of payload). Each
iteration replaced 0, 1 or 64 consecutive slots with one stereo frame each
via begin, two appends and commit, then scanned with a prebuilt empty callback
and checked a slot. The scan moves IDs only. No voice traversal, rendering,
decoding or host transfer was timed.

Release median µs per iteration [p25–p75], nine trials after two discarded
trials and 256 warmups. Trials used 10,000 iterations, or 500 for 64 swaps.

| Swaps | Native free blocks | Native index | Wasm GC free blocks | Wasm GC index |
|---|---:|---:|---:|---:|
| 0 | .206 [.199–.212] | .147 [.146–.152] | .432 [.411–.456] | .149 [.138–.161] |
| 1 | .737 [.717–.755] | .269 [.263–.275] | .820 [.806–.872] | .214 [.204–.216] |
| 64 | 21.158 [20.597–21.799] | 10.876 [10.700–11.243] | 21.594 [20.989–22.146] | 6.857 [6.822–7.140] |

Both probes counted zero native allocator calls and zero Wasm constructions
inside the measured batches. These are not worst-case bounds. The stage CSV
below predates the index change and measures steady rendering separately.

## Typed units, binding lifetime and Live sessions

The [stage measurements](2026-12-13-sample-state.csv) start from the
stereo-capable implementation immediately before the MoonBit refactor (`pre`),
not the original mono engine. `units` changes the store limits and API;
`player` adds block-owned metadata, reusable bindings and a voice-local rate
cache. `history` isolates the graph history and pan changes against `pre`.
`final` combines them, including the final split between lookup and rendering.
Each stage uses the isolated sampler procedure below. All 48 combinations
matched the original probe checksum and steady allocation count at every
stage. The checksum samples the output, not every frame.

Median µs per 128 frames at 1×, one voice [p25–p75]:

| Target and layout | Before | Final | 16 voices before → final |
|---|---:|---:|---:|
| Native mono | 3.504 [3.401–3.568] | 3.532 [3.509–3.547] | 49.942 → 49.116 |
| Native stereo | 5.321 [5.195–5.370] | 5.381 [5.302–5.432] | 78.583 → 80.316 |
| Wasm GC mono | 3.986 [3.887–4.035] | 4.240 [4.202–4.300] | 52.608 → 53.961 |
| Wasm GC stereo | 5.822 [5.788–5.906] | 6.059 [5.980–6.142] | 79.525 → 81.928 |

Intermediate runs overlapped other builds. The `player` 16-voice native
stereo interquartile range was 111–316 µs. Do not infer speedups from these
runs. Native live pool, patch and graph bytes at 16 voices were 140,384
before, 140,384 for units, 140,000 for player, 140,640 for history and
140,256 combined. The pool probe excludes the store's preallocated block
records and handles. Setup calls went from 4,004 to 4,018 native and 4,376
to 4,408 Wasm. Steady batches stayed at 0 native and 9,219 Wasm per 1,024
blocks. This does not establish allocation-free playback for the full host.

A separate release probe with moonc 1.0.0-rc2 updated 16 slots 4,096 times
after 256 warmups. Single-field tuple IDs, optional IDs, mutable preallocated
records and reused payload enums each counted zero native allocator calls
and zero Wasm constructions. Constructing a fresh payload enum for each
stored update counted 4,096 on both targets. A multi-field `#valtype` record
counted zero native and 4,096 Wasm. This is why the block table creates its
handles once and playback writes samples directly into the output buffer.

In Bun 1.4.4 (500 warmups, 2,500 trials), disconnecting 53 installed
recordings replaced 53 entry objects before and zero after. Median / p95
fell from 2.459 / 3.779 to 0.081 / 0.134 µs. A full loader step made exactly
16,384 writes in both designs, taking 13.180 / 24.365 versus 13.671 / 14.011
µs with a counting JS stub. This excludes Wasm calls and browser scheduling.

## Refactor check

After moving pending writes into a single transaction and iterating only
active lanes for gain, envelope gain and clip, the same probe returned
identical output energy and steady allocation counts for every speed and
voice count compared with the initial stereo implementation below. For one
voice at speed 1, median µs per 128 frames [p25–p75] were:

| Layout | Native | Wasm GC |
|---|---:|---:|
| Mono | 3.467 [3.409–3.549] | 4.256 [4.194–4.278] |
| Stereo | 5.463 [5.407–5.972] | 6.013 [5.941–6.140] |

Native counted zero allocator calls and Wasm GC counted 9,219 constructions
per 1,024 steady blocks for both layouts. Separate runs on a shared machine
do not isolate the effect of the lane loop on timing.

## Isolated sampler

[Full CSV](2026-12-13-stereo-samples.csv) includes median, p25 and p75 for
initialization and block time at 1, 4, 8 and 16 voices for each speed.
Times below are µs per 128 frames at 48 kHz. Brackets show p25–p75.

| Recording | Native, 1 | Native, 16 | Wasm GC, 1 | Wasm GC, 16 |
|---|---:|---:|---:|---:|
| Previous mono | 3.532 [3.477–3.553] | 50.778 | 4.451 [4.368–4.512] | 57.565 |
| Mono | 3.577 [3.552–3.588] | 51.796 | 4.201 [4.138–4.294] | 53.647 |
| Stereo | 6.308 [5.475–7.075] | 81.522 | 5.913 [5.880–5.996] | 89.237 |
| Stereo ×1.5 | 5.758 [5.683–6.165] | 83.887 | 5.854 [5.786–5.977] | 86.771 |
| Stereo ×−1 | 5.062 [5.059–5.255] | 77.913 | 5.796 [5.788–5.806] | 84.766 |

The probe was removed on 2026-12-29. To repeat these runs, check out a
version that has [it](https://github.com/dowdiness/moondsp/blob/d3e030db/scripts/bench-stereo/run.sh) and run
`bash scripts/bench-stereo/run.sh baseline /path/to/baseline`, then `mono` and
`stereo` without the last argument. Use the same dependencies and compiler
(moon 0.1.20261207, GCC 14, Node 26.13.1). Each release trial builds a patch,
pool and held notes, warms 256 blocks and times 1,024 more. Discard the first
three trials and keep nine. The input is already registered. Setup medians for
one voice were 43.825 / 42.283 / 34.981 µs native and 97.090 / 94.738 /
106.687 µs Wasm (before / mono / stereo). Setup is noisy. The probe includes
the sampler strip, filters, ADSR, dry mix, output clear and two sample reads
per block. It excludes decoding, registration, scheduling, sends, master,
host I/O and the browser. Pitch and speed are fixed per trial.

The first two-filter implementation took 5.763 µs for one native mono voice.
The graph now propagates the active channel count. A filter runs once for
mono until the first stereo input, then keeps independent histories until
reset. Equal stereo values never trigger a change of layout.

## Memory and allocations

At 48 kHz PCM costs 192,000 B/s mono or 384,000 B/s stereo. The shared
8,388,608-Float arena is 32 MiB either way. For the probe's 262,144 frames
the payload is 1 or 2 MiB.
Five extra 128-Float lanes cost 2,560 B per sampler graph. Net glibc usable
bytes retained by setup rose from 10,560 to 13,552 at one voice and 92,512
to 140,384 at sixteen, the same for either new layout. These totals include
patch, graph and pool state together, excluding PCM and the bus.

Separate counted runs checked the same output checksum as timed runs.
GNU ld wrappers for malloc/calloc/realloc in generated native code and the
linked runtime counted **zero** calls in all measured steady batches, versus
720 → 733 calls during one-voice setup. This is a glibc probe, not a trace of
the shipping allocator or all shared libraries. The repository native audit
checks other DSP primitives; it does not establish sampler safety by itself.

Wasm instrumentation counts executed GC constructors, not collections or
allocated bytes. The first stereo-capable mono run counted 11,267 per batch
at one voice versus 10,243 before. Removing the sliced view from lane
sanitization brought both layouts to 9,219 across all voice counts and speeds
(previously 25,603 at 16). Returning a `#valtype` stereo frame instead of
writing into the prepared buffer raised that count to 140,291 at one voice:
one extra object per frame. Direct writes removed all 131,072 extra objects.
The wider host audit still counts 233,370 constructions per 1,000
active-pattern blocks and zero in the worklet layout/replay/PCM exchange
probe, including stereo reservation, interrupted writes and commit. This
excludes worker decoding, AudioBuffer conversion and JS message transfer.
Neither the player nor the browser as a whole is allocation-free.

## Live playback

In headless Chromium, a 30-second recording (1,440,000 frames at 48 kHz)
previously needed two conversions before playback. The project now keeps
the interleaved array and transfers a copy. Preview pays the planar conversion
only when requested. Times in ms, median [p25–p75] of nine trials after five
warmups, measured with `performance.now()` on a blank page. Each input was a
Float32Array filled with 0.5; the probe checked the last copied value.

| Layout | Old AudioBuffer creation | Old interleave per send | New slice per send |
|---|---:|---:|---:|
| Mono | 4.4 [4.2–5.8] | 4.2 [4.2–4.8] | 2.9 [2.8–2.9] |
| Stereo | 8.8 [8.5–11.7] | 10.0 [8.5–10.6] | 5.7 [5.6–6.3] |

These are isolated page-side operations, excluding decode, worker conversion
to Float32Array, message transfer and worklet processing.

The Live Playwright tests split the scheduler AudioWorklet output into two
analysers. In Chromium, Firefox and WebKit, a left-only 440 Hz WAV produced
only left output above 0.005 peak, then a right-only 660 Hz replacement
produced only right output above that threshold. This tests routing, not
hardware latency. The loader test splits an 8,193-frame stereo transfer
after 16,384 scalars and again before the last right value. Only the final
write permits publication.

## Offline audio

Run `python3 scripts/check-stereo-samples.py CLI OUT` (add `--baseline` for
the previous CLI). The default now matches explicit preservation. Use
`"channels":"mono"` for the previous mean. Before, either one-sided impulse peaked at
0.025386 on both sides and opposite polarity cancelled. With preservation,
the DSP reads +0.5/−0.5 at frame 240. The filtered voice starts there and
peaks at 241 (absolute 0.071803, RMS 0.000332 per side, correlation −1).
The unused lane of a one-sided impulse stays exactly zero. In the central
50 ms the other tone relative to the intended 440/660 Hz tone measured
−87.62 dB on each side. This projection includes envelope and filter effects.

[Countercurrent](../../examples/stereo-samples/README.md) uses the same
28-second arrangement for all three renders. Legacy and explicit mono WAV
and all 238 onset records matched byte for byte. Raw float results:

| Take | Peak | RMS | Mid RMS | Side RMS | L/R correlation | Fold to mono |
|---|---:|---:|---:|---:|---:|---:|
| A mean | .17996 | .02312 | .02312 | 0 | 1 | 0 dB |
| B preserve | .30087 | .03994 | .02976 | .02665 | .11254 | −2.56 dB |
| C balance automation | .29284 | .03203 | .02454 | .02059 | .17677 | −2.31 dB |

The lower left phrase and delayed higher right answers contribute side energy
in B. Balance attenuates one side at a time in C. Folding B back to mono does
not null against A (difference RMS .00779): the two center gains differ.
Listening copies match whole-track RMS, not perceived loudness. No subjective
listening test or hardware playback measurement was performed.

## Offline recording preparation

The first stereo adapter copied the entire MoonBit array before calling
`Float32Array.from`, then checked the host limit on the page. The worker now
receives fresh interleaved PCM directly. Both Live and CLI check the rounded
destination frame count after decoding but before Float conversion or filtering.

Node 26.13.1, release JS, 48 kHz output, stereo PCM16 WAV, preserve layout.
Medians in ms over seven trials after two warmups, GC before each trial,
including the typed-array conversion but excluding I/O and message transfer:

| Source | First adapter | Direct handoff |
|---|---:|---:|
| 480,000 frames at 48 kHz | 82.93 | 40.63 |
| 44,100 frames at 44.1 kHz | 181.62 | 181.82 |
| 240,001 frames at 8 kHz (over limit) | 2134.64 | 14.52 |

The last case previously produced 2,880,012 scalars only to discard them.
Accepted results matched exactly for both WAV policies and for all nine
factory FLACs in preserve mode. On the 960,000-scalar JS array alone,
`Float32Array.from` took 1.33 ms, `new Float32Array(samples)` 1.20 ms,
allocation plus `.set` 2.69 ms and an indexed copy 5.11 ms. All matched.
Shared-orb contention makes the small differences unreliable; the constructor
is simple, and removing the redundant array is independent of those timings.

Keep the browser factory bank on Web Audio. In Chromium, sequentially decoding
the nine in-memory FLAC files at 48 kHz and copying each mono channel took
108 ms versus 7,541 ms via a reused recording worker (three-trial medians
after one warmup, including worker messaging). Lengths agreed but samples
differed by up to 0.0000271. This compares two complete preparation paths,
not just the decoders, and excludes downloads and worklet registration.
