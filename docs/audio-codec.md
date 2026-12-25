# Audio codecs: WAV (`codec/wav`) and FLAC (`codec/flac`)

`codec/wav` gives moondsp a pure MoonBit WAV reader and writer, and `codec/flac` a FLAC reader,
with no FFI; both build for js / wasm-gc / native. Both are offline only: the audio path must
not call them, because they allocate their results (ADR-0036, ADR-0041).

| Package | Responsibility | Dependencies |
|---|---|---|
| `codec/wav` | RIFF/WAVE decoding and encoding | core only |
| `codec/flac` | FLAC decoding | core only |

## WAV (`codec/wav`)

`decode` reads RIFF (little-endian) and RIFX (big-endian) files in PCM u8/i16/i24/i32 and IEEE
float32/64, including WAVE_FORMAT_EXTENSIBLE, and skips unknown chunks. `encode` writes RIFF, with
EXTENSIBLE for more than 2 channels.

```moonbit
// Decode: interleaved finite Double samples (PCM in [-1, 1))
let file : WaveFile = @wav.decode(bytes)
file.sample_rate() // Int
file.channels()    // Int
file.samples()     // ReadOnlyArray[Double] (interleaved by channel)
file.source_format() // WavSampleFormat

// Encode: six sample formats; more than 2 channels writes EXTENSIBLE; an odd data chunk is zero-padded
let bytes : Bytes = @wav.encode(format=PcmI16, sample_rate=48000, channels=2, samples~)
```

Samples are finite reals with nominal full scale ±1. PCM rounds to the nearest step, ties to
even (as ffmpeg does), and clamps; float formats do not clamp. Both directions raise `WavError`
for anything a WAV file could not describe exactly, so every decoded file can be encoded again.

For `ArrayView[Float]`, `encode_from_float` widens each sample without copying
the array. Pass `map_sample` to supply a transformed sample instead; the
encoder validates the mapped values against the output format.

## FLAC (`codec/flac`)

`decode` reads a whole FLAC stream (RFC 9639): bit depths from 4 to 32, one to eight channels,
independent, left/side, right/side, and mid/side stereo, CONSTANT, VERBATIM, FIXED, and LPC
subframes, wasted bits, Rice and Rice2 residuals with escapes, and fixed or variable block
sizes. STREAMINFO must be the first metadata block, as RFC 9639 section 8 requires; decode
skips every other block.

```moonbit
let file : FlacFile = @flac.decode(bytes)
file.sample_rate()     // Int
file.channels()        // Int
file.frame_count()     // Int, samples per channel
file.samples()         // ReadOnlyArray[Double] (interleaved by channel)
file.bits_per_sample() // Int, 4 to 32
```

Each sample is the stream's integer divided by 2^(bits − 1), so it lies in [-1, 1) and decoding
is lossless. `decode` raises `FlacError` instead of returning samples it cannot vouch for: a
frame whose CRC-8 or CRC-16 fails, frames out of order or repeated (by their coded numbers),
bytes between frames, a frame or sample that does not fit STREAMINFO's sample rate, channel
count, or bit depth, and fewer samples than STREAMINFO's total. With a total, bytes after the
last frame are ignored. `decode` does not check STREAMINFO's MD5.

## Rendering a score to a file (`render`)

[`@render.audio`](../render/README.mbt.md) produces an
independent stereo recording from Mini text, a frozen draft, or MoonBit music.
It provides standard instruments, drums, generated sounds and recordings and renders
at 48 kHz unless you pass `sample_rate`.

```moonbit
let take = @render.audio("note(\"60 [64 67]\").s(\"piano_c4\")")
let wav = take.wav(format=PcmI24)
```

`take.samples()` is a read-only view of interleaved floats, left first.
`take.frames()` and `take.sample_rate()` describe the recording. `wav()`
defaults to `PcmI16`. See the [file example](../examples/render-to-file/README.md)
for writing these bytes on native and Wasm.

