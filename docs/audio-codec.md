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
file.sample_rate // Int
file.channels    // Int
file.samples     // ReadOnlyArray[Double] (interleaved by channel)
file.source_format // WavSampleFormat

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
file.sample_rate     // Int
file.channels        // Int
file.frame_count()     // Int, samples per channel
file.samples         // ReadOnlyArray[Double] (interleaved by channel)
file.bits_per_sample // Int, 4 to 32
```

Each sample is the stream's integer divided by 2^(bits − 1), so it lies in [-1, 1) and decoding
is lossless. `decode` raises `FlacError` instead of returning samples it cannot vouch for: a
frame whose CRC-8 or CRC-16 fails, frames out of order or repeated (by their coded numbers),
bytes between frames, a frame or sample that does not fit STREAMINFO's sample rate, channel
count, or bit depth, and fewer samples than STREAMINFO's total. With a total, bytes after the
last frame are ignored. `decode` does not check STREAMINFO's MD5.

## Rendering a score to a file (`render`)

[`@render.audio`](../render/README.mbt.md) produces an
independent stereo recording from a `@song.Song` (built from Mini text via `@mini.compile`, a frozen draft, or MoonBit music via `@song.from_pattern` / `@song.from_timeline`).
It provides standard instruments, drums, generated sounds and recordings and renders
at 48 kHz unless you pass `sample_rate`.

```moonbit
let take = @render.audio(@mini.compile("note(\"60 [64 67]\").s(\"piano_c4\")"))
let wav = take.wav(format=PcmI24)
```

`take.samples` is a read-only view of interleaved floats, left first.
`take.frames()` and `take.sample_rate` describe the recording. `wav()`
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
let cue = player.compile(@mini.compile("note(\"60 [64 67]\").s(\"piano_c4\")"))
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

## Write a sound or a loop from the command line

```sh
moondsp phrase.mini -o sample.wav
moondsp phrase.mini --loop -o loop.wav
moondsp song.mini --cycles 16..32 -o chorus.wav
```

The WAV is 16-bit stereo at 48 kHz. Without `--loop`, a song plays once and a
score that repeats plays for one pass. The sound then rings until it is silent,
without new notes. The report says what was played:

```text
A pattern at 108 bpm that repeats every 4 cycles.
...
Played once, it lasts 10.5 s, including 1.6 s of ringing.
```

- A repeating song counts as one pass of its parts.
- A fade or another change that happens only once plays before the pass, and
  takes whole passes.
- When no repeat is found, as with `degradeBy`, or when more than 8 cycles
  would take over three minutes, only the first 8 cycles are played.
- The sound is silent when it stays 75 dB below its peak for two seconds, the
  longest a delay can wait, and no voice is left. A sound that is not over after
  a minute is cut, and the report says so.

`--loop` writes one pass as it sounds when the score has been playing: what rings
from the pass before is in it, and its end goes on where it begins. One-shot
changes are over by then, so a score that fades out leaves a silent loop. A score
that does not repeat, such as a song without `.repeat()`, has no loop and is
refused.

`--cycles` measures and writes only a range, in the cycles that the report gives for each
part. It sounds as it does in the whole score, with what rings into it from before, and
without what rings after it. The report says how much was played before it for that.

A 16-bit file cannot hold a sound above 0 dB. Such a sound is not written: the
command fails, says by how much, and leaves the destination as it was. The report
names the parts that are too loud when the score is played once. A loop can be
louder, since it holds what rings from the pass before. `--normalize -1` scales the sound to a peak of −1 dB. One
gain, from the loudest sample of what is written, scales the whole file and both
channels. Targets run from −90 to 0. This is sample-peak normalization, not
loudness or true-peak normalization. The report describes the sound before it.
Silence can be written, but not normalized.

For another length, ending or format, use `@render.audio`.

## Sync visuals to a sound

```sh
moondsp examples/kalimba-garden.mini -o song.wav -o notes.jsonl
```

A `.jsonl` file holds one UTF-8 JSON object for each note of the mix, each
terminated by LF. It can be written without the WAV. Without notes the file is
empty. For example, `echo 's("piano_c4").slice(16, "0")' | moondsp - -o beat.jsonl`
writes one row, with a `playback` snapshot from when the note starts:

```json
{"seq":0,"sample":0,"seconds":0,"kind":"play","sound":"piano_c4","pitch":60,"note":"C4","part":null,"layers":[],"playback":{"duration_samples":96000,"duration_seconds":2,"gain":1,"pan":0,"slice":{"start":0,"end":0.0625,"rate":1}}}
```

`sample` counts stereo frames from the start of the WAV of the same run, at
48 kHz. With `--loop` or `--cycles`, only the notes that start in that pass or
range are written.
`seconds` is `sample / 48000`. Rows follow dispatch order with
nondecreasing `sample`. Use the zero-based `seq` to distinguish simultaneous
notes, even unisons or tones from one chord. `sound` is the name of the
instrument (`note`) or sample (`play`). `pitch` is the dispatched MIDI pitch,
including fractions, also for a drum that sounds the same at any pitch. `note`
is the corresponding pitch name (such as `"C4"` or `"A4"`) for integer MIDI
pitches, or `null` for microtonal pitches.

Each row also records its score origin (resolved outside the audio callback):

- `part`: for song parts, `{"id", "name", "section"}`; `null` for standalone
  patterns.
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
about loudness, audibility, voice lifetime or release.

Every onset comes before the score stops, including notes rounded to the first
frame of a new block. Part ranges stop at that same boundary. Levels, brightness
and notes per second leave out the ring. The peak and the clipping include it.

## Measure each layer

The report measures every used `let`, and every branch of the stack that a
pattern is, such as a `$:` line, while the score plays once.
`Player::observe_voices` gives a host the same audio: what each voice adds to the
mix, after its gain, pan and ducking.

Layer levels exclude shared instrument bodies, the reverb, the delay and the
master, so they do not add up to the mix's. `room` and `delay` are the layer's
average sends, weighted by the energy of its notes, and missing for a layer
without sound.

The CLI writes down the notes after each block of up to 128 frames. Mini admits
at most 256 events per query. The scheduler first dispatches any events that
rounded up to this block's first frame from the previous query. It clears those
before running the current query, so the log reserves 512 slots for both sources.
Overflow fails the run rather than dropping notes. The whole stereo PCM is held
in memory.

Each run replaces the files it names, and never adds to them. The CLI refuses to
write over the score, `samples.json`, any recording that it lists, or a symbolic
link.

Every file is written and synced beside its destination before any of them takes
its name, in the order given. If a later rename fails, the error names the files
already written. A refused score exits 2, and any other failure 1.
