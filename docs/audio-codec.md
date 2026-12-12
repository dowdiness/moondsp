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

`render` plays a score from its beginning on a `Player` you built and returns exactly the frames
you asked for, as interleaved stereo samples, left first. It encodes no format itself:

```moonbit
let sample_rate = @moondsp.SampleRate(48000.0)
let player = @player.Player(
  @moondsp.DspContext(sample_rate~, block_size=128),
  @sounds.standard(), // the sounds the browser plays
)
guard player.set_gain(0.3) else { abort("0.3 is in 0..1") } // a gain outside 0..1 is refused
let playable = @mini.PlaybackInput::text("song(section(\"a\",2,note(\"60 [64 67]\")),part(\"a1\",\"a\"))")
  .playable_within(player.query_window())
let score = @player.Score::from_mini(playable)
// Score::end is None for a pattern or a repeating song, which never end.
let end_sample = score.end().bind(end_ => player.sample_at(score, end_)).unwrap()
let samples = @render.render(player.cue(score), @render.Frames(end_sample + 48000L)) // one second of tail
let bytes = @wav.encode_from_float(format=PcmI24, sample_rate=48000, channels=2, samples~)
```

`Frames(count)` raises `FramesOutOfRange` unless 0 ≤ count ≤ 1073741823, so rendering itself only
raises `RenderError`: `Faulted(FaultReason)` if the player has faulted or faults while rendering.
`Player::cue` raises `AdmissionError` when the player cannot play the score, without touching it. [`examples/render-to-file`](../examples/render-to-file/README.md)
writes the result to disk on the native target.

`render_with_blocks(cue, frames, after_block)` returns the same read-only PCM
view and calls the host after each copied block, including a partial final one.
It propagates host errors and never calls the host for zero frames. The host
must reserve the cue's player until the call returns.

The higher-level `cli/render` package exposes one async `render` function.
Each call owns its player, so a nested render cannot replace the outer
render's observer. Pass `on_onset_json` to receive each main-mix onset as
a JSON string without the line ending. Omitting it skips event storage and
serialization. The observer is removed before solos and on failure.

Use `moondsp render --out mix.wav --normalize -1 score.mini` to set the sample
peak of the exported Float32 stereo WAV to −1 dBFS. One gain scales the whole
file, including the tail, without changing the stereo balance. Targets must
be finite, at most 0 dBFS, and round to a nonzero Float32 amplitude. This is
sample-peak normalization, not loudness or true-peak normalization. Silent
renders cannot be normalized: the command fails without writing or replacing
the destination. The report's stats and layer warnings remain pre-normalization;
the export result is reported separately. Without `--normalize`, WAV output
retains the default headroom, and silent renders can still be exported.

## Sync visuals to a render

```sh
moondsp render examples/kalimba-garden.mini --out song.wav --events events.jsonl
```

`--events` writes one UTF-8 JSON object per tracked main-mix dispatch, each
terminated by LF. It works without `--out` and leaves the stdout report
(`--format text` or `json`) unchanged. With no dispatches the file is empty.
For example, `echo 's("bd")' | moondsp render - --cycles 1 --tail 0 --events beat.jsonl`
writes this single line:

```json
{"schema":1,"type":"onset","seq":0,"sample":0,"sample_rate":48000,"kind":"hit","sound":"bd","pitch":null}
```

In schema 1, `sample` counts stereo frames from zero at the start of the WAV.
Divide by `sample_rate` for seconds. Rows follow dispatch order with
nondecreasing `sample`. Use the zero-based `seq` to distinguish simultaneous
notes, even unisons or tones from one chord. `sound` is the canonical drum
(`hit`), instrument (`note`) or sample (`play`) name. `pitch` is null for
drums and the dispatched MIDI pitch, including fractions, otherwise.

Muted and zero-gain dispatches count. Rests do not. An onset says nothing
about loudness, audibility, voice lifetime or release. The line count equals
`stats.onsets`. `--cycles` and `--tail` select the same interval as the WAV,
excluding its end. Extending a loop's tail can include new triggers without
moving earlier ones. `--layers` adds no solo triggers. `--normalize` requires
`--out` and changes only the WAV samples.

The CLI drains events after each 128-frame block. Mini admits at most 256
events per query. The scheduler first dispatches any events that rounded up
to this block's first frame from the previous query. It clears those before
running the current query, so capture reserves 512 slots for both sources.
Overflow fails the render rather than dropping events. There is no separate
whole-song event buffer. The renderer still holds the whole stereo PCM in
memory, even with `--events` alone.

Use distinct regular file paths for the outputs. Neither can replace the
score or any FLAC loaded from the external sample bank. The CLI checks
resolved paths, including existing symlinks. It stages each output in a new
file in the destination directory. A refused score exits 2. Overflow, render,
normalization and I/O errors exit 1. Neither destination changes until the
event stream has flushed and any requested WAV is ready. The CLI renames the
WAV first, then the JSONL. If that last rename fails, the new WAV remains
and the previous event file stays intact.

## Support matrix

| Capability | js | wasm-gc | native | Notes |
|---|---|---|---|---|
| WAV decode/encode | ✅ | ✅ | ✅ | Pure MoonBit, no FFI |
| FLAC decode | ✅ | ✅ | ✅ | Pure MoonBit, no FFI |
| Offline render | ✅ | ✅ | ✅ | Pure MoonBit; the example CLI writes files on native only |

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