The default length is one pattern cycle or a whole pass of a song,
including a repeating song. Pass `length=Seconds(3)` to play three
seconds at any rate.
Use `length=Cycles(2)` for two cycles or `length=Frames(144000)` for a
precise number of frames. Add `ending=LetRing(Seconds(2))` to keep
two seconds of decay after the phrase or `ending=KeepPlaying(Seconds(2))`
to continue playing the score. The default is `Cut`.
A request outside the supported range, invalid music or a rejected note
raises `RenderError`.

Use `@render.player()` to keep a performance running. Compile a cue and
inspect `cue.samples()` to see which waveforms it can use. Starting or
replacing the cue loads any missing waveforms from the standard bank.
Call both operations outside the audio callback. See
[Choosing the samples to load](../player/README.mbt.md#choosing-the-samples-to-load)
to supply your own bank.

```moonbit
let player = @render.player()
let cue = player.compile("note(\"60 [64 67]\").s(\"piano_c4\")")
cue.start()
let recording = @render.capture(player, Seconds(1))
let bytes = recording.wav()
```

The length must fit in 0 through 1,073,741,823 stereo frames.
`capture` raises `CaptureError::InvalidLength` for an invalid request
before consuming any blocks. It raises `CaptureError::Faulted` if
the player faults. The final block stops at the requested frame.
Consecutive captures preserve the waveform across the cut. Successive
`Cycles` requests share the rounding of their musical endpoints.
`CaptureError::RejectedNotes(count)` reports notes refused during this
take. The player has advanced by the requested length. Independent calls
to `@render.audio` report the same condition as
`RenderError::RejectedNotes(count)`. Intentional silence is valid.
`capture_with_blocks(player, length, after_block)` calls the host after
each copied block, including a partial final one. It propagates host errors
and never calls the host for zero frames. Keep the player exclusive until
the call returns.

## Export a loop or a sample

```sh
moondsp render phrase.mini --out sample.wav
moondsp render phrase.mini --cycles 4 --out loop.wav
```

Without `--cycles`, a song plays once and a loop plays one pass. The sound
then rings until it is silent, without new notes. The report says what was
played:

```text
phrase.mini: pattern, 120 bpm, 9.24 s
one pass of the loop, 4 cycles; rings 1.2 s
```

- A repeating song counts as one pass of its parts.
- A fade or another change that happens only once plays before the pass, and
  takes whole passes.
- When no repeat is found, as with `degradeBy`, or when more than 8 cycles
  would take over three minutes, the render plays the first 8 cycles.
- The sound is silent when it stays 75 dB below the render's peak for two
  seconds, the longest a delay can wait, and no voice is left. A sound that is
  not over after a minute is cut, and the report says so.

`--cycles N` stops after exactly N cycles, without the ring. Use it for a file
that loops, with the pass from the report as N. N is a whole number, so a
repeating song of 3/2 cycles needs 3. It counts from the start of the score, so
a fade is recorded with the loop.

The higher-level `cli/render` package exposes one async `render` function
that chooses in the same way, unless it is given `cycles`. For another length
or ending, use `@render.audio`.
Each call owns its player, so a nested render cannot replace the outer
render's observer. Pass `on_onset_json` to receive each main-mix onset as
a JSON string without the line ending. Omitting it skips event storage and
serialization. The observer is removed when the render ends or fails.
The result exposes read-only views of the samples, sections and layers.
`RejectedNotes(count)` tells you how many notes the bank refused.
`Unplayable(reason)` reports a playback fault.

Use `moondsp render --out mix.wav --normalize -1 score.mini` to set the sample
peak of the exported Float32 stereo WAV to −1 dBFS. One gain scales the whole
file, including the tail, without changing the stereo balance. Targets must
be finite, at most 0 dBFS, and round to a nonzero Float32 amplitude. This is
sample-peak normalization, not loudness or true-peak normalization. Silent
renders cannot be normalized: the command fails without writing or replacing
the destination. The report's stats and layer warnings remain pre-normalization;
the export result is reported separately. Without `--normalize`, WAV output
retains the default headroom, and silent renders can still be exported.
The ring does not change the samples before it.
A later peak can change the gain applied to the entire normalized file.

## Sync visuals to a render

```sh
moondsp render examples/kalimba-garden.mini --out song.wav --events events.jsonl
```

`--events` writes one UTF-8 JSON object per tracked main-mix dispatch, each
terminated by LF. It works without `--out` and leaves the stdout report
(`--format text` or `json`) unchanged. With no dispatches the file is empty.
For example, `echo 's("piano_c4").slice(16, "0")' | moondsp render - --cycles 1 --events beat.jsonl`
writes an onset row with a dispatch-time `playback` snapshot:

```json
{"seq":0,"sample":0,"seconds":0,"kind":"play","sound":"piano_c4","pitch":60,"note":"C4","part":null,"layers":[],"playback":{"duration_samples":96000,"duration_seconds":2,"gain":1,"pan":0,"slice":{"start":0,"end":0.0625,"rate":1}}}
```

`sample` counts stereo frames from zero at the start of the WAV at the render
rate (48 kHz, also reported in the JSON render report's `format.sample_rate`);
`seconds` is `sample / 48000`. Rows follow dispatch order with
nondecreasing `sample`. Use the zero-based `seq` to distinguish simultaneous
notes, even unisons or tones from one chord. `sound` is the name of the
instrument (`note`) or sample (`play`). `pitch` is the dispatched MIDI pitch,
including fractions, also for a drum that sounds the same at any pitch. `note`
is the corresponding pitch name (such as `"C4"` or `"A4"`) for integer MIDI
pitches, or `null` for microtonal pitches.

Each row also records its score origin (resolved outside the audio callback):

- `part`: for song parts, `{"id", "name", "section", "repetition"}` with a
  1-based `repetition` count; `null` for standalone patterns.
- `layers`: outer-to-inner array of enclosing `let` definition names, or `[]`
  for unnamed inline events.

The `playback` snapshot captures dispatch-time voice parameters without
allocating inside the render callback:

- `playback.duration_samples` and `playback.duration_seconds`: non-negative
  scheduled gate duration in stereo frames and seconds. Reflects `.gate(...)`
  and `.hold(...)` (`attack + hold`), is not clipped at the render cutoff, and
  is distinct from audible ADSR release or decay.
- `playback.gain` and `playback.pan`: onset control snapshot at dispatch
  (linear voice gain multiplier before envelope/master, and stereo pan in
  `[-1, 1]`), including continuous signals sampled at onset and voice-pool
  defaults (`1` for gain, `0` for pan) when omitted. Inapplicable or unbound
  controls are `null`, distinct from `0`.
- `playback.slice`: for `kind: "play"` only (`null` for `note`), the
  normalized `[0, 1]` source bounds (`start`, `end`) and resolved signed
  playback `rate` in waveform frames per output frame (combining `loopAt` tempo
  fitting, root-pitch transposition, and signed `speed`; `null` if the slot has
  no committed recording).

Muted and zero-gain dispatches count. Rests do not. An onset says nothing
about loudness, audibility, voice lifetime or release. The line count equals
`stats.onsets`, with or without `--layers`. `--normalize` requires
`--out` and changes only the WAV samples.

In the JSON render report, `frames` counts all stereo frames and
`tail_frames` counts the ring after the score stops (zero with `--cycles`).
`length` says how much of the score was played and why, and `cut_ringing`
whether the sound was cut before it was silent. Every onset satisfies
`0 <= sample < frames - tail_frames`, including notes rounded to the
first frame of a new block. Section ranges stop at that same boundary, and
silence checks cover only the parts that end by it. A checked note is still
measured for as long as it sounds. The mix's levels include the decay, and
layer levels do not. The overall `notes_per_second` uses the full file duration.

## Measure each layer

`--layers` measures every used `let` while the score plays once. The WAV and
the mix's stats are the same with and without it. `Player::observe_voices`
gives a host the same audio: what each voice adds to the mix, after its gain,
pan and ducking.

In the JSON report, `layers[].before_mix` holds a layer's levels, brightness,
onsets and `sections`. They exclude shared instrument bodies, the reverb, the
delay and the master, so they do not add up to `stats`. `room` and `delay` are
the layer's average sends, weighted by the energy of its notes, and `null` for
a layer without sound. A report with these fields has `schema: 2`.

The CLI drains events after each block of up to 128 frames. Mini admits at most 256
events per query. The scheduler first dispatches any events that rounded up
to this block's first frame from the previous query. It clears those before
running the current query, so capture reserves 512 slots for both sources.
Overflow fails the render rather than dropping events. There is no separate
whole-song event buffer. The renderer still holds the whole stereo PCM in
memory, even with `--events` alone.

You can render again to the same WAV and JSONL paths. Each run replaces the
previous files rather than appending events. Use distinct paths. The CLI
rejects output symlinks, the input score and FLAC files loaded from the
external sample bank.

The CLI writes and syncs both requested files in their destination directories
before replacing either one. It renames the JSONL first, then the WAV. If the
last rename fails, the new event file remains, the previous WAV stays intact,
and the error names the file already written. A refused score exits 2. Overflow, render, normalization and I/O
errors exit 1.

## Support matrix

| Capability | js | wasm-gc | native | Notes |
|---|---|---|---|---|
| WAV decode/encode | ✅ | ✅ | ✅ | Pure MoonBit, no FFI |
| FLAC decode | ✅ | ✅ | ✅ | Pure MoonBit, no FFI |
| Offline render | ✅ | ✅ | ✅ | Pure MoonBit; the `moondsp` command line writes files on native and wasm |

## Tests

The contract of `codec/wav` is defined by the QuickCheck properties in
[`codec/wav/wav_spec_test.mbt`](../codec/wav/wav_spec_test.mbt), each a named rule listed at the
top of that file. Expected values come from the format itself, not from the code under test, and the
generators favor full scale, half steps, values past ±1, non-finite input, and header
fields at their limits. `wav_test.mbt` keeps hand-built examples, and
`ffmpeg_crosscheck_test.mbt` decodes three small files that ffmpeg wrote (24-bit
EXTENSIBLE, float32 with a fact chunk, and 16-bit with LIST metadata), embedded as hex, and checks that they
return exactly the samples ffmpeg was given. Regenerate it with ffmpeg on PATH:

```sh
NEW_MOON_MOD=0 moon run scripts/gen_wav_fixtures --target native
```

The contract of `codec/flac` is defined the same way, in
[`codec/flac/flac_spec_test.mbt`](../codec/flac/flac_spec_test.mbt). Its streams come from a FLAC
writer in the test that makes each choice RFC 9639 allows at random, so the expected samples are
the ones it encoded. `encoder_crosscheck_test.mbt` decodes six files that libFLAC's `flac` and
ffmpeg wrote, including the first 512 samples of the sample bank's `kalimba_g5`, and checks that
they return exactly the samples each encoder was given. Regenerate it with flac, metaflac, and
ffmpeg on PATH:

```sh
NEW_MOON_MOD=0 moon run scripts/gen_flac_fixtures --target native
```

## License and sources

- New code in this directory follows the repository LICENSE (Apache-2.0)
- The WAV codec design follows the module of the same name in [yabaobao070510/moonvoice](https://github.com/yabaobao070510/moonvoice)
  (Apache-2.0); the code is an independent implementation
- `codec/flac` is ported from [Xcsa-ee/moonflac](https://github.com/Xcsa-ee/moonflac) (Apache-2.0,
  Copyright Xcsa-ee) at commit `151a1ac`, by e780671166-netizen in
  [#287](https://github.com/dowdiness/moondsp/pull/287), with moonflac's later decoder fixes, and
  modified for moondsp; each file keeps a notice of its source
- AI tool use: the codec code was generated with AI assistance; its correctness is backed by the tests above and
  the external ffmpeg cross-check
