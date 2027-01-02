# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### A refusal says the limit that was passed

- A score that is refused before all of it is counted is told the limit, as in `compiled size (more than 131072)`.
  ([#912](https://github.com/dowdiness/moondsp/issues/912))
- What had two limits under one name has a name for each: `layers` (2,048) apart from `compiled size` (131,072 words),
  and `edit matching` (524,288 words) apart from `notation`. The report lists them apart, each with its own advice.
- A score of the API that is nested too deep is refused with the limit, and no longer with `nesting depth 0`.
- **Breaking:** `@song.PlaybackBudget` has `Members` and `Comparison`. `@song.SongLimit::Exhausted` is
  `Exhausted(budget, at~, limit~)`, and `Nesting` has its `limit~`. `@mini.SourceLimit` has the limits of a song in
  `Song(SongLimit)` instead of a copy of each.

### Limits that only stop what no computer plays

- A score may be much larger before it is refused. The notes that a block meets are counted at 1000 BPM whatever the
  tempo, so a score at 125 BPM was refused for an eighth of what it seemed to need ([measured](docs/performance/2027-01-02-looser-limits.md)). A score
  near them can be too much for a slower computer. Then there are gaps, and the editor says that the computer was too slow.

  | | Before | Now |
  |---|---:|---:|
  | Notes at once | 256 | 2,048 |
  | Pattern lookups, pattern steps | 3,500 each | 28,000 each |
  | Control reads | 8,192 | 65,536 |
  | Nesting: of calls and brackets, and of what is played | 32, 64 | 128, 256 |
  | Members of a score, parts of a song | 256, 128 | 2,048, 1,024 |
  | Characters of a text | 65,536 | 262,144 |
  | Sounds after phrases, as in `.echo(0.3)` | 64 | 256 |
  | Calculations of the sounds of a text | 4,096 | 16,384 |
  | `.ply(n)`, `@n` | 64, 16 | 4,096, 1,024 |
  | Cycles until a pattern repeats | 1,024 | 10,000,000 |

- Signals that only stand beside each other no longer add up to a refusal for time precision: seven with different
  periods on one phrase were refused. Nor do small shifts on one grid, as in `.early(0.001).early(0.003)`.
- The weights and repeats in the pattern editor go up to 1,024. They went up to 16, and the weights of a group to 256
  together.
- `@harmony.PlanBudget` allows 1,024 steps, 1,024 candidates for a step and 1,048,576 evaluations unless told otherwise, in place
  of 128, 64 and 4,096, and so do the chords of a score.
- The command writes down any number of notes that begin in one block.
- **Breaking:** `@player.MAX_BINDING_DEPTH` and `@scheduler.MAX_BINDING_DEPTH` are gone. What holds the names of a note grows with
  the score. The browser package still reports a note only if it is in at most 32 names.

### A plate, a bar or a bell

- `@dsp.ModalBank(steps)` rings like a struck body: each `@dsp.ModeStep(hz~, decay_seconds~, sample_rate)` is a tone that
  falls by itself (#575). Another strike weight changes only what is struck from then on, and another pickup weight only
  what is heard. It works in `Float` and allocates nothing once it is made.
- `DspValueError` has a new case, `InvalidMode`.

### A small room for an embedded target

- `@dsp.MonoReverb(sample_rate, decay_seconds?, damping?)` is a mono reverb that works in `Float` and remembers 12.4 KB at
  22,050 Hz (#719). It gives only the reverb, allocates nothing once it is made, and noise comes out about as loud as it
  goes in, whatever the decay, and quieter with damping.

### A wave to move something slowly

- `@dsp.Lfo(shape, seed?)` plays a sine, a triangle, a `RandomWalk`, which goes smoothly to a new random value in each
  cycle, or `RandomSteps`, which jumps to one, as a sample-and-hold of noise (#721). It works in `Float`, allocates nothing once it is made, and the same
  seed gives the same values. `tick(step~)` takes the rate, so the rate can move too. `@dsp.unipolar` maps its [-1, 1] to [0, 1].

### The cycle of a part

- While a song plays, the playback details of the web editor say which cycle each part is in, as in `verse: cycle 5`. That is
  the number for `.loopCycle(...)` in its section. `Player::playing_parts` and four exports of the browser package give it
  (#726). `@identity.decode_name` gives back a name that `encode_name` encoded.

### How loud a song is

- The report of `moondsp song.mini` gives the loudness of all that was played in LUFS, its range in LU and its true peak in
  dBTP, as a streaming service measures them (ITU-R BS.1770, EBU Tech 3342). They are of the sound before `--normalize`.
  A sound too short or too quiet for one of them says so (#596).

### Scales for live instruments

- `@harmony.Scale` names seven scales: major, natural minor, both pentatonics, dorian, mixolydian and lydian (#722).
  `degree_to_midi(root, degree)` is the note of a pad: degree 1 is the root, 8 is an octave up in a scale of seven tones, and
  0 is the tone below the root. `quantize(root, note)` is the nearest tone, the lower of two equally near.
- Both always give a tone of the scale inside MIDI and allocate nothing, so a pad's press may call them.

### More layers before a score is too large

- The live editor and the command no longer refuse a score for "pattern work". It counted work that playing no longer does.
  Five to nine lines of four notes, each with `.off`, `.superimpose` and `.jux`, were refused and now play (#893,
  [measured](docs/performance/2027-01-01-what-the-work-limit-counts.md)).
- **Breaking:** `@song.PLAYBACK_WORK_LIMIT` is `PLAYBACK_VISIT_LIMIT`, and no longer limits `QueryWork`, which is now only for
  what asks a pattern outside of playback. `@song.check_expr_limits` has to be given its `work_limit`, and
  `@score.QueryCost` has no `fixed_work`.

### A clock's block is read through the block

- **Breaking:** `@transport.Clock::next_block(frames)` takes the place of `begin_block` and returns the `Block` it opened, or
  `None`. `Track::next(block)` and `Track::next_hit(block)` read it. A track cannot be read without the block, so a part that
  follows another part's clock can no longer read before the clock has moved: that gave every step one block late, with no sign (#882).
- **Breaking:** `Track::begin_block`, `borrow_next_step`, `next_step`, `next_onset` and the `NextStep` type are gone. Both reads
  return the track's reused `StepView`: match `Some({ index, offset, payload })` and `None`, and copy what you keep.
- **Breaking:** `Sequencer` is gone. Make a `Clock::at_start(tempo, sample_rate)` and a `Track(steps, clock)`: it was the two
  together, and passed its calls on to the clock.
- **Breaking:** `BlockStatus` is gone, and so is `BlockUnread`. A step arrives in its own block or not at all: steps left unread
  when the clock moves on are dropped and never played late.
- **Breaking:** a stopped clock and a clock at its limit both give `None`. At the limit `is_running()` is still true.
- **Breaking:** a track takes edits, its cue and its timing at its first read of a block. Its playhead
  is the clock's position in the pattern of the last block it read, so after an edit it shows the old pattern until that read.
- `Clock::advance` ends the open block once it has moved time.
- Reading only the hits allocates nothing on WasmGC any more: `next_onset` built a value for every hit.

### Held notes, in a render

- A note with `.hold`, or with `.decay` and no `.sustain`, allocated on the audio thread when it started. Its sound is now
  asked before (#749). So did a player whose clock came to its end.
- The native check of a render covers `Player::process`: the score, the voices, the effects and the mix, and what reports
  the voices to the host.

### A range after a short pause

- `--cycles` and `Cue::start_at` sound as the whole score does also where a section comes back after a short pause, and what
  an effect of it remembers is not silence, as in `signal * (1 - signal).ago(0.3)`. In the whole score it was still awake,
  and in the range it started anew (#880). They then play the end of the section before the pause too, and so on if there
  was a short pause before that one. Any other range starts where it did.
- They also play enough before a range for a host's instrument whose voices ring in a shared body.

### Longer texts

- A text can have 65,536 characters, where it was 8,192 (#874). Sounds, comments and the score share them. What a score
  may cost is limited as before: notes at once, control reads, notation, compiled size, the steps of its sounds and their
  past.
- A letter typed in a long song is checked in about a fifth of the time: 56 ms where it was 296 ms, for 49,000 characters
  in the web editor.
- Names of names, more than 512 inside each other, are refused. JavaScript could run out of its stack with them.

### The step of a note, in a render

- `PhaseStep::from_midi(note, rate)` calls no `pow` and allocates nothing, so a voice can ask for the step of a note that
  it chooses in a render, and `.scale(ratio)` detunes it there. The step is unchanged at 22,050, 32,000, 44,100 and
  48,000 Hz for every note. At another sample rate, it can differ by one unit of 2⁻³² turn.
- `MidiNote::clamped(number)` is the nearest MIDI note to a number and cannot fail, so a render can make the note that
  it then plays. `note.hz()` is its frequency, also without `pow`.
- `midi_to_hz` of a whole pitch is the nearest `Double` to its frequency, the same on every target, and twelve
  semitones up is exactly twice the frequency. Its results can differ from before in the last digit.
- **Breaking:** `midi_to_hz` and `hz_to_midi` are in `@pitch`, not in `@dsp`: the frequency of a pitch does not depend
  on a sample rate.

### The programs are modules of their own

- **Breaking:** the command line, the browser programs and the CLAP prototype are the modules `dowdiness/moondsp-cli`,
  `moondsp-browser` and `moondsp-clap`, in `cli/`, `browser/` and `clap/`. None of them is published.
  In the repository the command line is `moon run cli/main`, before `moon run cmd/main`, and build results are in
  `_build/<target>/release/build/dowdiness/<module>/`.

### A smaller package

- The published package has the library only, in 3.1 MB and not 12.2 MB. The command line, the browser and CLAP programs, the
  guides and the examples are in the repository, to which the READMEs link.

### One way to read a score

- **Breaking:** `@score.ScoreReader(pattern).events(during=span)` takes the place of `ScoreVM` and `ScoreProgram`, which are gone with
  `EventBuffer`, `BufferedEvent`, `SignalBus`, `Pattern::compile`, `Timeline::compile` and `@mini.PlaybackInput::compile_program`.
  `Timeline::reader`, `RepeatingTimeline::reader` and `PlaybackInput::reader` make one. The events are the same. Where `.ply` repeats
  a body of several notes, they come in another order, and `bound_controls` has those set closest to the note first (#892).
- **Breaking:** `EvaluatedEvent` has no `reversed`, which nothing read.
- A declared control that is set over notes of several instruments, as in `note("60 62").s("first").param("level", 0.5).s("~ second")`,
  is read only for the notes of an instrument that has it. `events` and captures gave every note the controls of all of them. What a
  player plays was right.
- **Breaking:** `@score.ScoreQueryError` is `TimeOverflow` or `TooLarge`, in place of `VmCompileError` and `VmQueryError`.
  Making a reader cannot fail. There is no limit on references, voices or layers of controls any more: one call refuses a score
  that is nested too deep, that plays more than 65,536 events, or that could take too much work. The work is estimated before
  reading, and the estimate grows fast where sequences, `.struct` or `.slice` are nested: 16 sequences in one another and ten of
  the others are read, where `ScoreVM` read more. No score that a player takes is known to be refused.

### Patterns in turn

- `cat(a, b)` plays patterns in turn, one cycle each, and `cat(3, beat, fill)` three cycles of the first and one of the second.
  Each part keeps its own controls and effects and counts only the cycles that it plays
  ([how it works](docs/mini-notation.md#combine-patterns), #840).
- The parts of a `@score.sequence` keep their controls and effects, which were dropped without a word. A fade in a part lasts for the
  cycles of that part, in `capture_pattern` too.
- A fade that starts late starts as late as its pattern, also at another speed. `.fadeIn(8).late(1).fast(2)` started half a cycle
  after the pattern did.
- The weights in quotes have no limit together (#878). A long pattern with one `@2` was refused, and the same without it was not.
- `<a b c>` is played by whole cycles, as `cat` is, and so patterns with more of them in one another fit the limits. `<a b>?` leaves out
  other steps than before.
- **Breaking:** `@pattern.WEIGHTED_SLOTS_TOTAL_LIMIT`, `InvalidWeightedSlots::TotalWeightExceeded` and `WeightedSlots::then` are
  gone. `WeightedSlots::of(first, rest)` takes all slots at once.

### One error for a score that does not compile

- **Breaking:** `@player.CompileError` tells directly why a score cannot be played: `Source`, `Unfit`, `IncompatibleCatalog` or
  `UnplayableSound`. `AdmissionError`, which held the last three inside `Refused`, is gone.
- **Breaking:** `@render.RenderError::Compile` holds that error. It takes the place of `InvalidSource`, `Refused` and `InvalidMusic`.
- **Breaking:** `@mini.Draft::prepare_playback` is `Draft::playback_input`. The browser export keeps its name.

### Rhythmic structuring with `.struct`

- `.struct("rhythm")` retriggers any pattern on the hits of a boolean rhythm pattern, sampling whatever is sounding at
  each hit's onset (`chord("C Am").struct("t ~ t [t ~]")`, `note("C4 E4 G4 B4").struct("t(3,8)")`). Trigger steps accept
  `t`, `true`, `1`, or `x`; rests accept `~`, `f`, `false`, or `0`; and `-` ties the preceding plain step by one slot
  (`"t - - t - - t -"`).

### Play your own recording

- `catalog.add_recording("breath", file, root="A4")` adds a WAV or FLAC file as a sample. A song that is read with this
  catalog has the file with it, so `@render.audio(song)` and `@render.player()` play it beside the built-in sounds
  ([how](render/README.mbt.md#play-your-own-recording)). `@sample_files.load` does it for all recordings of a manifest.
- `@render` takes only the memory that the samples of a score need, and more when another score needs more
  (`SampleStore::make_room`).
- A player plays any score with the recordings that it was read with: another file with the same name, the same files in
  another order, and more than 64 over time. Before, it refused a score whose samples were not those of its own catalog.
- **Breaking:** `Player(ctx, sounds, samples=Loaded(load))` takes the place of `catalog=` and `missing_samples=`. `load`
  returns the waveform, a `Pcm`, or `None`, and the player writes it to its store. A host that writes to the store itself passes
  `samples=Host(catalog)`, and its notes are silent until it did. `PlayError::MissingSample` is gone, and
  `SampleError::NotInstalled` is `Refused`, with what the store said. The store of a player with a loader comes from
  `@player.sample_store()`, and without one the player raises `NoSampleStore`.
- **Breaking:** `@pcm.decode` and `@presets.generate` give a `Pcm`, and `@presets.register_pcm` takes one. `load_generated`
  always writes the standard ones. `SampleRefused` has the `SampleRegistrationError`.
- `Cue::start` raises `PlaybackChanged` if `between` paused the player or set its tempo. It undid that before.
- `SampleStore::check` says what is wrong with a waveform before it takes any memory.
- **Breaking:** `Cue::start_at(at)` no longer takes the song.
- **Breaking:** `SampleSource::Recorded` is `Bundled`, `External` or `File`. `ChannelPolicy` is in `palette`, and
  `@sample_files.declare_sample(catalog, name, pitch)` is `catalog.add_sample(name, root=pitch)`, whose root is a text now.
- **Breaking:** `presets.Recording`, `presets.generated_frames`, `presets.SampleRefused::OtherRate`, `@recordings.capacity` and
  `RenderError::Store` are gone, as nothing uses them.

### Strings and boxes in a sound

- `.comb(pitch, decay = 1, damp = 0.5)` gives back what goes in after each turn of a pitch, as a string or a wooden box does
  ([how it works](docs/sound-notation.md#strings-and-boxes)). In MoonBit it is `Signal::comb`, and `Comb` in `dsp`.
  It goes down to 20 Hz, and neighbouring notes ring alike.
- [`plucked.mini`](examples/instruments/plucked.mini) has a steel guitar and a kalimba made with it.
- `.vib` moves the `pitch` of a written sound itself, and so all that is made of it: a `.comb`, a time as in
  `self.ago(1 / max(pitch, 20))` and a cutoff as in `.lpf(pitch * 4)`. It moved only the waves.

### One step per cycle

- `<a b c>` inside the quotes plays one step per cycle, in turn: `chord("<C Am F G7>")`, `s("bd <sd cp>")`. It lasts as
  many cycles as it has steps, or as their weights add up to, so nobody counts them for `.slow(4)` or `/4`
  ([how it works](docs/mini-notation.md#inside-quoted-notation), #839). It was refused.
- A bracket that does not fit the one before it is told with both ways to mend it.
- The editor moves the weights in `<...>` by whole cycles, and refuses a change after which it could no longer show the
  pattern. For any pattern of more than 16 cycles it says that this is the reason.

### Shapes in a sound after a phrase

- A sound that follows a phrase can have shapes, which start again from 0 with each note that goes through it:
  `sound pump(signal) { output signal * attack(0.2); }`
  ([how it works](docs/sound-notation.md#after-a-phrase)). It was refused.
- With them, `PatchRuntime` has `start_shapes` and `end_shapes`, and `Patch` has `has_shapes`.

### The notes before a range

- `--cycles` starts early enough for an effect that brings back what it silenced, as `signal.ago(0.5) * signal` does, and
  for one that counts, as `signal.rate(3)`. The notes before the range were missing in it.
- **Breaking:** `Patch::forgets_after` takes the place of `Patch::moves`: the seconds after which what went into a patch
  makes no difference to what it gives.
- `Patch::tail` and `Patch::forgets_after` know that what is multiplied with 0 is silent. With `+ 0 * noise()` in a sound,
  `--cycles` played all of the score before the range, as nothing said that the sound ends.

### Rests before a sound after a phrase

- While a section plays, how long a rest in it was does not change what an effect does to the next note. After a long one
  the past of an effect was silent, also where it is not, as in `signal * (1 - signal).ago(0.3)`: the note was heard only
  after 0.3 seconds.

### A host needs only public packages

- `sample_files` reads and writes the manifest of a project's samples, and `codec/pcm` decodes WAV and FLAC files to PCM
  at the rate of the host. The CLI and the browser editor used both as an internal package.
- `presets/recordings` has the built-in recordings as FLAC files.
- `Cue::start` and `Cue::start_at` have `until`, the frame from which on no note starts. What sounds rings out. A host
  can record a phrase with its tail by calling `process`, as `@render.audio` does.
- `Player::effects_sound` is public, and `StereoView::interleave` copies a block to a stereo recording.
- **Breaking:** `@render.Ending` no longer implements a trait of an internal package, and `@render.RecordingError` is
  gone. What a decoder raises is passed on as it is.
- **Breaking:** `StartError::StartFaulted` is `StartError::Faulted`, as in the other errors of a player.
- The package no longer depends on `dowdiness/incr`, which nothing in it used.

### Numbers that a part of a sound cannot take

- **Breaking:** in a sound, a number outside of what a part takes is refused, as for `q` and times, and also if a score sets it: an amount
  of `warm` and `fold` is from 0 to 100, the bits of `crush` from 1 to 24, a `rate` 0.1 or more and a cutoff 10 or more. It
  counted as the nearest end without a word, so `x.lpf(5)` in a sound played as `x.lpf(10)`. What moves is still held there.
- `dsp` has `Curve::amounts`, and `MIN_HOLD_RATE_HZ` is a `Double`.

### One list of nodes, and one struck level

- **Breaking:** `PatchBuilder::decay(gate?, time~)` is `PatchBuilder::shape(gate?, decay~)`, which sounds the same.
  Give a bound `decay` a default, as without one it is a shape with no decay. Outside a graph,
  `@dsp.Decay` is a `Shape` with only a `decay`. `NodeKind` has no `Decay`.
- **Breaking:** `begin`, `end` and `loop_samples` of `sample_player`, and `delay_s` and `feedback` of `delay`, have their
  defaults as other settings do, so they no longer take an `Option` with `begin?=`.

### A time ago that nothing limits

- **Breaking:** in a sound that a note plays, a time ago that moves is refused if the text does not say how long it can get,
  as it was after a phrase. It was held at 2 seconds without a word, so `x.ago(3 + 0.001 * noise().lpf(100))` came after 2.
  Limit it: `min(2 * time, 0.5)` ([the past](docs/sound-notation.md#the-past)).

### Parts of `dsp` that nothing used

- **Breaking:** `SoftSaturator`, `saturate_sample` and `DcBlocker` are gone, with `InvalidSaturationDrive` and
  `InvalidAsymmetry`. `Waveshaper` with `Warm` bends a wave with far fewer wrong tones, and
  `OnePoleHighPass` takes away what is constant.

### A room and a delay before a sound

- `.room` and `.delay` can stand before a sound that follows a phrase, which then hears them:
  `.room(0.5).crunch()` bends the room too ([how it works](docs/sound-notation.md#after-a-phrase)). It was refused.
- **Breaking:** `EffectFeed` has three buses, `dry`, `reverb` and `delay`, and what it did is done by each `FeedBus`.
- **Breaking:** `scheduler.PlayableEffect` has `hears_room` and `delay`.
- `dsp` has `is_audible`, and `StereoReverb` and `StereoDelay` have `past`, `longest_way` and a `frames` for `process`.

### Mistakes in sounds that nothing uses

- A wrong number in a sound for other sounds, or for after a phrase, is told while nothing uses the sound, as in one
  that a note can play. What depends on an input is still told where the sound is used
  ([when](docs/sound-notation.md#sound-notation), #806).
- **Breaking:** a shape that an input has by itself is refused if it is wrong in every use, as in
  `sound part(x, swell = decay(9999)) { ... }`, also if each call gives another one.

### What to change in a score over a limit

- What a refusal names in a sequence is chosen at the speed at which it plays. Under `.fast`, `.slow`, `.ply`, `.scramble`,
  `.slice` and others, and in a sequence inside another, it was often a step that was light. It can still be one that is not
  quite the heaviest ([how often](docs/performance/2026-12-31-the-heaviest-slot-at-its-speed.md), #800). What is refused is
  the same.

### Divide, max and min in a sound

- A sound can divide by a value that moves, and `max(a, b)` and `min(a, b)` are the larger and the smaller of two
  ([how to use them](docs/sound-notation.md#divide-max-and-min)): for an even level, a rectifier, a pulse whose width moves
  or a string at the pitch of the note. A divisor that can come to 0 is refused, with what to write instead (#858).
- With them, `Signal` has `/`, `max` and `min`, and `dsp` has `Calculation`, `Range` and `LEAST_DIVISOR`.
- **Breaking:** `NodeKind` has `Calculate`, also for a product, and no `Mul`.
- A note whose sound comes to rest at a number that is then taken away, as `max(x, 0.1) - 0.1`, is known to end.

### One level for a score

- **Breaking:** a score is as loud in the live editor and in `@render` as in a file of the `moondsp` command,
  sample by sample. Each had a level of its own: 0.6, 0.5 and 0.3. Now all have that of the command, which is
  6 dB less than before in the editor, and 4.4 dB less in `@render`. So a score that the command calls free of
  clipping does not clip in the editor any more, and `master` acts on it in the same way.
  `Player::set_gain(0.5)` gives what `@render` gave before.
- In the live editor, a preview of a sound is as loud as the sound in a score. Recordings were five times as loud.
- `Player::gain` is the output gain.
- **Breaking:** the browser program has no `player_set_gain`.

### One text from the page to the player

- **Breaking:** `PlaybackInput::encode_wire` and `PlaybackInput::decode_wire` are gone. The other instance of the
  program gets the text as it is and `PlaybackInput::identities`, and makes the same input with
  `PlaybackInput::identified`. What was sent beside that could be read from the text again, and was only compared with it.
- **Breaking:** in the browser, `score_compile` and `score_take` read the whole text, with its sounds. The numbers
  of a document go with it, through `score_identity_push`.
- **Breaking:** `prepare_playback` of the authoring program calls one function with these numbers, or another with
  what is wrong. It returned JSON.
- A mistake in a sound is told at its place there too.
- **Breaking:** in the browser, `text_clear` and `text_push` give a score and also the name of a sample. They were
  `score_text_clear` and `score_text_push`, and `sample_clear_name` and `sample_push_char`.
- **Breaking:** `CatalogBuffer::stage` takes the `name` of a sample in place of its `name_codes` and `truncated`.
- **Breaking:** in `web/`, `RingWriter.write` takes the two channels as arrays, not as functions, and `loadRecording`
  of `sample-bank.js` gives the data of a recording for the engine. It replaces `decodeRecordedSample`.

### Warm, fold, crush and rate

- A sound can bend a wave: `.warm(amount)` rounds what is loud, and `.fold(amount)` turns it back, again and
  again ([how to use them](docs/sound-notation.md#warm-and-fold)). The amount can be an input, a shape or a wave.
- `.crush(bits)` rounds it to steps of loudness, and `.rate(hertz)` takes it so many times a second, as old samplers
  do ([how to use them](docs/sound-notation.md#crush-and-rate)). `noise().rate(8)` is a new random value eight times a second.
- With them, `Signal` has `warm`, `fold`, `crush` and `rate`, and `dsp` has `Waveshaper`, `Curve` and `SampleHold` (#841).
- **Breaking:** `NodeKind` has two more, `Waveshape` and `SampleHold`.
- **Breaking:** `dsp` has no `Decimator` any more, and `DspValueError` no `InvalidDecimationRatio` and
  `InvalidBitDepth`. Use a `Waveshaper` with `Crush` and a `SampleHold`, whose wrong tones are 13 to 20 dB
  quieter. Each comes half a sample later, and `Crush` does not stop at full scale.

### Fixed in the browser editor

- Pitch controls stay open when the cursor leaves their phrase right after they are opened. They were closed when it came
  back (#854).

### One layout of a score

Sound and timing are as before ([the design](docs/plans/2026-12-30-one-layout-of-a-score.md)). A compiled score is a
little smaller. So one that was just over the limit for its compiled size can be accepted, and
`moondsp check` can name a smaller size.

- **Breaking:** `scheduler.Onset::part_index` is an `Int32?`: `None` for a pattern, which has no parts, and no
  longer -1.
- `meter.MAX_MILLI_BPM` is the fastest tempo, in thousandths of a beat per minute.

### A cleaner saw and square

- The `saw` and `square` of sounds, of `PatchBuilder` and of the browser graphs play far fewer wrong tones
  that belong to no pitch: 22 dB fewer at 1760 Hz. They are as loud as before, but every sound made
  with them changes a little, `strings`, `brass`, `lead`, `acid`, `sawtooth` and the CLAP synth too. An edge
  now passes through the middle, so a saw and a square start at 0. A wave that stands still, as
  `saw(0, x)`, is the same function of `x`.
- A saw or a square whose phase another wave bends has far fewer wrong tones too:
  21 dB fewer for `saw(pitch, 0.3 * sine(pitch))` at 880 Hz.
- **Breaking:** `dsp` has one oscillator. `Oscillator` rounds the edges of `Saw` and `Square`, and
  `BandLimitedOscillator` and `BandLimitedWaveform` are gone, from `moondsp` too. Play a pulse with
  `Oscillator::tick_pulse(step~, width~)`, one sample at a time and with no phase offset.

### Names that say what things are

Sound and timing are as before
([the list](docs/plans/2026-12-30-names-in-the-score-program.md)).

- **Breaking:** what a score writes after a phrase is an effect everywhere, and no longer a "place".
  `PlaceInput` is `EffectFeed`. In `scheduler`, `PlaceSpec` is `PlayableEffect`, `PlaceSpecs` is
  `PlayableEffects`, `PlaceValue` is `ChangingInput`, `no_places` is `no_effects`, and
  `PatternScheduler::places_sound` is `effects_sound`, and `at` takes `effects~` instead of `places~`. In
  `song`, `PlacedEffect` is `EffectCall`. An effect that plays into the mix has `plays_into` `None` instead
  of `into` -1, and its `ways` are `marks`.
- **Breaking:** in `scheduler`, `ExecutableScore` is `PlayableScore`, and its `prepare` is `exchange`.
- **Breaking:** what was called `hums`, of `EffectPatch` and `PlayableEffect`, is `sounds_by_itself`.
- **Breaking:** the `calls`, `passes`, `emitted` and `events` of a `CompileStats` are `node_visits`, `note_visits`,
  `notes_made` and `notes`.
- **Breaking:** `Instrument::is_of_text` is `origin`, a `SoundOrigin`: the `Text` of the score or the `Host`.
  `Catalog::add_instrument` takes `origin?`.
- **Breaking:** `Ago::aim` is `Ago::set_times`.
- In a sound with more than 41 inputs, a fixed value over a pattern for one of them no longer stops a note from
  following the others.

### Effects while a score plays

- A sound that is added before or inside a `.jux`, or taken away there, no longer starts the `ramp`, `.fadeIn` and
  `.fadeOut` of its pattern again. Without a `.jux` they went on already.
- A note that is held in a `.jux` goes back to its side in the gaps of a `.pan` around it, as in
  `.jux(rev()).pan("~ 0.3")`. It stayed at 0.3, unless an effect was in the `.jux`.

### Sounds in the browser editor

- The live editor plays a text with sounds and effects of its own, and changes them while it
  plays (#805). A mistake in a sound is marked at its place. The editor completes the names of the text,
  gives sounds colours, and lists and previews them beside the built-in ones.
- Help says how a sound is written, and has three examples with sounds of their own.
- `@mini.Draft` takes `heading?`, which reads what stands above the score. The draft is then
  the whole text. An edit in a sound that is there touches no identity in the score.
- The package `instrument/text` has that function for sounds, `heading`, and `read`, which is
  `@instrument.read` beside the samples of a catalog, with a `SourceProblem` for a mistake.
- A text that is too long for a `Draft` for a moment keeps the identities in it.
- No sample can have the name of a sound of the text, also if that is an effect or a part of others.
  The command line marks such a sound at its place in the text. It reads the samples of the project
  first, so a mistake in their list is told before one in a sound.
- `Player::sounds` has what the player was made with.
- `@instrument.read` says so when a sound stands below something else than sounds.
- **Breaking:** `@instrument.Document` has `above`, the text of the sounds. A pattern that names
  its fields needs `..`.
- `@mini.vocabulary` has the inputs and effects of the text, and the source `Written` for its sounds.

### Where to change a score that is over a limit

- A refusal for notes at once, pattern work or time precision starts at the call that
  multiplies the count the most, as `file:line:column`, and `moondsp` shows how the count grows call by call along
  the heaviest single pattern. A score at half of such a limit or more shows the same (#819).
- Shares of a limit give the line of a `let`.
- **Breaking:** `BudgetSource::Layer` has `line`, and `BudgetUse` has `steps` and
  `step_lines`. `SourceProblem::at` gives a place for some limits, and `Show` then
  starts with it.
- Live marks that call in the code. Every problem for a page has `at`, or `null`.
- A limit no longer names a light layer when the heavy one stands before an effect.

### A truer count of notes at once

- Scores that split notes with `.ply` or play a dense section twice in a row are no longer
  refused for notes that no block meets (#827). The limits stay as they were.
- Control reads are counted along the way that each note takes. Settings one after another cost
  much less than was counted, so more scores fit in the limit. What notes pass in `.jux` and on
  their way out of a sound was missing, and is counted.

### Sounds that change while they play

- `Player::compile` and `Player::compile_measured` take `sounds?`, and `Cue::start` and
  `Cue::replace` then change the sounds with the score. Notes that sound are played to
  their end as they started (#805).
- The sounds after a phrase change too. In an edited `Draft`, one whose call nobody
  touched goes on with all that is on its way, also through texts with a mistake. All
  others ring out as the old text says, beside the new ones.
- **Breaking:** `AdmissionError` has the case `UnplayableSound`: a score with an added
  sound that makes no voices is refused when it is compiled.
- **Breaking:** `PatternScheduler` takes `sounds : ReadOnlyArray[PoolSpec]` instead of
  pools, and makes the voices itself.
- `Cue::start` and `Cue::replace` take `between?`, which they call after each sound and
  each effect that they had to make. A host that renders ahead can go on in it.
- A score plays without the waveforms that are still on their way to the page.
- `VoicePool::prepare_patch` and `PreparedPatch::install` are the two halves of
  `set_patch`. `Patch` has `Eq`. `Patch::check` and `VoicePool::check` refuse what a
  `PatchRuntime` and a `VoicePool` would.
- The live editor renders in a worker, 60 ms ahead of what is heard, and the audio callback
  only copies (ADR-0059). If the computer is too slow, the music waits,
  no note is lost, and the page says how often it broke off.
- `Cue::words` and `Player::cue_from_words` pass a compiled score from one instance of a
  program to another as numbers.
- **Breaking:** the browser program has `score_compile`, `score_take` and `score_restart`
  instead of the exports for scores in shared memory, for play and pause, and for
  the warm-up. It has no `sample_loaded` any more, which no page called.
- **Breaking:** removed `ScoreChannel`, `SwitchMode`, `Player::transport` and the scheduler's `Stream`.
  `Cue::start`, `Cue::replace`, `Player::play` and `Player::pause` do what they did.
- **Breaking:** removed `StereoDelay::set_taps` and `MasterDynamics::set_glue`. `configure` sets
  everything.

### One command

- **Breaking:** `moondsp <score>` replaces `check` and `render` (#743,
  ADR-0057). It says whether
  the score can be played live, then plays it and says how it sounds, layers
  included. Without a score, it shows examples and every sound a score can name.
- **Breaking:** `-o song.wav` and `-o notes.jsonl` replace `--out` and `--events`.
- **Breaking:** a WAV is 16-bit instead of 32-bit float. A sound above 0 dB is no
  longer written: lower the gains, or add `--normalize`.
- `--loop` writes one pass of a score that repeats, with what rings into it, so
  that it can be played over and over.
- `--compare old.mini` also says what a change did to the sound (#810,
  ADR-0062): how much louder each edited
  line is and where, its other notes, and what it does to the lines that were not edited. The old version may be
  `-`, as from `git show`.
- `Cue::with_tempo` gives the same cue at another tempo. In `mini`, `ScoreLayer::code` and
  `ScoreLayer::definition` say what a layer is written as. `RenderFailure` in `cli/render` has `Old`, `OldTempo`,
  `OtherParts` and `SongAndPattern`.
- The report measures the brightness and the sends of a layer only in the parts that use it, as it does the level.
  A spectrum starts anew where a part starts or ends, so brightness figures of songs change (#810).
- `--cycles 16..32` measures and writes only these cycles, as they sound in the whole
  score (#745, ADR-0060).
  For it, `Patch::tail` says how long a patch sounds after its note, and
  `Cue::start_at` plays a cue from a later sample on, as if from the beginning.
- A section with an echo that plays again is no longer turned down at its beginning.
- **Breaking:** removed the old `--cycles`, which took a length, and `--layers`, `--sample-bank`, `--samples`,
  `MOONDSP_SAMPLES`, `--sample-rate` and `--block-size`. Samples of your own come
  from the `samples.json` beside the score, or in the current directory when the
  score is standard input. Only the recordings that the score plays are opened.
- An unknown sound name is followed by the names that the score can use.
- **Breaking:** a row of the note log has no `repetition` in its `part`, since a
  part is played once.
- **Breaking:** `cli/render` plays an accepted score in steps: `Job`, `Job::load`,
  `Job::play` and `Job::play_loop` replace `render`. `cli/render/limits` is gone.
- `SourceProblem` has a new case, `Answered`: a mistake with what would be right,
  which is the calls that the author may mean, or all calls or sounds that can
  stand there.
- Without a score, `moondsp` also says what a score can say
  (ADR-0058), how long each
  recording is, and which part of it is loud. The report says the last two of the
  samples that the score plays (#697, #818).
- The tables of the syntax reference, which Live shows as its help, are made from
  the same descriptions.
- A refusal shows how the call is written, with an example. An unknown name is
  looked for in what the methods are described with, so `.reverb` leads to
  `.room` (#818).
- **Breaking:** a `.pan` outside -1 to 1 and a `.gain` below 0 are refused, as other
  values out of range are. Before, they gave a warning and the note was not
  played. `Control::admits` refuses them, so patterns built without Mini
  follow the same rule.
- **Breaking:** `Control::domain_text`, which says what `Control::admits`, replaces
  `Control::documented_range`.
- **Breaking:** `cli/check`'s `check` returns the `Verdict` itself, and
  `Catalog::has_control` is gone.
- A sample that a host adds without a description is listed with the note it was
  recorded at, in Live too.
- **Breaking:** `mini`'s `Call` has an `example`, and `cli/render` lost
  `RenderFailure::UnloadableBank`.

### MoonBit 1.0.0-rc3

- Building moondsp now requires MoonBit 1.0.0-rc3 or later: rc2 rejects the
  `pub_struct_all_private` warning name used in the source.
- Public types whose fields were all private are now declared abstract
  (`struct T`), except `ControlValue`, `Tempo` and `ExecutableScore`. Callers
  could not read those fields before, but another package can no longer store
  an abstract type in its own `#valtype`.
- `MidiNote`, `SourceAtomId`, `SourceFrameId`, `DefinitionId`, `ReferenceId`
  and `ReferenceBindingId` expose read-only fields in place of accessor
  methods: `note.number()` is now `note.number`, and `id.epoch()` and
  `id.serial()` are `id.epoch` and `id.serial`.

### Records expose their fields

- Immutable types that already published every field through a method now
  expose the fields instead, and the methods are gone: `rate.hz()` is
  `rate.hz`, and `view.left()` is `view.left`. Values are still built only
  through their constructors. The types are:
  - `dsp`: `SampleRate`, `DspContext`, `StereoBuffer`, `StereoView`,
    `MutStereoView`, `SmoothingTime`, `Bpm`
  - `pitch` and `harmony`: `Interval`, `RootPitch`, `PitchClass`
  - `pattern`: `TimeScale`, `Probability`, `PlyCount`, `SlotWeight`, `Period`,
    `QueryWindow`
  - `identity`, `score` and `song`: `SourceEpoch`, `ReferenceBinding`,
    `ControlSpec`, `SectionLayer`, `SectionOccurrence`
  - `mini`: `SourceRange`, `DraftDiagnostic`, `SourceWarning`, `DelayConfig`,
    `MasterConfig`
  - `player` and `render`: `Score` (`tempo`), `VoicePatch`, `Audio`
  - `codec`: `WaveFile`, `FlacFile`
  - the JavaScript host: `RuntimeFailure` (`native`)
- The string IDs `PatternNodeId`, `SectionId`, `SectionLayerId`,
  `OccurrenceId` and `PatchNodeId` drop `value()`; read `id.0`.

### Unified fixed and patterned controls (#758)

- Unified fixed control values (`.gain(0.5)`) and patterned/signal controls
  (`.gain("0.5 0.8")`, `.gain(sine(...))`) onto one mechanism across all three
  layers: `PatternExprKind::Control` in `score/`, `Instruction::Control` in
  `mini/score_writer.mbt`, and a single `TAG_CONTROL` opcode in
  `internal/score_program/` (retiring `TAG_SCALAR`, with 1-edge inline `f64`
  encoding so fixed controls allocate no provider node and perform zero follower
  work).
- **Sound change (`degradeBy` seed unification):** Fixed controls (`.gain(0.5)`)
  and control patterns (`.gain("0.5")`) now share one structural content-seed
  rule (`seed_control` / `merge_control` over `[base, value]`), removing the
  separate scalar seed path. As a result, `.gain(0.5)` and `.gain("0.5")` now
  produce identical `degradeBy` drops (for example, both
  `note("60*8").gain(0.5).degradeBy(0.5)` and
  `note("60*8").gain("0.5").degradeBy(0.5)` now keep the same 2 events).
- Added a composable `ControlPattern` value algebra (`steps`, `signal`, `sine`,
  `cosine`, `triangle`, `saw`, `inverse_saw`, `square`, `ramp`, with `.fast`,
  `.slow`, `.reverse`, signal rate folding, and eager constant folding) and sealed `ControlValue` trait (implemented for
  `Double`, `Int32`, and `ControlPattern`) in `score/`, so `Pattern::gain`,
  `pan`, `room`, `delay`, `duck`, and `Pattern::control` accept fixed numbers
  and varying control patterns uniformly.

### Remove internal `PatternDoc` and `PatternSnapshot` layer from `pattern`

- **Breaking:** Removed `PatternDoc`, `PatternDocError`, `PatternLoweringCache`,
  `ResolvedReference`, `PatternSnapshot`, `SnapshotEvent`, `EventOrigin`,
  `PatternNodePath`, `PlaybackEntry`, `Controls`, `TimeTransform`,
  `WithControls`, legacy `Pat[ControlMap]` authoring helpers (`Pat::jux`,
  `Pat::select_control`, `control`, `controls`, `continuous`, `gain`, `pan`, `lowpass`, `highpass`), and
  legacy `Pat` live-edit entry metadata (`Pat::entries`, `Pat::entry_key`,
  `Pat::material`, `Pat::same_content`, `Pat::has_bounded_period`, and the
  `content?` parameter on `Pat::pure`) from `dowdiness/moondsp/pattern`
  (`pattern/pattern_doc.mbt`, `pattern/composition.mbt`,
  `pattern/playback_pattern.mbt`, `pattern/time_transform.mbt`,
  `pattern/entries.mbt`, and `PatternDoc` compilation paths in
  `pattern/control_bus.mbt`, `pattern/query_cost.mbt`, `pattern/control.mbt`,
  and `pattern/repeat.mbt`). Renamed `Pat::entry_period` to `Pat::period`.
  Score compilation and evaluation live exclusively in `score` (`PatternExpr` /
  `ScoreReader`).
- Replaced `ControlMap`-specific `continuous(key, f, period?)` with polymorphic
  `Pat::continuous(f, period?)`, and normalized `ControlSignal::continuous` and
  `Pat::from_query` to accept an optional `period? : Period` parameter.
- Made `PatternExpr::fold_memo` (reusing `PatternExpr::children_first`) and
  `PatternExpr::cost_shares` iterative in `score` so deeply chained
  expressions never overflow the JavaScript call stack during cost analysis or
  blame attribution.
- Removed `"dowdiness/incr/types"` from `pattern/moon.pkg` and its carve-out
  from `scripts/check-incr-import-boundaries.sh`.

### One report to read

- `moondsp check` and `render` report in sentences, with tables for what is worth
  comparing (#742,
  ADR-0054).
- An accepted score says how near it is to each playback limit, what spends the
  most of the nearest one, in which cycles, and how to make room.
- Levels, brightness and notes per second leave out the ring. The peak and the
  clipping cover the whole sound.
- `--layers` also measures each branch of a pattern, such as a `$:` line or an
  argument of `stack(...)`, and gives each layer's line. A layer is averaged over
  the parts that use it. A limit names what spends it as the table does.
- Parts are given in cycles instead of seconds.
- The report names no file, so reports of two versions can be compared with
  `diff`. The files written go to standard error.
- **Breaking:** removed `--format` and the JSON reports. The onset log of
  `--events` stays. Removed `to_json` from `Report`, `Warning` and `Rendering`,
  `ToJson` from `PlaybackBudget` and `BudgetShare`, and `PlaybackBudget::slug`.
- **Breaking:** a refusal uses the report's words, such as `keys in bloom is over
  the limit for control reads (8566 of 8192, 104%) around cycle 12`.
- **Breaking:** in `mini`, `BudgetExceeded` is `BudgetUse`. `refusal_lines` and
  `share_lines` replace `to_lines`. `PlaybackBudget` has four more cases and
  `advice`, and `BudgetSource` has `Branch`.
- **Breaking:** `SourceLimit` has one case for every budget, `Budget`, and one for
  a budget that ran out while reading, `Exhausted`. They replace `Length`,
  `ConstructionWork`, `ScoreCapacity`, `PlaybackBudget` and `Occurrences`.
  `SourceProblem::at` gives the place of a problem, and `message` leaves it out.
- **Breaking:** `PreparedScore::compile` also returns what the score spends, as
  `Spending`s, and so does `Player::compile_measured`. `@mini.nearest_limits`
  sorts them.
- **Breaking:** `Draft::check_playback_within` returns a `Playable` on success:
  the `ScoreInfo` as `info`, and the `spendings` that decided it.
- **Breaking:** in `cli/check`, `Refusal::Unready` holds a `SourceProblem` and its
  place, and `Problem` is gone. `@mini.TextPosition(text, at)` replaces
  `Position` and `position`.
- **Breaking:** `ScoreLayer` can be a branch of a pattern. `encloses`, `used_in`
  and `at` replace `definition`, and `name` always gives a name.
- **Breaking:** in `cli/render`, `Rendering::stats` covers the score without its
  ring, and `whole` the rest. A part counts every note that starts during it.
  `Layer::sections` has `None` where a part does not use the layer, and
  `Layer::level` where no part played does. `Section` has `cycles` instead of
  `start`, `end` and `repetition`.
- **Breaking:** `CostCulprit` moved from `pattern` to `score`, and `CostShares` is
  no longer public. `CostCulprit::StackBranch` holds the stack itself.
- `@mini.parse` and `parse_song` name a branch that is over a limit by its code
  and line, not by its number. As in a report, a stack inside a notation or a
  transform has no name.
- **Breaking:** `@mini.parse` refuses a text over 8192 UTF-16 code units, as
  every other reader of a score does.
- Added `Onset::outermost_serial`, which finds the branch a note was written in.

### Remove `score/eval.mbt` and downstream `PatternDoc` / `PatternSnapshot` bridges

- **Breaking:** Removed `score/eval.mbt` and its legacy `PatternDoc` /
  `PatternSnapshot` lowering APIs (`@score.PatternExpr::to_doc`,
  `PatternExpr::to_doc_with_seed`, `PatternExpr::to_snapshot`,
  `PatternTree::to_doc`, and `@score.ScoreDocCompiler`). Use
  `@score.ScoreReader` instead.
- **Breaking:** Removed `@song.Song::entries`, `@song.Song::entries_from`,
  `@song.SongEntry[O]`, and `@song.SongEventOrigin`. Use `@song.Song::compile`
  and `@song.Song::events` instead.
- **Breaking:** Removed `@pattern.WithControls` implementation for
  `@score.ScoreEvent` (unused after `score/eval.mbt` removal).
- `@pattern.continuous` now accepts an optional `period? : Period` parameter
  for declaring periodic continuous controls directly on `Pat[ControlMap]`.

### Inspection and origin lookup

- **Breaking:** `@mini.PlaybackInput::lower()` and `@mini.CompiledMaterial[O]`
  are removed; use `@mini.PlaybackInput::reader()` to read the events of a
  frozen pattern or song.
- **Breaking:** `@mini.Draft::locate_origin` now takes a `@score.EvaluatedEvent`
  instead of `@pattern.EventOrigin`, returning `Unavailable(Untracked)` when an
  event carries no source atom identity.
- `@score.ReferenceBinding::{definition, reference, binding}` are now public
  getters matching the public `EvaluatedEvent.references` API.

### Eighteen new instruments

- `epiano`, `organ`, `marimba`, `bell`, `glass`, `harp`, `strings`, `brass`,
  `flute`, `lead`, `sub`, `acid`, `boom`, `tom`, `rim`, `cowbell`, `shaker` and
  `crash` are built in. They are written in the sound notation, in
  [`score/sound/written.mbt`](score/sound/written.mbt).
- An instrument above a score, a sample of your own and one of
  `Sounds::add_instrument` come before a built-in sound with their name. They were
  refused.
- `Catalog::sounds` gives only the sounds that a score can name, and
  `Catalog::names` tells whether it can name one.
- `.duck` listens to any sound called `bd`, also a sample of your own. The
  signal of a `.duck` that reaches a `bd` is no longer observed, as it never
  changed that sound.
- **Breaking:** removed `Sounds::replace_instrument`. `Sounds::add_instrument` with
  the name of a built-in instrument takes its place in every score that is read
  with the new catalog. A score read before, and `@score.play(@sound.bass)`, keep
  the built-in one. An added instrument cannot be swapped: make the bank with
  the other patch.
- **Breaking:** `PatternScheduler` no longer takes `duck_trigger`.
- **Breaking:** the vocabulary of Mini has `source` in place of `waveform`, and
  marks a recording of the project as `local`.
- Added `@instrument.read_instruments(text)` for instruments without a score.
- A browser player can have more than 128 voices.

### A sound that hears its past

- In a sound, `x.ago(0.3)` is `x` as it was 0.3 seconds ago, and `self.ago(0.3)` is
  the sound itself ([guide](docs/sound-notation.md#the-past)). So echoes, flangers and
  strings can be written:

  ```text
  sound drop(pitch) {
    output 0.5 * sine(pitch) * decay(0.15) + 0.6 * self.ago(0.3).lpf(1500);
  }
  ```

- A sound with an input `signal` can stand after a phrase
  ([guide](docs/sound-notation.md#after-a-phrase)). All notes of the phrase go through it
  together, and an echo rings on after the notes, the section and the score:

  ```text
  sound echo(signal, time, level = 0.6) {
    output signal + level * self.ago(time).lpf(1500);
  }
  note("e4 ~ b4 g4 ~ ~ ~ ~").s("marimba").echo(0.3)
  ```

- **Breaking:** in the score, the name of a sound with a `signal` now means that sound and
  not the method of Mini with that name. With a `sound gain(signal, amount)` above it,
  `.gain(0.5)` after a phrase is an effect. A name such as `late` or `every`, which moves or
  changes a whole line, cannot be used in the score then.
- **Breaking:** `self` and `ago` are words of the notation. No sound, input or `let`
  can have these names.
- Added `@dsp.Ago` with `@dsp.AgoLoop`, and `Signal::ago` for patches. A `PatchBuilder::feedback` that is closed by it
  is exact to the sample, and runs in pieces, not sample by sample.
- **Breaking:** `NodeKind` has the case `Ago`.
- Added `@sound.Effect`, with `Catalog::effect` and `Catalog::effects`, for the sounds that can
  stand after a phrase. `VoicePool::send_to` lets a voice play into the
  `PlaceInput` of one.
- **Breaking:** `FreqInput` is `SignalInput`, as it takes the time of an `ago` as well as a
  frequency.

### Write sounds above a score

- A score can define its own sounds ([guide](docs/sound-notation.md),
  ADR-0056). `moondsp check`
  and `moondsp render` read them, and the score plays them by name and uses their
  inputs:

  ```text
  sound beep(pitch, open = 2000) { output 0.4 * saw(pitch).lpf(open) * decay(0.4); }
  note("a4 ~ e5 a5").s("beep").open("500 4000")
  ```

- Added `.decay(s)` and `.sustain(n)`. With `.attack`, `.hold` and `.release` they
  change the envelope of a sound part by part, on samples, on most built-in sounds and on
  written sounds with an `envelope`:

  ```text
  note("e4 g4 a4 b4").s("organ").decay("0.1 0.1 0.1 0.6")
  ```

- They are refused where a score cannot change the envelope of any of the sounds, such
  as `marimba` and `bell`. `.attack`, `.hold` and `.release` did nothing there.
- On `epiano`, `organ`, `strings`, `brass`, `flute`, `lead`, `sub` and `acid`, a
  `.decay` can follow a `.hold`.
- **Breaking:** a note keeps the envelope that it starts with, on every sound. A pattern
  or a signal in `.attack`, `.hold` or `.release` changed notes that already sounded.
  `Control::follows` is false for the envelope controls.
- **Breaking:** the times of an envelope are at most an hour (`@control.MAX_SECONDS`).
  From about 12 hours on, a score was accepted and its notes were dropped.
- A control that a host declares is also a method, `.name(value)`, if Mini has none of that name.
- Added `@dsp.Shape` and `PatchBuilder::shape`: attack, hold, decay, sustain and
  release, each of which may be left out.
- **Breaking:** `NodeKind` and `NodeParam` have the cases `Shape` and `Hold`.

- Added the `instrument` package. `@instrument.read(text, sounds)` gives the
  bank with the sounds of the text, and the score.
- Added `@player.score_filters`, the filters that `.lpf` and `.hpf` set.
- `@cli/check.player` and `@cli/render.render` take `sounds~`.
- **Breaking:** a filter's resonance is at most 1000. Far above it, rounding kept
  a filter ringing for ever, or made it grow.
- A patch with thousands of nodes in a row compiles in a browser, where it
  overflowed the stack.

### Sounds that open, close and ring on

- A filter's `cutoff_hz` also takes a `Signal`, so an envelope or an oscillator
  can move it every sample: `saw.lowpass(cutoff_hz=envelope.map_unit(min=200.0,
  max=4000.0))`.
- `PatchBuilder::decay(gate?, time~)` is a level that falls 60 dB in its time
  and goes on when a short note ends. `@dsp.Decay` is the same outside a graph.
- **Breaking:** there is one filter, `@dsp.Svf`, and its cutoff is always a
  signal, as an oscillator's frequency is. A number is a constant one and a
  bound parameter one that its key sets.
  - A cutoff outside 10 Hz to 0.49 of the sample rate (23,520 Hz at 48 kHz)
    plays at the nearest end instead of being refused.
    `note("60").lpf(30000)` at 48 kHz plays, where it was silent.
  - `@dsp.Biquad` (`@moondsp.Biquad`) is gone, and so is
    `CutoffFrequency::assume_valid_hz`. `Svf::tick_mode(sample, cutoff~, mode~)`
    and `Svf::process_in_place(buffer, cutoff~, mode~)` replace it, and
    `process_low_pass`, `process_band_pass` and `process_high_pass`.
    A cutoff comes with the samples, as an oscillator's step does: `Svf` takes
    only `q~`, and `Svf::configure` is `set_q`.
  - `CutoffFrequency::hz` refuses a cutoff above 0.49 of the sample rate, where
    it took any below 0.5. `CutoffFrequency::is_valid` is gone.
  - A resonance is from 0.0001 to 1000: `QFactor` and the second argument of `lpf`
    and `hpf` refuse a lower one, which a filter raised to 0.0001 before.
  - `SvfOutputs::band` is 1 at the cutoff whatever the resonance, so that `low`,
    `band` and `high` together are the input.
  - `BiquadMode` is `FilterMode`; `Signal::biquad` and `StereoSignal::biquad`
    are `filter`; `NodeKind::Biquad` is `NodeKind::Filter`; and the browser
    graph's node type `"biquad"` is `"filter"`. `FilterSym::biquad` is
    `FilterSym::filter`, whose cutoff is a signal too.
  - `cutoff_hz` takes a `&FreqInput`, `NodeParam::Cutoff` is gone (with
    `NodeParam::Frequency`, which no patch had), and a bound cutoff's target is the `Value` of its `Param` node.
- **Breaking:** `PatchError::MissingDefault` names the argument
  (`argument="cutoff_hz"`) instead of a `NodeParam`.
- **Breaking:** rendering takes sample rates from 1 Hz, and
  `@sounds.MIN_SAMPLE_RATE` is gone.
- **Breaking:** `Patch::adsr_nodes` is `Patch::envelope_nodes` and includes
  decays.

### Render without choosing a length

- `moondsp render` no longer needs `--cycles` (#741). A song plays once and a
  loop plays one pass. The sound then rings until it is silent, for at most a
  minute. When no repeat is found, or a pass takes too long, it plays 8 cycles.
  The report says what was chosen.
- **Breaking:** without `--cycles`, a finite song now also rings. Pass
  `--cycles` for an exact cut.
- **Breaking:** removed `--tail` and `--play-on`, and `ending` from
  `cli/render`. `@render.audio` keeps `ending`.
- Added `PatternSnapshot::repeat` and `ScoreInfo::repeat`, which tell when a
  pattern's one-shot changes end and how it goes on, and
  `Period::whole_cycles`.
- Fixed the signal preview of a fade under `loopCycle`, which stopped at the
  loop's length although the fade continues. `ControlTrace::period`,
  `change_end` and `tail_period` no longer round a fraction of a cycle up.

### Measure every layer in one performance

- `moondsp render --layers` plays the score once instead of once per layer and
  part (#740). A three-minute song with seven layers takes about a third of
  the time.
- **Breaking:** layer levels are measured before the reverb, the delay and the
  master, and include ducking and voice stealing by other layers. New `room`
  and `delay` columns show each layer's sends. Layers no longer report clipping,
  or brightness by part.
- A layer is reported silent in a part when none of the notes it starts there
  exceeds -75 dBFS. In a score that uses a `let`, sounds outside every `let`
  are checked too.
- Added `Player::observe_voices` to receive what each voice adds to the mix,
  with the onset that started it.
- **Breaking:** removed solo playback, which only `--layers` used: `Cue::solo`,
  `Cue::start_skipping_leading_silence`, `ExecutableScore::solo`, and
  `Solo::samples` and `belongs_to`. To hear one layer, compile a score that
  plays it. To measure one, use `Player::observe_voices`.
- **Breaking:** renamed `Solo` to `ScoreLayer` and `ScoreInfo::solos` to
  `ScoreInfo::layers` in `mini`.
- **Breaking:** in `cli/render`, `Stats` holds its peak, RMS, leading silence,
  frames and onsets in `level`, a `Level` that layers use too.

### Rearrange slots at random with `.scramble(n, p?, seed?)`

- Added `.scramble(n, p?, seed?)` in Mini notation (#725) to divide each cycle
  into `n` equal slots and jump each slot to a random one with probability `p`
  (default `1`) and deterministic `seed` (default `0`). Layers sharing
  `(n, p, seed)` jump in lockstep, and chaining `.loopCycle(start, cycles?)`
  freezes any chosen scrambled cycle into a repeating loop.

### Render without computing silence

- Voice pools that cannot sound are skipped, and a voice sending 0 to the
  reverb or delay is left out of that bus (#739). Browser audio callbacks take
  about a quarter less time, and scores sound the same. A voice loud enough to
  overflow no longer erases other voices' effects through a send of 0.

### Repeat chosen cycles with `.loopCycle(start, cycles?)`

- Added `.loopCycle(start, cycles?)` in Mini notation (#724) to repeat a
  contiguous window of cycles `[start, start + cycles)` (0-based `start`,
  default 1 cycle) across both notes and control signals, including inside
  `.every()`, `.jux()`, and `song(...)` sections.

### Play independent loops on one clock

- [Polymeter](https://github.com/dowdiness/moondsp/issues/666) lets a
  seven-step hi-hat and a sixteen-step kick play sixteenths together.
  Use `Steps(pattern[:], StepRate(steps=16))` for the hi-hat or
  `Steps::over(pattern[:], cycles=1)` to fit seven steps into a bar.
- Reserve space with `max_steps` and edit the loop with `set_loop_length`
  and `set_step_rate`. Each track takes its own edits at the next block.
  Use `track.borrow_next_step()` in audio callbacks.
- After `clock.advance(n)`, the next block plays the same steps as if the
  skipped samples had been rendered. This fixes missed and repeated hits
  at the first sample, including across tempo changes.
- **Breaking changes** include replacing `StepCursor` with `Track`, reading
  events through `sequencer.track`, and selecting patterns with reusable
  cues. Loop setup raises `StepLayoutError`. Whole-cycle drum grids use
  `@step_score.GridError` and expose their shape as read-only fields.
  See the [migration guide](transport/README.mbt.md#migrate-existing-step-sequencers).

### Added

- `s("…")` plays any sound by its name, at its root pitch
  (ADR-0050). A host
  instrument no longer needs a note that does nothing: `s("bd tick*2")` instead
  of `note("c4*2").s("tick")`, which still works. `s("bass")` plays C2, a sample
  its recorded pitch, and other instruments C4 or the `root` given to
  `add_instrument`.
- `.s("…")` takes the same names and works after `s("…")` too. It keeps the
  pitch of each event and replaces the sound. `.transpose` shifts every event.
- `.param` sets the control on each sound written before it that declares it, and
  leaves the others. If none does, it is a mistake. It used to refuse a pattern
  in which one note played another instrument.
- The live editor completes the same names in both, offers drums to notes under
  Sounds, and gives every sound in a step pattern a row.
- **Breaking changes.** Scores that played before sound the same, with three
  exceptions. `s("bd?")`, and `.degradeBy` after `s("…")` or `.param`, drop other
  events. `.param` refuses a value that is out of range for an instrument
  written before a later `.s` with rests or `?`, even if the rests never let it
  play: `note("60").s("soft").s("loud ~")`. It used to leave the value out there.
  And `stack(s("a"), s("b")).param(…).s("b")` now sets the control on both
  layers, as it already did for a stack named with `let`. It used to go by the
  sounds of each layer.
  - `@sound.Sound` replaces `Drum`, `Instrument`, `Sample` and the old `Sound`.
    The built-in sounds are values: `@sound.kick`, `@sound.bass`,
    `@sound.default_sound`, and `@sound.standard_instruments`. The root pitch is
    `sound.root`.
  - An event holds a `@sound.Note`, a sound and its pitch, in `ScoreEvent.note`.
  - `@score.sound("bd")` replaces `@score.hit(Kick)`, `@score.sample` and
    `UnknownSample`. `@score.play(sound, pitch=60)` plays a sound you hold, and
    replaces `@score.note(60, instrument~)`.
  - `Catalog::find` and `sounds` give the sounds of a catalog. `instruments` and
    `samples` list its entries: `@sound.Instrument` has the declared controls,
    `@sound.Sample` how it gets its waveform, and both have the `sound` and its
    `description`. `cue.samples()`, `load_sample` and `register_pcm` take the
    entry, so a name is `sample.sound.name()`, and `sample.sound.slot` replaces
    `sample.slot`.
  - `Sounds::catalog()` cannot fail and takes no `base`. Add local samples to its
    result. `Sounds::find_instrument` is `sounds.catalog().find`, and
    `Sounds::catalog_buffer()` is `CatalogBuffer(catalog=sounds.catalog())`.
    `ConflictingVoiceName` is gone.
  - `Catalog::empty` is gone, and `DuplicateName` replaces `ReservedName`.
  - `Sounds(instrument~, sampler~)` builds the drums with `instrument~`, and
    `Sounds::drum` is gone. `InvalidInstrumentVoice` and `InvalidInstrument`
    replace `InvalidDrumVoice` and `InvalidDrum`. A drum patch that binds `Note`
    now receives C4.
  - An onset has one `sound()` and always a `pitch()`. In the event log of
    `moondsp render`, a drum is a `"note"` at pitch 60, and `"hit"` is gone.
  - `@mini.vocabulary()` lists every sound in `sounds`, each with its `waveform`
    (`"source"` in JSON), and names the default in `default_sound`. The argument kind `"sounds"`
    replaces `"drums"` and `"instruments"`. `project_notation` takes `"sound"`
    instead of `"drum"`.
  - A `StepScore` holds sounds, samples included, and `step_score/mini` has
    `lower_steps` and `emit_steps` in place of `lower_drums` and `emit_drums`.
    `lower_steps` takes a `catalog`. It refuses every control, found with the
    new `@pattern.Controls::keys`.
  - Build a page and its worklet from the same version.
- Fixed `.param` on a `stack`, which made a later `.degradeBy` drop other events
  than for the same stack named with `let`.
- [Adding an instrument](render/README.mbt.md#add-your-own-instrument) is
  documented, from its voice to the score.
- Fixed `Draft::extend_catalog`, which ignored a catalog that added only
  instruments.
- Fixed the error for too many control reads, which called a host's instrument
  `pool #11` instead of its name.
- Add dependency-free leaf packages `euclid` (`EuclidMask`, `EuclidError`,
  `MAX_STEPS`) and `random` (`RandomStream`, `draw_pair_u53`), replacing
  `internal/degrade` ([#667](https://github.com/dowdiness/moondsp/issues/667)).
  All render-time queries (`hit`, `hit_rotated`, `u53`, `unit_double`,
  `bipolar_double`, `unit_float`, `bipolar_float`, `passes`, and
  `draw_pair_u53`) are verified zero-allocation on both native and WasmGC;
  struct-returning builders (`EuclidMask`, `rotated`, `RandomStream`,
  `with_seed`, `with_channel`) return `#valtype` values on the stack on
  native (`EuclidMask` allocates only when raising `EuclidError`) and should
  be prebuilt outside WasmGC audio loops.

### Compose and record music

- Use `@render.mini(text)` for a Mini score and `@render.music(music)`
  for a MoonBit pattern or song. Both include the standard sound bank,
  render one cycle or one arrangement pass by default, and return
  `Audio` with stereo `samples()` and `wav()`. Choose a length with
  `length=Cycles(2)`, `length=Seconds(1.5)` or `length=Frames(128)`.
- To export a sample, pass `ending=LetRing(Seconds(2))` to keep the
  last notes and effects without starting the next phrase. Use
  `ending=KeepPlaying(Seconds(2))` to hear the transition. Both take
  a `Length`. The default `Cut` ends at the requested frame.
- **Breaking CLI change** ([#594](https://github.com/dowdiness/moondsp/issues/594)).
  `moondsp render` now stops at the requested length or song end by
  default. `--tail N` records N seconds of decay without new onsets.
  Use `--play-on N` for the old `--tail N` behavior or `--play-on 2`
  for the old default.
  The `cli/render` package replaces `tail` with `ending`. Its section
  and layer lists are read-only views. A rejected note now surfaces
  directly as `RejectedNotes(count)`.
- `@score.note` and `@score.sound` now return playable patterns. Compose
  them with `rest`, `sequence`, `stack` and `+`. For a single
  event use `ScoreEvent(@sound.Note(sound))`. `@mini.parse` returns the same pattern
  type and replaces `parse_snapshot`. Use `phrase.events()` for
  plain events and `phrase.snapshot()` for layers and control signals.
- Choose a recording by name with `@score.sound("piano_c4", pitch=60)`.
  Apply `gain`, `pan`, `room`, `delay`, `duck`, `fast`, `slow` and `rev` to
  a playable pattern, including one parsed from Mini.
- `@mini.parse_song` returns a playable `Song` with its tempo. Remove
  the `.song()` call and replace `ParsedSong` annotations with
  `@song.Song[@score.Pattern]`. Write
  `@song.arrange([verse, chorus], bpm=90)` in MoonBit and pass the result
  directly to `@render.music`. A render-time `bpm` takes precedence.
  Use `song.solo(part.id())` to isolate an occurrence while preserving
  its place, tempo and the original recording length.
- Finite recordings and `PlaybackSnapshot(music)` can read phrases whose
  period exceeds the live playback limit. For a `@score.Pattern`, use
  `pattern.snapshot().can_loop()` to check its periods. This replaces
  `LoopingPattern`. Repeated recordings need at least one frame
  per pass. The live compiler now enforces the same 128-occurrence limit
  as the draft checker. Offline recordings can include longer arrangements.
  Mini bounds playback work through the last frame that can start a note.
- `cue.samples()` follows instrument choices at note onsets in repeating
  phrases. `@render.player()` loads missing waveforms at start or replacement.
  A rejected arrangement change makes no sample requests. If the loader
  changes playback, the pending start or replacement stops with
  `PlaybackChanged` and preserves the newer action.
  A custom `load_sample` callback installs the waveform and returns
  `Unit` or raises an error. A `Sample(error)`
  failure identifies the sample and preserves the host error. Resuming
  a player with an empty slot reports `MissingSample`.
- `@sounds.load_generated(store, rate, samples=cue.samples())` installs
  the generators in a cue. For a whole bank, pass `samples=catalog.samples()`.
  Match a generated sample with `Generated(generator)`.
- Scheduler construction raises a typed `SetupError`.
- `cue.start()` returns `Unit`. `@render.capture(player, length)`
  and `capture_with_blocks` record from the current position, replacing
  the helpers that restarted a cue. Consecutive calls join at the exact
  requested frame. Consecutive `Cycles` takes share fractional frames.
  Use `player.process(up_to=64)` for a short block and
  `cue.start()` to rewind.
  `ExecutableScore` and `Stream` expose the clock's typed `tempo()`.
  Use `tempo().bpm()` for its numeric value.
- Recordings report `RejectedNotes(count)` for notes that the bank
  refused during the take. `player.rejected_notes()` and the browser's
  `player_rejected_count` keep the run total through the end of a song.
- To migrate `@render.render(cue, frames)`, call `cue.start()` once and
  use `@render.capture(cue.player, Frames(n)).samples()`. The new
  `Length` type accepts frame counts, seconds and cycles. The recording
  operation checks the length before advancing the clock.
- `OfflineRenderer::render` accepts a short output view. Both renderers
  keep control changes at the original block boundaries across short
  reads. `PatchRuntime::has_finished()` requires idle envelopes and
  one configured block of consecutive quiet frames on both channels.

### Exact playback clocks and breaking API changes

- Fixed [#569](https://github.com/dowdiness/moondsp/issues/569). Fractional
  tempo and rate changes keep their exact cycle and phase over long runs.
  The compiler checks the required grid for each placement and transform.
- Use `player.compile(text)` or `player.compile(input)` for realtime playback.
  The player accepts only compiled scores.
- `PatternSnapshot[A, O]` and `SnapshotEvent[A, O]` use `Unit` or
  `EventOrigin` for `O`. `entry(index)` returns an optional `PlaybackEntry`.
  Use `.pat().query(arc)` for plain events.
- Start offline playback with `renderer.play(pattern)`, `renderer.play(song)`
  or `renderer.play(song.repeat())`. Pass the same inputs to `replace` for a
  live change or `queue` for the next block. `queue_pattern_edit` and
  `queue_song_edit` also update selected voices. To inspect the events first,
  use `@scheduler.PlaybackSnapshot(music)`. Starting or queueing a pattern
  without a bounded entry period raises `FitError::InvalidLoopPeriod`.
- `Placement::to_parent_time` places a local span on its parent clock.
  `Placement::to_local_time` converts it back.
- Pattern, entry, control and placement operations raise
  `@pattern.QueryError::TimeOverflow` when a required time cannot be
  represented. `query_into` preserves the caller's prefix on failure.
  Step compilation, capture and drum lowering propagate `QueryFailed`.
  `PatternSlice.onsets` exposes a read-only view of the captured attacks.
- Continuous callbacks take `SignalTime`. Read a varying control with
  `Controls::trace` and `ControlTrace::value_at` or `value_before`.
  Signal previews report sampling errors separately from empty graphs.
- `PlaybackInput::lower` provides tracked material for inspection.

### Breaking changes for recorded samples

- Live and the CLI preserve stereo by default, including factory replacements.
  Set `"channels":"mono"` in a sample manifest to average the channels.
- `sample_player` returns a `StereoSignal`. Use `.mixdown()` for a mono graph.
  `SamplePlayer::fill` writes to a stereo buffer and replaces scalar `tick`.
- Supply layout and frame count when reserving or starting a load. Append
  interleaved scalars with `SampleStore::append` or `sample_load_append`.
  Rebuild the browser adapter and worklet together with the Wasm module.
- Construct `SampleStore` with `max_frames=FrameCount(...)` and
  `capacity=ScalarCount(...)`. Invalid limits raise `StoreConfigError`.
  `Recording` snapshots its input; use `register_pcm` to send fresh PCM
  directly to the store without retaining a second recording.

### Added

- **Cyclic time rotation (`iter(n)`) for patterns and Mini notation (#606):**
  - Added `Pat::iter(@time.CycleCount)` and `PatternDoc::iter(id~, cycles~)` backed by `TimeMap::RotateCycles(Int32)`, rotating cycle `k` left by `(k mod n) / n` in exact rational time with zero audio-thread expansion, full control-bus alignment, and split-query / denominator-magnitude accounting in playback admission.
  - Added `.iter(n)` (and callback form `iter(n)`) to Mini notation, `MiniDocBuilder::iter`, vocabulary completions, and documentation.

### Changed

- **A declared control belongs to one instrument
  (ADR-0049):**
  - Fixed `.param` values reaching another instrument whose control had the same
    number, without a range check. `.s("plate").param("hardness", 0.9).s("bell")`
    no longer changes the bell.
  - `.param` now works across instruments that number the same control
    differently, as in `.s("plate bell").param("hardness", 0.9)`.
  - Patterns built in MoonBit are refused if no instrument declares the control
    or the value is out of range.
  - **Breaking (`control`):** `OnsetParam` and `FollowParam` carry the
    instrument: `OnsetParam(0, instrument=Some(1))`. Added
    `Control::on_instrument` and `Patch::rename_keys`.
    `@pattern.ControlSetting` and `@sound.validate_controls` are gone. A `VoicePatch` that binds one control of two
    instruments raises `AmbiguousControl`.

- **Carry validated fractional `RootPitch` from the catalog to DSP (#627):**
  - Moved `RootPitch` (now `#valtype` wrapping fractional MIDI in `[0.0, 127.0]` with `InvalidRootPitch`, `RootPitch::is_valid`, `RootPitch::assume_valid`, and `RootPitch::midi`) to `pitch/` as the single shared owner and re-exported it from the root `dowdiness/moondsp` facade.
  - **Breaking (`score/sound`, `dsp`):** the root pitch of a sample is a `@pitch.RootPitch` instead of a `Double`; `SampleStore::begin` and `SampleStore::register` accept `root_pitch~ : @pitch.RootPitch` directly, removing `SampleLimit::InvalidRootPitch` and dead downstream error branches while keeping worklet `CatalogBuffer::stage` allocation-free.

- **Replace remaining `::new` constructors with MoonBit custom `Type::Type` constructors:**
  - **Breaking (`pattern`):** Converted `TimeScale`, `EuclidRhythm`, `Probability`, `SlotWeight`, `WeightedSlots`, and `Period` from `Option`-returning `::new` methods to raising custom constructors (`TimeScale::TimeScale`, `EuclidRhythm::EuclidRhythm`, `Probability::Probability`, `SlotWeight::SlotWeight`, `WeightedSlots::WeightedSlots`, `Period::Period`) with typed `suberror` diagnostics (`InvalidTimeScale`, `InvalidEuclidRhythm`, `InvalidProbability`, `InvalidSlotWeight`, `InvalidWeightedSlots`, `InvalidPeriod`). Converted `PatternLoweringCache::new` and internal `CompiledCache::new` to `PatternLoweringCache::PatternLoweringCache` and `CompiledCache::CompiledCache`.
  - **Breaking (`player`, `mini`, `graph/internal/staging`, `control/value`, `cli/render`):** Converted `VoicePatch::new`, `Sounds::new`, `MiniDocBuilder::new` (with internal `MiniDocBuilder::with_origins`), `Crossfader::new`, and `ControlValue::of` (as `#valtype` struct) to custom constructors (`VoicePatch`, `Sounds`, `MiniDocBuilder`, `Crossfader`, `ControlValue`), renamed `Stats::of` to `Stats::analyze`, unified `WeightedSlots::then` to raise `InvalidWeightedSlots`, and simplified call sites via target-directed qualification omission and `SubError::_` matching.
  - Replaced internal `NativeDeferred::new` (`packages/browser/host/audio_power`) with direct `make_native_deferred()` and converted `LoomMiniAtomProjection::new` / `LoomMiniProjectedCursor::new` (`specs/loom-mini-cst`) to custom constructors.

- Browser playback (#570) now requires cross-origin isolation. The editor and
  compiler run in workers. The worklet accepts sealed scores at block boundaries
  instead of reading text. Accepted edits own future onsets immediately;
  sounding voices keep their original controls. Deploy all browser assets together.
- `PatternScheduler::reset_transport` now silences all voices before releasing
  their signal sources. Replace `reset_transport_and_silence_voices()` with
  `reset_transport()`. Use score replacement to keep sounding releases.

### Added

- **Compact extended chord symbols, slash chords, and named-pitch explicit voicings (#621):**
  - Extended `harmony` with a degree-slot internal model (`MinorMajor9`, `Dominant11`/`Major11`/`Minor11`, `Dominant13`/`Major13`/`Minor13`, validated `ChordModifier` with `InvalidChord`, and optional `bass : PitchClass?` for chord-tone and non-chord-tone slash basses). **Breaking:** removed redundant compound `ChordQuality` variants `Add9`, `HalfDiminished7`, and `Augmented7` in favor of canonical compositional modifiers (`Major + [Add(Add9)]`, `Minor7 + [Alter(Flat5)]`, `Dominant7 + [Alter(Sharp5)]`).
  - Replaced `pattern::parse_chord` with single-pass, zero-backtracking `pattern::parse_chord_atom(...) -> ChordAtom raise ChordParseError`, propagating typed harmony/voicing diagnostics directly into Mini. **Breaking:** pitch and chord accidentals now use `#` and `b` exclusively (removed `s`/`f` accidental aliases).
  - Updated `mini` chord lexing (`Cm9`, `Abmaj7#11`, `G7b9#5`, `Cm6add9`, `Cmaj7no5`, `CmMaj9`, `Cm11`, `F13`, `Cmaj13`, `Fmaj7/C`, `Dbmaj7/C`, `Cm9/G/2`, `{C3,Eb3,G3,Bb3,D4}`, `{48,51,55,58,62}`), `web/live` chord model, `docs/mini-notation.md`, and added `examples/extended-harmony-study.mini`.

- **`StereoSignal[K]` `Add` and `Sub` operators (#588):**
  - Implemented `Add` (`a + b`) and `Sub` (`a - b`) for `graph::StereoSignal[K]`, matching `Signal[K]` with channel-wise stereo mixing in the compiled runtime and `ForeignSignal` validation across builders.

- **`Adsr::set_attack`, `set_decay`, `set_sustain` and `set_release` (#615):**
  change one setting, keeping the others: a stage whose length or end level
  changes goes on from the present level for its share left, and one that
  does not goes on untouched. The graph's envelope node calls the one a
  parameter names and no longer keeps its own copy of the four settings.

- **`Adsr::gate_on_with` (#612):** takes new stage lengths and a sustain level and
  starts the attack from the present level in one call, as a struck sound
  restrikes with a new shape. Changing the decay and then calling `gate_on`
  reshapes the present stage first, so a ringing envelope given a decay of no
  samples fell to the sustain level (0 for a struck sound) before its attack,
  and gating first used the previous attack.
  `examples/step_hits` and the #458 measurement voice use it.

- **Synchronize package READMEs, technical reference, and browser API contract with the greenfield API (Phase 5; #555):**
  - Updated `dsp/README.mbt.md`, `graph/README.mbt.md`, `voice/README.mbt.md`, and `pattern/README.mbt.md` to reflect `Biquad::configure` / `Adsr::configure`, `from_valid`, `MutStereoView`, `PatchRuntime::output() -> StereoView`, generic `VoicePool[K]` pull-based `note_on`, and direct `Controls::value` / `Controls::reader`.
  - Updated `packages/browser/README.md` and `docs/browser-api-contract.md` for intent-first `PatchBuilder` operations (`sine`/`saw`/`square`/`triangle`, `lowpass`/`highpass`/`bandpass`, `multiply`, `applyEnvelope`), `FilterOptions` / `AdsrOptions`, and opaque `WeakMap`-branded `ParamRef<Name>`.
  - Updated `docs/technical-reference.md` to replace stale `AudioPatch` / `LivePatch` / `PatchEngine` / `PatchEdit` / `ControlSource` / `StartedNote` / `render_block` / `or_abort` references with `PatchRuntime` (`swap` + `output()`), `PatchMixer`, generic `VoicePool[K]` (`NoteOnResult`), `PatternScheduler::process`, cascade `..` `ControlUpdate`, and `from_valid`.

- `EuclidRhythm::onsets()` returns the rotated rhythm as one Boolean per step.
- **`PatchBuilder::feedback` and `Patch::build` / `Patch::build_stereo` migrations (Phase 2, part 5; #555):**
  - Added `PatchBuilder::feedback(step : (Signal[K]) -> Signal[K]) -> Signal[K]` backed
    by internal `ForwardRef` resolution so feedback cycles can be authored directly in
    `Patch::build` and `Patch::build_stereo` without materializing extra graph nodes.
  - Replaced dummy `Constant(0.0)` node allocation on cross-builder errors with an
    unmaterialized `id: -1` invalid signal sentinel (`invalid_signal` /
    `invalid_stereo_signal`).
  - Migrated `browser/` (`browser_compiled`, `browser_hot_swap`, `browser_stereo`,
    `browser_stereo_hot_swap`), `browser_test/` (`main`, `sample_copy_probe`,
    `scheduler_probe`, `crackle_probe`), and `scripts/render_allocations/` to
    `Patch::build` / `Patch::build_stereo`.

### Breaking

- **`Biquad` owns its parameters (`mode`, `cutoff`, `q`) and eliminates per-block coefficient recomputation in `graph` (#618):**
  - Changed `dsp::Biquad::Biquad(mode~, cutoff~, q~)` to require initial filter settings (removing the unconfigured silent state) and labelled `Biquad::configure(mode~, cutoff~, q~)`.
  - Added zero-allocation `Biquad::set_mode`, `Biquad::set_cutoff`, and `Biquad::set_q` setters that recompute coefficients only when a parameter changes.
  - Removed `CompiledNode::Biquad`'s duplicate `mode`/`cutoff`/`q` fields and removed `CompiledNode::prepare_block` (which previously recomputed `Double` trig coefficients on every filter on every block despite `Biquad::tick` already recovering from non-finite samples via `reset()`).

- **Group `VoicePool` mixer-strip key bindings into `VoiceMixKeys[K]` (#588):**
  - Promoted `voice::VoiceMixKeys[K]` to a readonly `pub struct` (`gain`, `pan`, `reverb_send`, `delay_send`, `duck` fields) with `VoiceMixKeys(...)` constructor, re-exported from root `@moondsp`.
  - Replaced the five optional `gain_key?`, `pan_key?`, `reverb_send_key?`, `delay_send_key?`, and `duck_key?` parameters on `VoicePool::VoicePool` with a single `mix~ : VoiceMixKeys[K] = VoiceMixKeys()` parameter so reusable mixer-strip configurations can be shared across pools.

- **Disambiguate `dsp` block verbs, clarify `AudioBuffer` ownership & view symmetry, and rename `from_valid` → `assume_valid` (Phase 4; #588):**
  - Split overloaded `process` methods across `dsp` by data-flow semantics and unified the target buffer as the first positional argument across single-buffer primitives:
    - Overwrite generators: `Adsr::process` → `Adsr::fill`, `DuckEnvelope::fill_block` → `DuckEnvelope::fill`, `Noise::process` → `Noise::fill`, `Oscillator::process_waveform` → `Oscillator::fill_waveform` (with positional `output`), `BandLimitedOscillator::process_waveform` → `BandLimitedOscillator::fill_waveform` (with positional `output`), and `SamplePlayer::process` → `SamplePlayer::fill`. Removed the redundant 1-line `Oscillator::process_sine` wrapper.
    - In-place transforms: `Biquad::process` → `Biquad::process_in_place`, `DelayLine::process` → `DelayLine::process_in_place`, `FractionalDelayLine::process` → `FractionalDelayLine::process_in_place`, `FractionalDelayLine::process_modulated` → `FractionalDelayLine::process_modulated_in_place(buffer, delays~)`, and `MasterDynamics::process` → `MasterDynamics::process_in_place`.
    - Out-of-place stereo transforms (`StereoDelay::process(input~, output~)` and `StereoReverb::process(input~, output~)`) remain `process`.
  - Clarified `AudioBuffer` ownership and view naming symmetry: `AudioBuffer::AudioBuffer(FixedArray[Float])` → `AudioBuffer::copy_of(FixedArray[Float])`, `AudioBuffer::adopt(FixedArray[Float])` → `AudioBuffer::wrap(FixedArray[Float])`, and `as_view` → `view` with `#alias("_[_:_]")` slice syntax (`buf[:]`, `buf[start:end]`) across `AudioBuffer`, `StereoBuffer`, `StereoView`, and `MutStereoView` (pairing symmetrically with `mut_view`).
  - Renamed `from_valid` → `assume_valid` (with unit-explicit `PhaseStep::assume_valid_hz`, `CutoffFrequency::assume_valid_hz`, `StageTime::assume_valid_seconds`, `RampTime::assume_valid_seconds`, `SmoothingTime::assume_valid_seconds`) across active `dsp` value types and `pitch::MidiNote`, and removed the unused `PulseWidth::assume_valid` and `FrequencyRatio::assume_valid` constructors.

- **`Adsr::configure` is no longer public (#615):** nothing outside `dsp`
  changed all four settings at once. Change one setting with `set_attack`,
  `set_decay`, `set_sustain` or `set_release`; settings changed one after
  another apply in order, so a stage that one change ends is not revived by
  the next. A restrike with a new shape is `gate_on_with`.

- **Unit-explicit `dsp` factories, readonly `pub struct` configs, `PanPosition::gains()`, and type-scoped bounds/validators (Phase 3; #588):**
  - Replaced unlabeled unit/conversion constructors with unit-explicit factories: `PhaseStep::from_hz(freq_hz, sample_rate)` (and unified `PhaseStep::of_midi` / `of_float_turns` → `from_midi` / `from_float_turns`), `CutoffFrequency::hz(hz, sample_rate)`, `StageTime::seconds(seconds, sample_rate)`, `RampTime::seconds(seconds, sample_rate)`, `SmoothingTime::seconds(seconds, sample_rate)`, and labelled `DelaySamples(samples~, capacity~)` / `FractionalDelaySamples(samples~, capacity~)` (along with `from_valid(samples~, capacity~)`).
  - Converted `MasterDynamicsConfig`, `StereoDelayConfig`, `FractionalDelaySamples`, and `DelaySamples` to readonly `pub struct` so callers can read fields and pattern-match directly while construction remains guarded by smart constructors; removed the 12 boilerplate getter methods (`MasterDynamicsConfig::{drive,threshold_db,ratio,attack,release,makeup_gain_db}`, `StereoDelayConfig::{left_beats,right_beats,feedback,damping}`, `FractionalDelaySamples::{samples,capacity}`).
  - Replaced free functions `pan_left_gain` / `pan_right_gain` (from both `@dsp` and root `@moondsp`) with `#valtype` readonly `pub struct StereoGains { left : Float; right : Float }` and `PanPosition::gains(self) -> StereoGains`.
  - Moved top-level type-specific bounds (`max_feedback_amount` → `FeedbackAmount::max`, `min_pulse_width` → `PulseWidth::min`, `max_pulse_width` → `PulseWidth::max`) and externally used `is_*` validators onto their respective types (`CutoffFrequency`, `FeedbackAmount`, `PanPosition`, `QFactor`, `SampleNumber`, `SliceFraction`, `StageTime::{is_valid,is_valid_at_some_rate}`, `SustainLevel`), and made the unused `is_fractional_delay_samples` / `is_pulse_width` validators private.

- **Rename `ControlUpdate` / `VoiceControlUpdate` to `ControlBatch` / `VoiceControlBatch` / `RetuneBatch` and enable `..` cascades (Phase 2; #588):**
  - Renamed `@graph.ControlUpdate[K]` → `@graph.ControlBatch[K]`, `@graph.ControlUpdateError` → `@graph.ControlBatchError`, `@voice.VoiceControlUpdate[K]` → `@voice.VoiceControlBatch[K]` (along with root `@moondsp` re-exports), and `@scheduler.VoiceControlBatch` → `@scheduler.RetuneBatch` (eliminating the name collision with `@voice.VoiceControlBatch[K]`).
  - Changed staging methods (`set`, `set_gate`, `gate_on`, `gate_off` on `ControlBatch[K]`, `set` on `VoiceControlBatch[K]`, and `RetuneBatch::push` → `set`) to return `Unit` so callers can cascade writes with MoonBit's `..` operator (`runtime.apply(batch..clear()..set(cutoff, 1200.0)..gate_on(gate))`) without `ignore(...)` boilerplate.
  - Added symmetric inspection methods across `graph::ControlBatch[K]`, `voice::VoiceControlBatch[K]`, and `scheduler::RetuneBatch` (`is_overflowed()`, `is_full()`, `length()`, `capacity()`), removed unused entry-inspection methods (`is_gate`, `matches_gate`, `contains_gate`, `value`) from `ControlBatch[K]`, and inlined `ControlBatch[K]` storage directly (removing the redundant `graph/internal/runtime/graph_control_batch.mbt` wrapper).

- **Glides and ramps are `StepSmoother` and `Ramp` (#458 stage C3, ADR-0044 decisions 4 and 5):**
  - `ParamSmoother[T]`, `ParamRamp[T]` and the `Smoothable` trait are removed, with `Smoothable` for `PhaseStep` and `PulseWidth`.
  - `StepSmoother` glides a `PhaseStep` one-pole: an exact Q0.32 step moved by the share of its distance plus a carried fraction, truncated to whole units, so it is monotone, never stalls and ends on its target, with no `Double` per sample.
  - `Ramp` moves a `Float` control in a straight line to each new target over its `RampTime`, as the envelope's counted segment: it lands on the target exactly after its length, and up to 5,592,405 samples stays between the line's ends (a longer line can pass its start by less than 2⁻²⁰ of its span). A span that is not finite jumps.
  - `StepSmoother::set_target` with the target the glide already has changes nothing, so a target sent again every block keeps the glide's carried fraction.
  - Migration: a one-pole glide of a phase step is a `StepSmoother`; any other control, a gain, a pulse width or a delay time, moves linearly on a `Ramp` of its `Float` value (convert a `PulseWidth` or a `Double` delay once a block, not per sample, to keep `Double` off the audio path). There is no one-pole smoother for other types.
  - `SmoothingTime` holds the binary32 share `1 − exp(−1 / (seconds · rate))` (`share()`) and refuses a time whose share is below 2⁻²⁴, about 349.5 s at 48 kHz.
  - The root package exports `StepSmoother`, `Ramp` and `RampTime` in place of `ParamSmoother` and `Smoothable`.

- **`BandLimitedOscillator` and `PulseWidth` are Q0.32 (#458 stage C2b, ADR-0044 decisions 1 and 3):**
  - The PolyBLEP oscillator's phase is a Q0.32 fraction of a turn, as `Oscillator`'s is. The distance to each edge is an exact integer, so a phase just below a pulse width is never read past it; the residual runs in `Float`, within 26·2⁻²⁴ of the `Double` formula.
  - `PulseWidth` holds whole units of 2⁻³² turn, truncated and kept at least 0.01: `value()` is in [0.01, 0.99], up to one unit below the width asked for, and makes the same width again.
  - The oscillator reads with `tick_waveform`, `tick_waveform_offset` (phase modulation, its own operation) and `process_waveform`; `tick_saw`, `tick_square`, `tick_pulse`, `process_saw`, `process_square` and `process_pulse` are removed, and no read takes `phase_offset_turns` as a default argument.

- **Unify `graph` parameter bindings, direct oscillator frequencies, natural signal methods, and labelled diagnostics (Phase 1; #588):**
  - Replaced `ParamBind[K]` and all `*_bind?` arguments across `PatchBuilder`, `Signal`, and `StereoSignal` with `PatchBuilder::bind(key, default?, unit~ = Linear, scale~ = 1.0) -> BoundParam` and the sealed `SettingInput` trait (implemented for `Double` and `BoundParam`). Omitting `default?` inherits each parameter's neutral default (or raises `PatchError::MissingDefault` for parameters without a neutral default such as `cutoff_hz` and oscillator frequency), unattached `BoundParam` values raise `PatchError::UnusedBinding`, and cross-builder `BoundParam` values raise `PatchError::CrossBuilderSignal`.
  - Updated `PatchBuilder::oscillator`, `sine`, `saw`, `square`, and `triangle` to accept `freq : &FreqInput` (sealed for `Double`, `BoundParam`, and `Signal[K]`), unifying fixed frequencies, bound parameters, and dynamic modulation.
  - Renamed `Signal::apply_envelope` to `Signal::shaped_by(env, level~ = 1.0)` and `Signal::delay` / `StereoSignal::delay` parameters to `(max_delay_s~, delay_s?, feedback?)`; defaulted `q~ = 0.707` on `biquad`/`lowpass`/`highpass`/`bandpass`.
  - Converted positional payloads on `PatchError`, `PatchCompileError`, and `PatchRejection` to labelled arguments (`node~`, `kind~`, `param~`, `value~`, `binding~`, `from~`, `to~`, `slot~`, `expected~`, `actual~`, `key~`).

- **`Oscillator` and `PhaseStep` are Q0.32 (#458 stage C2, ADR-0044 decisions 1–3):**
  - The phase is a fraction of a turn in 2⁻³² units that wraps by overflow, and `PhaseStep` is two's-complement units in [−½, ½) turn. A step truncates `freq_hz / sample_rate` toward zero to whole units, then folds it: it is within one unit, `sample_rate / 2³²` Hz (11.2 µHz at 48 kHz), of the turns asked for, up to one unit slow below half a turn, and a frequency under one unit is a zero step. `PhaseStep::turns()` and `freq_hz()` return the quantized step exactly, and frequencies that truncate to the same unit compare equal. `scale` scales the quantized step.
  - The sine is `trig`'s new `sine_of_q32`, a binary32 polynomial within 2.1e-7 of `sin`. Saw and Triangle round once to `Float`, within 2⁻²⁵ of the exact waveform; Square is exact.
  - `tick_waveform` and `tick_sine` no longer take `phase_offset_turns`; phase modulation is `tick_waveform_offset` / `tick_sine_offset`. An offset converts to Q0.32 as a step does.
  - New `PhaseStep::of_float_turns(Float)` builds a step on the audio path; NaN or an infinity is a zero step.
  - A graph oscillator whose frequency is an audio-rate signal converts it in `Float` every sample; one with a block-rate frequency prepares its step once per block, also when its phase is modulated or it runs sample by sample in a feedback loop.

- **`Adsr` runs its stages as counted lines in `Float` (#458 stage C1, ADR-0044 decision 4):**
  - A stage is a straight line counted down to its end: a whole stage takes its length and ends on its level exactly, and its levels are monotone and stay between its start and end; the first samples of a stage longer than 5,592,405 samples can pass its start by less than 2⁻²⁰ of its span. `Adsr` used to add an increment each sample, so a stage could take one sample more than its length.
  - `StageTime` holds whole samples, `⌈seconds · sample_rate⌉`, and refuses a time longer than 2,147,483,647 samples at the rate with `InvalidStageTime`. `is_stage_time` takes the sample rate; `is_stage_time_at_some_rate` asks at the lowest rate. A graph refuses such an `Attack`, `Decay` or `Release` when it compiles or when the value is set.
  - A gate-on from a ringing level, a parameter change and a state copy go on from the present level for the share of the stage left, rounded up to whole samples, at the new length; a parameter change that leaves the present stage's length and end level as they are leaves it untouched. A stage with nothing to cover takes no sample, so an attack's last sample can be followed by the sustain level when the decay is instant, and a gate-off at level 0 goes idle at once. A gate-off from any level above 0 still releases over the whole release.
  - `Adsr::level()` returns `Float`.

- **Remove `graph::ValueRef` side-channel and `voice::VoiceParam`; move voice mixer strip into `VoicePool` (#555):**
  - Removed `ValueRef`, `BoundTarget::Value`, `Patch::value`, `PatchBuilder::value`, `PatchRuntime::value`, `PatchError::{DuplicateValueBinding, InvalidValueRange}`, `ControlStatus::InvalidValue`, and `PatchRejection::InvalidValue` so `graph/` is pure DSP without string-keyed host value cells.
  - Replaced `voice::VoiceParam` (`bind_to`) and `VoicePoolError::InvalidVoiceValueRange(String)` with `VoicePool`-owned mixer strip configuration (`gain_key?`, `pan_key?`, `reverb_send_key?`, `delay_send_key?`, `duck_key?`), `VoiceMixParam`, `VoicePoolError::GateKeyMixConflict`, `VoiceRejection::InvalidMixValue`, and `#valtype VoiceControlHandle[K]` / `VoiceControlUpdate[K]` (which prevent gate writes in staged voice retune batches at compile time).
  - Removed `player::bind_voice_frame`; `player`, `clap_engine`, and `scheduler` now configure mixer-strip keys directly on `VoicePool` and use `VoiceControlUpdate` / `VoiceControlHandle`.
- Mini reports `OverLimit(ConstructionWork(at))` when expanding material for
  lowering exceeds the construction budget (#570). `at` is the
  UTF-16 offset of the expression. A slow query rate cannot lift this limit.
  `every` and `jux` document IDs now encode shared receivers once. This changes
  their textual IDs and those of enclosing nodes, without changing musical seeds.
  Unused definitions and sections no longer consume document occurrence numbers.

- `degrade_by`, `.degradeBy(p)` and `?` now draw from the integer seed and
  exact onset fraction on every target (#570). Saved scores can drop different
  notes than in previous versions. Drop probabilities and seed order are unchanged.

- **Update `@moondsp/browser` TypeScript API to intent-first authoring and remove legacy `exit_deliverable` Wasm exports (Phase 4; #555):**
  - Replaced `PatchBuilder.biquad(input, mode, cutoff, q)` and the `BiquadMode` type with `lowpass(input, { cutoffHz, q })`, `highpass(input, { cutoffHz, q })`, and `bandpass(input, { cutoffHz, q })` (plus exported `FilterOptions<Name>` and `AdsrOptions<Name>`, with uniform `INVALID_PATCH` option validation and opaque `WeakMap`-branded `ParamRef<Name>` tokens).
  - Added waveform shorthands `sine(frequency)`, `saw(frequency)`, `square(frequency)`, and `triangle(frequency)` alongside `oscillator(waveform, frequency)`.
  - Replaced `PatchBuilder.mul(left, right)` with `multiply(left, right)` for general signal multiplication and `applyEnvelope(signal, envelope)` requiring `Signal<'adsr'>` at both compile time and runtime.
  - Kept `PatchEngine` as the intentional browser AudioWorklet host runtime name (distinct from MoonBit's pure DSP `PatchMixer`) and documented the distinction in `web/graph-engine.d.ts`.
  - Removed the legacy milestone `exit_deliverable` Wasm exports (`browser/browser_exit_deliverable.mbt`, `web/processor.js`, `web/index.html`, `playwright-tests/compiled-dsp.spec.js`) and updated `browser/browser_abi.baseline`.

- **Make `VoicePool[K]` generic, decouple `voice/` from `control`, unify held-note policy in `scheduler`, and rename ambiguous `Control` shorthand variants (Phase 3, part 3b; #555):**
  - Extracted `ControlValue` into zero-dependency leaf package `dowdiness/moondsp/control/value` (re-exported by `control` and root `moondsp`) so `voice/` has zero production dependency on the 23-variant `.mini` `Control` enum; tightened `scripts/check-architecture-boundaries.sh` to enforce this boundary.
  - Deleted `ControlSource` trait and exposed direct `Controls::value` / `Controls::reader` methods on `pattern::Controls`.
  - Parameterized `VoicePool[K]`, `VoiceSelection[K]`, and `VoiceRejection[K]` over key type `K` with optional `gate_key? : K`, zero-allocation pull-based `note_on(source, value~, reader?=no_reader) -> NoteOnResult` / `check_note_on(source, value~) -> Bool`, `#valtype pub(all) enum NoteOnResult { Started(VoiceHandle); PatchRejected }` (removing redundant `NoteOnStatus`), and read-only `duck_envelope~ : ArrayView[Float]` in `VoicePool::process`.
  - Moved `.mini` held-note policy (`Hold`/`Attack`/`Decay`/`Sustain`/`Release` duration gating and `NoteGate`) and `Control::follows()` filtering out of `voice/` and unified them in `scheduler/`.
  - Decoupled `clap_engine/` from `@control.Control` via its own private `ClapControl` enum and `VoicePool[ClapControl]`.
  - Renamed ambiguous `.mini` shorthand variants on `control::Control`: `Room` → `ReverbSend`, `Delay` → `DelaySend`, `Lpf` → `LowpassCutoff`, `LpfResonance` → `LowpassResonance`, `Hpf` → `HighpassCutoff`, `HpfResonance` → `HighpassResonance` (preserving `Control::name()` wire strings `"room"`, `"delay"`, `"lpf"`, etc.).

- **Unify block processing verbs, split read-only `StereoView` vs mutable `MutStereoView`, unify `output() -> StereoView`, and isolate `mini::WireLookup` (Phase 3, part 3a; #555):**
  - Split `@dsp.StereoView` into read-only `#valtype StereoView` (`ArrayView[Float]` pair, `StereoBuffer::as_view`) and mutable `#valtype MutStereoView` (`MutArrayView[Float]` pair, `StereoBuffer::mut_view`, `MutStereoView::as_view(start?, end?)`), matching MoonBit's `ArrayView` / `MutArrayView` convention. Updated `StereoReverb::process` and `StereoDelay::process` to take read-only `input~ : StereoView` and mutable `output~ : MutStereoView`, and `MasterDynamics::process`, `VoicePool::process`, and `PatternScheduler::process` to take `MutStereoView` (with `MutStereoView::empty()` defaults for omitted send buses).
  - Unified output reading onto zero-allocation cached `output() -> @dsp.StereoView` across `PatchRuntime`, `Player`, and `Performance`, removing the duplicate `PatchRuntime::left`/`right`, `Player::left_sample`/`right_sample`, and `Performance::left_sample`/`right_sample` accessors.
  - Unified `scheduler` verbs: renamed `PatternScheduler::render_block` to `process`, `kill_all_voices` to `silence_all_voices`, `reset_transport_and_kill_notes` to `reset_transport_and_silence_voices`, and `ActiveVoiceEffect::Kill` to `ActiveVoiceEffect::Silence`.
  - Clarified unit/parameter names: renamed `Playback::start_skipping_leading_silence` and `Cue::start_skipping_leading_silence` parameter `before~` to `max_skip_frames~`; renamed `NoteVoice` / `SamplerVoice` fields `lpf_hz` / `lpf_q` to `lowpass_cutoff_hz` / `lowpass_q` and `shape_voice_chain` parameters `lpf_hz` / `lpf_q` / `hpf_hz` / `hpf_q` to `lowpass_cutoff_hz` / `lowpass_q` / `highpass_cutoff_hz` / `highpass_q`.
  - Moved `Draft::locate_origin_fields`, `locate_frame_fields`, and `locate_signal_fields` onto an explicit `#valtype` `mini::WireLookup` boundary returned by `Draft::wire_lookup()` (`locate_origin`, `locate_frame`, `locate_signal`).

- **Replace C-style out-params and split side-channel getters with `#valtype` value returns in `time`, `transport`, and `voice` (Phase 3, part 2; #555):**
  - Made `@time.Rational` a `#valtype` struct with a zero-allocation `Rational::Rational` constructor on `native`.
  - `clock.position()` and `track.playhead.phase()` return an exact
    `@time.Rational`. Call `.to_double()` for a floating-point value.
  - `track.next_step()` and `track.next_onset()` return a `NextStep[T]`
    value you can keep. Match `Step(index~, offset~, payload~)` or `End`.
    `next_step()` includes rests and `next_onset()` skips them.
  - Replaced `VoicePool::note_on(controls, into~ : StartedNote) -> VoiceStatus` and mutable `StartedNote` with `VoicePool::note_on(controls) -> NoteOnResult` (`#valtype` struct carrying `status : NoteOnStatus`, `handle`, `gate`, `seconds`), removing `StartedNote` out-parameter fields from `PatternScheduler` and `ClapSynth`.
  - `scripts/check-native-render-allocations.py` checks the clock,
    sequencer and track render paths for heap allocations.

- **Unify `AudioPatch` and `LivePatch` into `PatchRuntime` and rename `PatchEngine` to `PatchMixer` (Phase 3, part 1; #555):**
  - Merged `@graph.AudioPatch[K]` and `@graph.LivePatch[K]` into a single `@graph.PatchRuntime[K]`
    with optional block-boundary hot-swap (`swap(next, crossfade_samples~ = 0) -> Unit raise PatchSwapError`)
    and `is_switching() -> Bool`. Crossfade buffers (`@staging.Crossfader`) are allocated lazily
    only for positive-length swaps (`crossfade_samples > 0`) and released on settle; steady-state
    runtimes and zero-sample cuts pay zero extra memory or buffer-copy overhead. Deleted internal
    `DspHotSwap`, `HotSwapError`, and `HotSwapQueueError`.
  - Deleted `AudioPatch`, `LivePatch`, `LivePatchError`, and `LivePatchSwapError`, replacing them
    with `PatchRuntime` and `PatchSwapError` (`PendingSwap`, `NegativeCrossfade(Int32)`,
    `RecompileRejected(PatchCompileError)`).
  - Renamed `@engine.PatchEngine[K]` to `@engine.PatchMixer[K]`, `@engine.PatchEngineError` to
    `@engine.PatchMixerError`, and `EngineClosed` to `MixerClosed` (re-exported from root
    `@moondsp`), backed by `@graph.PatchRuntime[K]`.

- **Eliminate runtime param binding, float gate encoding, and silent process fallbacks (Phase 2, part 8; #555):**
  - Replaced untyped `Signal::bind(key, NodeParam)` and `StereoSignal::bind(key, NodeParam)`
    with compile-time-typed `ParamBind[K]` optional arguments directly on node constructors
    (`adsr`, `sample_player`, `Signal::gain`/`apply_envelope`/`biquad`/`lowpass`/`highpass`/
    `bandpass`/`delay`/`clip`/`pan`, `StereoSignal::gain`/`biquad`/`lowpass`/`highpass`/
    `bandpass`/`delay`/`clip`; controllable constant signals use `PatchBuilder::param`).
    Deleted `PatchError::InvalidParamForNode`, `PatchError::DuplicateParamBinding`, and
    `PatchError::DuplicateGateBinding` — those error states are now unrepresentable at compile time.
  - Structurally separated numeric and gate rows in `SlotTable` (`SlotRow::Numeric` vs
    `SlotRow::Gate`), removing the parallel `row_is_gate` array and unreachable branches,
    and replaced `1.0`/`0.0` float gate encoding in `ControlBatch` with an explicit
    `BatchKind` (`Numeric | GateOff | GateOn`) and `gate_value(index) -> Bool`.
  - Split `process(frames?)` into infallible full-block `process() -> Unit` and explicit
    sub-block `process_frames(frames : Int32) -> Bool` on `CompiledGraph`, `AudioPatch`,
    `DspHotSwap`, and `LivePatch` (returns `false` and renders silence on out-of-range
    `frames`, zero-allocation on native).
  - Replaced the `-1` sentinel in `find_single_output_index` (`graph_compile.mbt`) with `Int32?`.

- **Delete legacy string graph API, eliminate `String` node names, and clean up `PatchBuilder` internals (Phase 2, part 7; #555):**
  - Physically deleted the legacy string-addressed graph authoring and topology-edit API:
    `GraphDocument`, `Node`, `PatchEdit`, `PatchEditError`, `LivePatchEditError`,
    `Patch::Patch`, `Patch::edit`, `Patch::with_controls`, `Patch::node`, `Patch::entries`,
    `Patch::contains_node`, `Patch::contains_retired_node`, `Patch::revision`,
    `Patch::node_rate`, `Binding[K]`, `ControlTarget`, `LivePatch::edit`,
    `LivePatch::edit_one`, `WrittenControls`, `CompiledNode::continue_from`,
    `graph_state_transfer.mbt`, and `@voice.VoiceParam::binding`. `Patch::build` /
    `Patch::build_stereo` and `LivePatch::swap` are now the single authoring and
    hot-swap pipeline.
  - Eliminated all synthetic `"n0"` node names and `String` node identifiers across
    `AnalyzedGraph`, `GraphProgram`, `CompiledGraph`, `PatchError`, `PatchCompileError`,
    `PatchRejection`, `VoicePoolError::UngatedEnvelope(Int32)`, `ParamTarget`,
    `GateTarget`, and `Patch::adsr_nodes() -> ReadOnlyArray[Int32]`.
  - Decoupled `graph/browser/browser_graph_decode.mbt` from `PatchBuilder` internal node
    counts by exposing `PatchBuilder::node_count(self) -> Int32` and populating
    `builder_to_source` dynamically after each emitted node.
  - Collapsed `PatchBuilder`'s boolean error flags (`cross_builder`, `invalid_remap`) into
    a single `error : PatchError?` field and replaced `-1` integer sentinels with `Int32?`
    in `ForwardRef(target~ : Int32?)`, `Signal.id`, and `StereoSignal.id`.

- **Direct indexed IR pipeline, production migration off legacy string graph API, and `Signal::remap` / `named` / `replay` cleanup (Phase 2, part 6; #555):**
  - Added `AnalyzedGraph::analyze_indexed` and `BoundTemplate::of_indexed` so `Patch::build`
    and `Patch::build_stereo` compile directly from `PatchBuilder` indexed nodes to
    `CompiledTemplate` without materializing a `GraphDocument` or `"n0"` string node names.
  - Migrated the remaining production files (`browser/browser_topology_edit.mbt`,
    `browser/browser_stereo_topology_edit.mbt`, `graph/browser/browser_graph_decode.mbt`,
    and `graph/browser/browser_graph_host.mbt`) to `Patch::build` / `Patch::build_stereo`
    and `LivePatch::swap`; zero non-test `.mbt` files now use `Patch([...])`, `Node::*`,
    `PatchEdit`, or `LivePatch::edit`.
  - Removed `Signal::named`, `StereoSignal::named`, and `@moondsp.replay` / `@graph.replay`.
  - Replaced `Signal::remap`'s silent `constant(to_min)` fallback on zero-span or non-finite
    ranges with `PatchError::InvalidRemapRange`.

- **Typed `#valtype ParamHandle[K]` & `GateHandle[K]`, zero `InvalidGateValue`, and `LiveState[K]` (Phase 2, part 3; #555):**
  - Replaced untyped `ControlHandle` with `#valtype ParamHandle[K]` (numeric parameters/values)
    and `#valtype GateHandle[K]` (envelope gates), resolved via `control(key)` and
    `gate_control(key)` on `Patch`, `AudioPatch`, and `LivePatch`.
  - Rejected mixing gate and numeric targets on the same key at parse time via
    `PatchError::MixedGateAndParamBinding(Int32)`.
  - Replaced numeric gate writes (`0.0` / `1.0`) with boolean `set_gate` /
    `set_gate_handle` / `ControlUpdate::set_gate` / `gate_on` / `gate_off`,
    removing `ControlStatus::InvalidGateValue` and `PatchRejection::InvalidGateValue`
    completely (the untyped JS browser host FFI boundary now parses `0.0`/`1.0` once
    at the boundary).
  - Updated `ControlUpdate::set` / `set_gate` / `gate_on` / `gate_off` and
    `VoiceControlBatch::push` to return `Bool` so callers immediately see capacity
    saturation instead of silent no-op staging; added `ControlUpdate::capacity`,
    `is_full`, `is_gate`, `matches_gate`, and `contains_gate`.
  - Modeled `LivePatch[K]` with a single `LiveState[K] { Steady | Switching }` sum
    type (eliminating nullable `pending : AudioPatch[K]?`) and removed dead defensive
    bounds clamping in `DspHotSwap::crossfade_channel`.

- **Typed `param` / `gate` signals, static `SignalRate`, and unified oscillators (Phase 2, part 2; #555):**
  - Added `PatchBuilder::param(key, default~, unit?, scale?) -> Signal[K]` backed by
    a first-class `DspNode::Param` / `NodeKind::Param` node (never constant-folded,
    retaining exact `Double` precision on block-rate oscillator frequency paths).
  - Added `PatchBuilder::gate(key) -> GateSignal[K]` and `PatchBuilder::adsr(gate? : GateSignal[K], ...)`,
    and removed `Signal::bind_gate` so only envelopes can be gated by construction.
  - Added static `SignalRate` (`Constant | ControlRate | AudioRate`) analysis and
    `Patch::node_rate(name)` so `OscillatorFrom` automatically runs at block rate
    (single `PhaseStep` per block) when its frequency input is `Constant` or
    `ControlRate` and `phase` is `None`.
  - Unified `PatchBuilder::oscillator`, `sine`, `saw`, `square`, and `triangle` to
    accept `Signal[K]` directly (with optional `phase? : Signal[K]`) and removed the
    redundant `oscillator_from`, `sine_from`, `saw_from`, `square_from`, and
    `triangle_from` builder methods.

- **Graph & control runtime ergonomics (Phase 2, part 1; #555):**
  - Removed the redundant `DspContext` argument from `AudioPatch::process`,
    `LivePatch::process`, `CompiledGraph::process`, `DspHotSwap::process`, and
    the internal `engine/lifecycle` render callback; each compiled graph uses
    its compile-time sample rate and defaults `frames` to its compiled buffer
    capacity.
  - Renamed `ControlSlot` → `ControlHandle`, `UnknownSlot` → `UnknownHandle`,
    `Patch`/`AudioPatch`/`LivePatch`/`VoicePool::slot` → `control`,
    `AudioPatch`/`LivePatch::set_slot` → `set_handle`,
    `ControlUpdate::slot` → `handle`, and labeled `ControlUpdate(capacity~)` and `VoiceControlBatch(pool~, capacity~)`.
  - Renamed `Signal::shaped_by` → `Signal::apply_envelope`,
    `scale_bipolar(from~, to~)` → `map_bipolar(min~, max~)`, and
    `scale_unit(from~, to~)` → `map_unit(min~, max~)` across `graph` and `dsp`.

- **Zero-allocation slice views (`MutArrayView[Float]`, `#valtype StereoView`) & `shorter_blocks` removal (Phase 1, part 2; #555):**
  - Removed custom `BufferView` wrapper and legacy `AudioBuffer` `#alias(every)` /
    `#alias(exists)` aliases in favor of MoonBit's native `ArrayView[Float]` and
    `MutArrayView[Float]` (`AudioBuffer::as_view`, `AudioBuffer::mut_view`,
    `StereoBuffer::mut_view`, `#valtype StereoView` with `StereoView::mut_view`
    and `StereoView::empty()`, and `AudioPatch`/`LivePatch::left`/`right`
    returning `ArrayView[Float]`).
  - Removed the redundant `DspContext` argument from all `dsp` block `process`
    methods (`Oscillator`, `BandLimitedOscillator`, `Noise`, `Adsr`, `Biquad`,
    `DelayLine`, `FractionalDelayLine`, `SamplePlayer`, `MasterDynamics`,
    `StereoDelay`, `StereoReverb`), `AudioBuffer::mix_from`, `sanitize_buffer`,
    and `VoicePool::process`; processing length is now determined directly by
    the passed `MutArrayView[Float]` / `StereoView` slice.
  - Added optional `frames? : Int32` to `AudioPatch::process`,
    `LivePatch::process`, `CompiledGraph::process`, and `DspHotSwap::process`,
    and removed `DspContext::shorter_blocks()` and `effective_sample_count()`
    along with preallocated context tables in `PatternScheduler` and `ClapSynth`.

- **Greenfield `dsp` primitive ergonomics & root facade cleanup (Phase 1, part 1; #555):**
  - **Unified configuration & oscillator naming**: Renamed `Biquad::update` →
    `Biquad::configure`, `Adsr::set_parameters` → `Adsr::configure`, and
    `Oscillator::tick` / `Oscillator::process` → `Oscillator::tick_sine` /
    `Oscillator::process_sine`.
  - **Explicit `SampleStore` API & scoped `scan`**: Renamed `SampleStore`
    constructor labels to `(max_entries~, max_samples_per_entry~,
    total_sample_capacity~)`, added labeled parameters to `begin(id~, length~,
    root_pitch~)`, `write(offset~, sample~)`, `register(id~, data, root_pitch~)`,
    and `has(id~)`, and replaced `begin_scan()` / `end_scan()` with scoped
    `SampleStore::scan(self, () -> Unit)` backed by `defer`.
  - **Self-explanatory validated constructors**: Renamed `::or_abort` →
    `::from_valid` across `dsp` and `pitch` value types (`Bpm`,
    `CutoffFrequency`, `DelaySamples`, `FeedbackAmount`,
    `FractionalDelaySamples`, `FrequencyRatio`, `MidiNote`, `PanPosition`,
    `PhaseStep`, `PulseWidth`, `QFactor`, `RampTime`, `SampleNumber`,
    `SliceFraction`, `SmoothingTime`, `StageTime`, `SustainLevel`).
  - **Root facade & `dsp` scope cleanup**: Moved `DemoSource` out of `dsp` and
    the root `dowdiness/moondsp` facade into `browser` (with local shims in
    `browser_test` / `scripts/render_allocations`), and removed internal
    validation helper re-exports (`is_finite`, `is_finite_positive`,
    `is_fractional_delay_samples`, `effective_sample_count`,
    `max_feedback_amount`, `min_pulse_width`, `max_pulse_width`,
    `is_pulse_width`) from the root facade.

- **Unified general transforms in `.every()` / `.jux()` and `PatternDoc::every` / `jux` (#540):**
  - Replaced `PatternDoc::every(transform=TimeTransform)` and `PatternDoc::jux(transform=TimeTransform)`
    with 2-child `transformed~ : PatternDoc[A]` parameters, removed `TimeTransform::every` / `TimeTransform::jux`,
    and removed the Mini callback subset (`MiniCallback` / `Callback`).
  - Callback syntax inside `.every(n, ...)` and `.jux(...)` now uses uniform method calls
    (e.g. `rev()` instead of bare `rev`, and dot-chains such as `fast(2).lpf(800)`).

- **Unified voice channel strip & parsed `Sounds` / `VoicePatch` model (`player::shape_voice_chain`, `Sounds`, `VoicePatch`, `VoiceParam::bind_to`):**
  - Routed all five built-in drums (`bd`, `sd`, `hh`, `oh`, `cp`) through the
    shared `player::shape_voice_chain` channel strip used by `NoteVoice` and
    `SamplerVoice`, removing drum special-casing so `.lpf()`, `.hpf()`,
    `.attack()`, `.decay()`, `.sustain()`, and `.release()` shape drums
    identically to synths and samples, and removed the unused `.gain(1.0)` node
    at the tail of `shape_voice_chain`.
  - Applied Parse, don't validate to `VoicePatch` and `Sounds`: made both opaque
    parsed types (`VoicePatch::new` enforces `voices >= 1`, `Sounds::new` parses
    every drum, instrument, and sampler once up front into total named fields),
    added `SamplerVoice::to_patch`, `VoicePatchError`, and `SoundsError`,
    removed `InvalidInstrumentPatch` / `InvalidSamplerPatch` from `SetupError`,
    and replaced positional `drum_pools[0]` indexing with explicit named pools.
  - Added `VoiceParam::bind_to` to register voice-frame cells directly on
    `PatchBuilder`, eliminating the `BindingTarget` validate-and-no-op match in
    `player::bind_voice_frame`.

- **Semantic `dsp`, `pattern`, and `mini` API unification (Phase 2):**
  - **`dsp` tagless scaling vocabulary**: Replaced `range(input, lo, hi)` with
    `scale_bipolar(input, from~, to~)`, added `scale_unit(input, from~, to~)`
    for `[0, 1]` signals, and replaced `lin_map(input, in_lo, in_hi, out_lo, out_hi)`
    with `remap(input, from_min~, from_max~, to_min~, to_max~)` across `dsp` and
    root facade re-exports, matching `graph::Signal`.
  - **`pattern` control naming**: Removed the `s_` prefix from `Pat[ScoreEvent]`
    control combinators: renamed `s_gain` → `gain`, `s_pan` → `pan`,
    `s_lpf` → `lowpass`, and `s_hpf` → `highpass`.
  - **`mini` structured error model**: Unified `parse`, `parse_doc`,
    `parse_snapshot`, `parse_song`, and `project_notation_nodes` to raise
    `SourceProblem` instead of returning `Result[_, String]`, matching
    `PlaybackInput::lower`, `PlaybackInput::playable_within`, and
    `capture_pattern`.

- **Block and clock status in `transport` and `scheduler`**
  - `Track::begin_block`, `Sequencer::begin_block` and `StepHits::render_block`
    return `BlockStatus`. Check `is_ready()` or match `Ready`, `BlockUnread`
    and `ClockExhausted`. Drain an unread block before opening the next
    one (#440, #444).
  - `Clock::begin_block`, `Clock::advance` and `PatternScheduler::process`
    return `ClockStatus`. Check `is_completed()` or match `Completed` and
    `Exhausted`.

- **Semantic `voice` status & MIDI-aligned lifecycle (`VoiceStatus`, `note_on`, `silence_voice`):**
  - Replaced `VoiceControlError?` (`None` = success, `Some(err)` = refusal) with
    a flat, zero-allocation `VoiceStatus` enum (`Applied`,
    `InvalidVoiceHandle`, `PatchRejected`, `InvalidHeldValue`) and
    `VoiceStatus::is_applied(self) -> Bool` across `voice` (`VoicePool`,
    `VoiceSelection`), root facade re-exports, `scheduler`
    (`PatternScheduler::apply_pattern_voice_effect`,
    `apply_song_voice_effect`, `queue_pattern_snapshot_effect`,
    `queue_song_snapshot_effect`), `clap_engine`, and probes.
  - Aligned `VoicePool` lifecycle verbs consistently with MIDI:
    renamed `VoicePool::start_note` → `VoicePool::note_on` (pairing with
    `check_note_on`, `note_off`, `note_off_all`) and `VoicePool::stop_now` →
    `VoicePool::silence_voice` (pairing symmetrically with `silence_all`).
- **ADR-0044 Slice 1 (Semantic, self-explanatory `Patch`, `Signal`, `player`, `sounds`, and `identity` naming):**
  - Replaced `Signal::range(lo, hi)` with explicit `Signal::scale_bipolar(from~, to~)` and added `Signal::scale_unit(from~, to~)` for `[0, 1]` envelope outputs.
  - Replaced `Signal::lin_map(in_lo~, in_hi~, out_lo~, out_hi~)` with `Signal::remap(from_min~, from_max~, to_min~, to_max~)`.
  - Replaced `Signal::envelope_gain(envelope~, level~)` with `Signal::shaped_by(envelope, level? = 1.0)` and unified `Node::envelope_gain` to use `level~` instead of `amount~`.
  - Added `PatchBuilder::sine_from`, `saw_from`, `square_from`, and `triangle_from` shorthands.
  - Renamed `identity::GraphNodeId` → `identity::PatchNodeId`, `player::NoteTemplate` → `player::VoicePatch` (`patch` field), `NoteVoice::template()` → `NoteVoice::to_patch()`, `NoteVoice.amount` / `SamplerVoice.amount` → `level`, and `SetupError::InvalidInstrumentGraph` / `InvalidSamplerGraph` → `InvalidInstrumentPatch` / `InvalidSamplerPatch`.
  - Added `player::bind_voice_frame` and rewrote `sounds/sounds.mbt` drum patches directly with `Patch::build`, `scale_unit`, `sine_from`, and `shaped_by`.

- **ADR-0043 Phase 3 (`@moondsp/browser` TypeScript & browser API migration):**
  - Renamed `Graph(params, build)` / `Graph<Name, Gate>` to
    `Patch(params, build)` / `Patch<Name, Gate>`, `GraphBuilder<Name>` to
    `PatchBuilder<Name>`, `GraphSignal<Kind>` to `Signal<Kind>`, and
    `GraphUpdate<Name, Gate>` to `PatchUpdate<Name, Gate>`.
  - Renamed `GraphEngine` / `GraphEngine(options)` to `PatchEngine` /
    `PatchEngine(options)`, `MountedGraph<Name, Gate>` to
    `MountedPatch<Name, Gate>`, `GraphEngineOptions` /
    `GraphEngineWaitOptions` to `PatchEngineOptions` /
    `PatchEngineWaitOptions`, and `GraphEngineError` /
    `GraphEngineErrorCode` to `PatchEngineError` / `PatchEngineErrorCode`
    (`'INVALID_GRAPH'` → `'INVALID_PATCH'`).
  - Updated `web/audio-power.{js,d.ts}`, `web/graph-example.html`,
    `examples/basic-synth/core/`, `packages/browser/README.md`, and
    `playwright-tests/` to the unified `Patch` / `PatchEngine` API.

- **ADR-0043 Phase 2b (complete legacy removal & unified Patch vocabulary):**
  - **Single blueprint & builder (`graph`)**: `Patch[K]` is now the sole public
    graph blueprint type and `PatchBuilder[K]` is the sole builder.
    `GraphBuilder` is removed (`replay(patch, root~)` operates directly on
    `Patch[K]`); `GraphDocument`, `AnalyzedGraph`, and `BoundTemplate[K]` are
    package-private; `Patch::compile`, `Patch::document`, `Patch::template`,
    and `AudioPatch::compile` are removed.
  - **Flattened error hierarchy**: Merged `GraphDocumentError` and
    `ControlBindingError` directly into `PatchError` (with
    `Edit(Int32, PatchEditError)` and `DuplicateParamBinding`); removed public
    `HotSwapError` and unreachable `HotSwapQueueError`; simplified
    `LivePatchError` to `Compile(PatchCompileError)` / `NegativeCrossfade(Int32)`
    and `LivePatchEditError` to `PendingSwap` / `InvalidPatch(PatchError)` /
    `RecompileRejected(PatchCompileError)`.
  - **Purified `LivePatch[K]`**: Removed `LivePatch::from_audio`,
    `LivePatch::from_document`, `LivePatchError::Bindings`, and
    `LivePatchEditError::NoEditableBlueprint`. `LivePatch[K]` always owns an
    editable `Patch[K]` and swaps directly via `swap(next : Patch[K])`
    (enforcing `self.channels()` at compile time).
  - **`engine` migration**: Renamed `GraphEngine` → `PatchEngine`,
    `MountedGraph` → `MountedPatch`, and `EngineError` → `PatchEngineError`,
    mounting `Patch[K]` directly.
  - **`voice` migration**: `VoicePool` now accepts `Patch[@control.Control]`
    directly (`set_patch`, `set`, `apply`, `start_note(c, into=started)`,
    `StartedNote`, `stop_now`, `silence_all`, `VoiceParam::ReverbSend`,
    `VoicePoolError::InvalidVoiceValueRange`).
  - **Legacy vocabulary cleanup**: Renamed `DspNode` → `Node`, `GraphTopologyInputSlot` → `InputSlot`, `GraphTopologyEditError` → `PatchEditError`, `ControlBindingMap` → `BindingMap`, `VoiceControlError::Graph` / `VoiceRejection::Graph` → `Patch`,
    `DspNodeKind` → `NodeKind`, `GraphParam` (`Amount`/`Number`) → `NodeParam`
    (`Gain`/`Sample`), `ControlBinding[K]` (`graph`/`gate`/`cell`) →
    `Binding[K]` (`param`/`gate`/`value`), `ControlTarget` / `BoundTarget`
    (`Graph`/`Cell(least~, greatest~, initial~)` →
    `Param`/`Value(min~, max~, default~)`), `CellRef` → `ValueRef`,
    `Patch::cell` / `AudioPatch::cell` → `value`,
    `PatchError::{DuplicateCellBinding, InvalidCellRange}` →
    `{DuplicateValueBinding, InvalidValueRange}`, and
    `PatchRejection::{InvalidCellValue, BatchCapacityExceeded}` →
    `{InvalidValue, CapacityExceeded}`.

- **ADR-0043 Phase 2a (`graph` runtime & live-editing consolidation):**
  - Renamed `Dsp[K]` to `AudioPatch[K]` (adding custom constructor
    `AudioPatch(patch, context, channels?)`) with humanized methods
    `set_slot`, `apply`, `check`, `rebind`, `reset`, and `has_finished`.
  - Unified `DspHotSwap[K]` and `DspTopologyController[K]` into `LivePatch[K]`
    (`LivePatch(patch, context, crossfade_samples?, channels?)`,
    `LivePatch::from_audio`, `swap`, `edit`, `edit_one`, `apply`, `set`,
    `set_slot`, `process`).
  - Replaced `GraphControlError?` with flat, zero-allocation `ControlStatus`
    across `AudioPatch`, `LivePatch`, and `MountedGraph::apply`.
  - Renamed `ControlBatch[K]` / `ControlBatchError` to `ControlUpdate[K]` /
    `ControlUpdateError` (`set`, `gate_on`, `gate_off`), `GraphTopologyEdit`
    (`Insert`/`Replace`/`Delete`) to `PatchEdit` (`Add`/`Replace`/`Remove`),
    `GraphCompileError` to `PatchCompileError`, and `GraphRejection[K]` to
    `PatchRejection[K]`.

- `@pattern.GateFraction`, `Pat::gate`, `PatternDoc::gate`, and
  `PatternDocNode::Gate` are removed (#515): mini `.gate(n)` now lowers to
  `@control.Control::GateRatio` and scales note-off timing in the scheduler,
  so arbitrary decimal gates (e.g., `.gate(0.88)`) no longer inflate rational
  `TimeSpan` denominators or `QueryCost.magnitude`. `ExpansionDetail` gains
  `layer : String?` and `ExpansionMetric` aliases `@pattern.QueryCostMetric`.
- Import `Instrument`, `Sample`, `SampleSource`, and `Sound` from
  `dowdiness/moondsp/score/sound`; `score` no longer re-exports them.
- Use `@transport.Steps::over(table[:], cycles=1)` to fit a table into
  one cycle (#510). For independent spacing, pass a `StepRate` to
  `@transport.Steps(table[:], rate)`.
- Construct a `step_score.GridShape` with the requested `steps_per_cycle`
  and `cycles`, then pass it as `shape` to `step_score/mini.lower_drums`
  (#510). Use `score.shape()` when lowering an emitted grid again.
  A slowed drum's continuation does not introduce a new hit in the grid.
- Positive `CycleCount` values now come from `@time.CycleCount(count)`.
  Non-positive counts raise `NonPositiveCycleCount`.
- The native bridge accessors `mb_engine_left_sample` and `mb_engine_right_sample`
  now return C `float`. Rebuild native callers against `moondsp_clap_moonbit.h`;
  the symbol names have not changed. The browser `tick` return ABI is unchanged.
- DSP oscillator, noise, envelope, demo source and delay sample APIs now use
  `Float`, as do phase modulation signals, clip thresholds, pan gains and
  stereo mixdown. Pass samples directly between primitives and buffers.
  Oscillator phase, delay positions and recursive feedback math remain `Double`.
  Graph clip thresholds must stay positive and finite when converted to `Float`.
- `Biquad::tick` now accepts and returns `Float`. Replace calls to
  `tick_float` with `tick`. Coefficients and recursive state remain `Double`.
- Offline `render` and the CLI's `Rendering.samples` now return interleaved
  `ReadOnlyArray[Float]`. `Stats::of` accepts `ArrayView[Float]`. CLI WAV
  output remains IEEE float32; decoding external files retains its precision.
- `cli/render`'s `Rendering::encode_wav()` replaces `Rendering::wav()` and
  returns `EncodedWav`. After writing its `bytes`, pass it as the `wav`
  argument of `Rendering::to_lines` (#517).
- `Player::left_sample`, `Player::right_sample`, `Performance::left_sample`,
  and `Performance::right_sample` now return the stored `Float` instead of
  widening it to `Double`. Use `.to_double()` when a caller needs a `Double`.
- `SamplePlayer::tick` now returns `Float`. At fractional positions it rounds
  the interpolated sample to binary32; widening the result cannot recover the
  former `Double` value. The read position and playback rate remain `Double`.
- `@mini.DraftState::tracking()` and `@mini.DraftTracking` are removed (#322);
  identity tracking mode stays private to `Draft` so pattern/song shape
  switches still start a fresh source epoch while over-limit drafts continue
  reporting `OverLimit(Length)` through `DraftState::diagnostic()`.
- `PlaybackPattern[A, O]` and `LoopingPattern[A, O]` now carry the origin type `O` (`Unit` for untracked snapshots, `EventOrigin` for tracked snapshots) instead of erasing it in a runtime enum (#406): `LoopingPattern::source` and its redundant snapshot type parameter `S` are removed, `AdmittedMaterial::Loop` holds `LoopingPattern[ScoreEvent, EventOrigin]`, `PlaybackPattern::query_for_entry` / `query_for_entry_into` pass `O` directly, `PlaybackPattern::query_tracked_for_entry` / `query_tracked_for_entry_into` pass `EventWithOrigin[A]` without `Option`, `SongContent` drops `playback()`, and `PlaybackSnapshot::pattern` / `song` and `Score::pattern` / `song` dispatch statically via `PlaybackOrigin` and `PlaybackSongContent`.
- `@transport.TimeOutOfRange` is renamed to `@transport.ClockExhausted`
  for fallible time conversions such as `PatternScheduler::sample_at` (#449).
- `DspValueError` gains `InvalidPulseWidth(Double)` (#334, #484) and
  `InvalidFractionalDelaySamples(Double, Int32)` (#332, #486), and
  `SongBuildError` gains `DurationOverflow` (#407, #488).
- `DemoSource(sample_rate)` parses its `SampleRate` once at construction
  instead of on every tick; `DemoSource::tick_source` and browser
  `tick`/`tick_source` drop `sample_rate~`, and the browser host gains
  `init_demo(sample_rate)` (#358, #480).
- `SourceLimit::PatternExpansion` and `SourceLimit::ArrangementExpansion` now
  carry `ExpansionDetail` (metric, measured amount, limit, and optional section
  name) (#374, #482).
- `cli/check`'s `Verdict::Accepted` now carries an `AcceptedScore` with the
  cue, playable score, and warnings. `Playable::solos()` replaces the
  raw `LetDeclaration` metadata API for layer rendering (#517).
- Transport constructors validate their inputs before playback (#438).
  `SampleRate(hz)` raises `InvalidSampleRate`, `BlockFrames(frames)` raises
  `InvalidBlockSize`, and invalid step patterns raise `StepLayoutError`.
  `Clock::at_start(tempo, sample_rate)` and
  `Sequencer(steps, tempo, sample_rate~)` accept validated values.
  `@scheduler.max_query_window_for(sample_rate~, frames~)` uses the same
  rate and block size. `PatternScheduler` reports unsupported formats
  through `@scheduler.SetupError`.
- `@transport.reachable(position)` returns `Some(reachable)` for positions
  from zero through the common clock limit, about 100 million cycles
  (#438, #448). Any clock can convert that position with
  `clock.sample_at(reachable)` or test it with `clock.has_reached(reachable)`.
  `TickGrid::at_or_after` returns a `Tick?` for playback origins (#453).
- A snapshot queued with `PatternScheduler::queue_playback_snapshot` that
  switches between a pattern and a song replaces the playing material at once
  instead of letting it finish to its next boundary. The player already
  refuses this switch with `RestartRequired`.
- Live edits that change a material's period no longer fault the player
  (#432): the replacement's origin is the first transport tick at or after
  its boundary, so origins stay on the clock's grid however many edits
  arrive. `@transport.Clock::grid` and `TickGrid::at_or_after` are new.
- `Clock::sample_at` uses the clock's tempo. `Clock` no longer implements
  `Eq` or `Debug` (#445).
- `DspValueError` gains `InvalidRampTime`, so a match over every variant
  needs one more case (#450).
- A score is admitted once (#420): `Player::cue` is the only admission.
  `Player::update` and `UpdateError` are replaced by `Cue::replace`, which
  raises `ReplaceError` (`RestartRequired`, `TooManyRetainedMaterials`,
  `Faulted`). The scheduler's `accept_playback` and `PlaybackAdmissionError`
  are replaced by `Playback::replace()`, which uses the material limit its
  `Playback` was made with and raises `ReplaceError` (`ArrangementChanged`,
  `MaterialLimit`).
- `harmony` takes and gives `@pitch.MidiNote` instead of `Int32` MIDI
  pitches (#425).
- The transport is the public package `dowdiness/moondsp/transport` (#417),
  replacing `scheduler/internal/transport`:
  - `@scheduler.Tempo` and `@player.Tempo` are removed; use
    `@transport.Tempo`. `Tempo::sample_at_start` and `Tempo::span_for_samples`
    are removed; use `Clock::at_start(tempo, rate)` with `sample_at` or
    `block_span`.
  - `tempo_out_of_range_message()` and the scheduler's and player's
    re-exports of `TempoOutOfRange` are removed; use
    `@transport.TempoOutOfRange::message`. `cli/check`'s
    `Refusal::OffTempo` carries the `TempoOutOfRange`.
  - `clock.set_tempo(tempo)` and `clock.reset()` update the clock in
    place (#439). Read `clock.position()` for the exact position.
    `clock.block_span(frames)` accepts an optional `tempo`.
  - A tempo change can no longer exceed the transport, so the scheduler's
    `TempoError` and `PlaybackAdmissionError::Transport`, and the player's
    `TempoError` and `UpdateError::TransportRange` are removed:
    `PatternScheduler::set_tempo` and `Player::set_tempo` raise `FitError`,
    and `Playback::retime` cannot fail.

- Third End state audit gaps (#349 step 19):
  - `ControlBatch(capacity)` and `VoiceControlBatch(pool~, capacity)` raise
    `ControlBatchError::NegativeCapacity` instead of aborting.
  - Edit batches report every failure with its edit's index:
    `GraphTopologyEditError` gains `InvalidNodeId` and `InvalidParamValue`,
    raised as `GraphDocumentError::Topology(index, reason)`. The root facade
    re-exports `GraphTopologyEditError` and `ControlBatchError`.
  - `AnalyzedGraph::param_target` is removed; `BoundTemplate::of` is the one
    target resolution. `InvalidFeedbackEdge` carries a
    `GraphTopologyInputSlot`; the unreachable `DuplicateFeedbackInput` is
    removed.
  - A graph compiled at block size 0 holds and renders no samples instead of
    being compiled for one.
  - `Biquad` and `StereoReverb` pass a non-finite sample through to the owner
    that counts it, and clear only their state; a biquad no longer disables
    itself until its next update.
    A finite sample that overflows only a biquad's state comes out as the
    non-finite state value. `SampleStore::register` leaves nothing pending
    when its beginning is refused.
  - `SampleStore::write` returns `SampleWriteError?` and
    `SampleStore::register` returns `SampleRegistrationError?`: non-finite
    samples and out-of-range offsets are refused instead of written as 0 or
    dropped. The browser export `sample_load_write` returns a code (0 written,
    1 nothing loading, 2 offset outside the waveform, 3 non-finite, 4 no
    store), and the sample loader reports a refused write as a failed load.
    `SampleRefused` gains `NotFinite`.
  - `last_sanitized_count` means the non-finite samples replaced anywhere in
    the output an owner hands out: `VoicePool` adds its voices' graphs,
    `PatternScheduler` (new `last_sanitized_count`) its pools and mix, and
    `Player` its scheduler.
  - The scheduler re-exports the transport's `TempoOutOfRange`; its message
    is `tempo_out_of_range_message()`, and `cli/check`'s `Refusal::OffTempo`
    has no payload.
  - New `VoicePool::check_note_on`, the one copy of `note_on`'s refusals.
    CLAP `note_on` checks first, so a refused note leaves the earlier note on
    its key sounding.
- Second End state audit gaps (#349 step 18):
  - `DspHotSwap::from_graph` raises `HotSwapError::NegativeCrossfade` instead
    of treating a negative crossfade as 0; `TopologyControllerError` gains
    `HotSwap(HotSwapError)`. Hot swaps, topology controllers and the player
    gain `last_sanitized_count`.
  - A delay whose line would hold more than 2^24 samples at the compile rate
    fails to compile with `InvalidParamValue` instead of aborting.
  - `Dsp::refused_entry` returns `Int32?` instead of `-1`.
  - The player's voice documents are built from `NoteVoice`/`SamplerVoice`
    fields that may be invalid: `Player(ctx, sounds)` raises
    `SetupError::InvalidInstrumentGraph(instrument, error)` or
    `InvalidSamplerGraph(error)` instead of aborting. `NoteVoice::template`
    and `Sounds.instrument` raise `GraphDocumentError`, which (with
    `GraphTopologyEditError`) now derives `Eq`.
  - The browser exit-deliverable setters write to the graph and report its
    refusal; they keep no ranges of their own.
- Preparation and queueing raise instead of returning `Result` (#349 step
  17): `DspHotSwap::queue_swap`, `DspTopologyController::queue_topology_edit(s)`,
  `@scheduler.max_query_window_for`, `PatternScheduler::set_tempo`,
  `check_fits` and `sample_at`, the `Playback` constructor,
  `Playback::with_tempo` and `retime`, and `Tempo::sample_at_start` and
  `span_for_samples`. `HotSwapQueueError`, `GraphTopologyQueueError`,
  `FitError`, `TempoError` and `PlaybackError`
  are `suberror`s. `GraphTopologyQueueError::RecompileRejected` and
  `VoicePoolError::CompileRejected` carry their `GraphCompileError`.
- One `Tempo`: `@scheduler.Tempo(bpm)` raises `TempoOutOfRange` outside
  0.001..1000 BPM and replaces `Tempo::from_bpm`; `@player` re-exports it and
  its own `Tempo` and `TempoOutOfRange` are removed.
- A sample player's number is a whole number from 0 (`@dsp.SampleNumber`) and
  its slice `begin` and `end` lie in 0..1 (`@dsp.SliceFraction`). Graphs and
  bound values outside those domains are refused; slices are no longer
  clamped. `SamplePlayer::tick` and `process` take the parsed types.
- `QFactor` refuses a q whose reciprocal is not finite, so biquad coefficients
  are always finite; a biquad no longer disables itself.
- `ControlBindingError::UnknownNode` and `InvalidParamForNode` carry the
  index of the binding.
- `VoiceSelection` replaces `apply_controls_to_voices`: preallocated for one
  pool, filled with `push(handle)` and applied with `apply(batch)`, it
  allocates nothing. `VoiceControlBatch(pool~, capacity)` is staged with
  `clear` and `push`. `apply_voice_controls` and `VoiceSelection::apply`
  refuse a batch that writes the template's `Gate` slot.
- The unused `@dsp` `ChannelSpec`, `Mono` and `Stereo` types are removed;
  `Channels` is the channel count.
- The browser's stereo feedback proof refuses a loop gain outside 0..0.95
  instead of clamping it; the page's loop gain slider stops at 95.
- Pattern periods are exact and never wrap, and a pattern plays as a loop
  only when it repeats within `MAX_PERIOD` (1024) cycles, the same bound as
  control buses (#380). Previously `Rational::lcm` overflowed silently and gave
  a wrong entry period. A positive period is now a `@pattern.Period`;
  `Rational::lcm` returns `Rational?`, `Pat::entry_period()` and
  `ControlTrace::period()` return `Period?`, and `PatternDoc::continuous`
  takes `period? : Period?`. `Score::pattern` and `PlaybackSnapshot::pattern`
  take a `LoopingPattern`, made by `TrackedPatternSnapshot::looping()` or
  `UntrackedPatternSnapshot::looping()`, which return `None` for a pattern
  that does not repeat within the bound. Admission refuses a score that
  cannot loop with `OverLimit(EntryPeriod)` (`entry-period` in `moondsp
  check`).
- A Mini score is parsed and admitted once (#413). `Draft::check_playback_within(window)`
  and `PlaybackInput::playable_within(window)` return a `@mini.Playable`:
  material admitted for `window` (`AdmittedMaterial`: `Loop(LoopingPattern)`
  or `Song(...)`), its tempo and its song outline.
  `@player.Score::from_mini(playable)` builds a score and raises only
  `TempoOutOfRange`. Removed: `Player::compile`, `ScoreError`,
  `PlaybackInput::compile`, and the CLI refusal `Refusal::Invalid`.
  `PlaybackInput::lower()` returns `CompiledMaterial` directly;
  `CompiledPlayback` is removed (#421).
- `@render.render(cue, frames)` plays a `@player.Cue` instead of a player and
  a score. `Player::cue(score)` judges whether the player can play the score
  without changing it, raising `AdmissionError`; `Cue::start()` plays it from
  its beginning and returns the `Performance` (block size, `process` and the
  samples of each block), raising `StartError` only when the player has
  faulted. `Player::restart` and `RenderError::Admission` are removed; start
  a score with `player.cue(score).start()`.
- `ParamSmoother(initial, smoothing~)` takes a parsed `SmoothingTime` and
  cannot fail (#378). The `smoothing_ms~` and `sample_rate~` arguments are
  removed; the time is now in seconds.
- Player errors are operation-specific (#352). `cue` raises
  `AdmissionError`; `play` and `pause` raise
  `PlayError` (`NoSong`, `Faulted`); `set_tempo` raises `TempoError`
  (`Unfit(FitError)`, `TransportRange`). `AdmissionError` contains
  `Unfit(FitError)`, `TooManyMaterials` and `CompiledForShorterBlocks`; a
  faulted player is reported by the operation that needs it to run. Shared `FitError` contains only `RepeatShorterThanBlock` and
  `SongEndOutOfRange`; static admission cannot report live transport range errors.
  `PlayerError` is removed without an alias.
- `Player::process()` owns its pre-allocated stereo output and returns only
  `FaultReason?`. Read its block with `left_sample` / `right_sample` and
  `block_size`; callers no longer pass buffers, so `BufferSizeMismatch`
  cannot occur. `render` raises `RenderError` (`Admission(AdmissionError)`
  or `Faulted(FaultReason)`), not live-update or transport-command errors.
- `@scheduler.Playback(scheduler, snapshot, tempo, material_limit~)` parses
  a reusable `Playback` bound to that scheduler, whose `start()` cannot fail. Accepted player
  scores keep this value, including after tempo changes, so Play does not
  repeat admission or carry impossible admission errors. `PlaybackFitError`
  is replaced by `FitError`; scheduler `set_tempo` returns `TempoError`,
  separating static `Unfit(FitError)` from live transport errors.
- Accepted tempo belongs to `Playback`; `Score.tempo` and
  `Player::sample_at(score, position)` retain the authored tempo. Ended tempo
  changes fit the next accepted score, not the finished snapshot, while still
  retiming sounding notes atomically.

### Added

- Mini notation beat-aligned slicing (`.slice(n, index_pattern)`), cycle-synced loop playback (`.loopAt(cycles)`), and general dot-chained transforms inside `.every(n, ...)` and `.jux(...)` (#540):
  - Added right-structure control merging (`PatternDoc::merge_control_right` / `RetriggerControl`) with zero-growth scratch buffers, preserving rests, stacked sources, and left-hand LFO buses without time-squeezing.
  - Added `Control::LoopCycles` (`follows() == false`), scheduler cycle-to-sample conversion (`240 / bpm * sample_rate`), `NodeParam::LoopSamples` binding in `player/sounds.mbt`, and unified `loop_scale` rate calculation in `dsp::SamplePlayer::tick`.
  - Generalized `PatternDocNode::Every` and `Jux` to arbitrary 2-child `PatternDoc` branches with DAG sharing and uniform `BusSignal::Every` bus switching while preserving bounded query admission limits.
- Add ADR-0043 Phase 1 human-readable `Patch[K]` / `PatchBuilder[K]` / `Signal[K]`
  authoring API with `+`, `*`, `-` operator overloading, inline `.bind(...)` /
  `.bind_gate(...)` control bindings, flat zero-allocation `ControlStatus`,
  unified `PatchError`, `ControlBatch::{set, gate_on, gate_off}`, `Dsp::apply`,
  and `AudioBuffer` / `BufferView` indexing operators (`_[_]`, `_[_]=_`).
- `moondsp render --out mix.wav --normalize -1` sets the stereo WAV's
  sample peak without changing the report's original mix or layer statistics.
  When normalization is requested, a silent render fails before writing and
  leaves the destination unchanged.
  Exports without the option keep the default headroom (#517).
- `moondsp render --layers` reports levels for referenced `let` layers and
  warns when a layer is silent in an isolated part, even if another part
  plays at the same time (#517).
- Shared tempo-synced stereo delay (`.delay(send)` and `delay(left_beats, right_beats?, feedback?, damping?)`): `dsp.StereoDelay` (preallocated `FractionalDelayLine` ping-pong delay locked to BPM with damped cross-feedback and validated `#valtype` `StereoDelayConfig` / `Bpm` and total zero-allocation `configure` / `set_bpm`), `Control::Delay`, `VoiceParam::DelaySend`, `VoicePool::process_with_sends`, `PatternScheduler::render_block_with_sends`, top-level `delay(...);` declaration (`mini.DelayConfig`) wired through `Player`, and `.delay(send)` (0–1, with number/pattern/signal support) in Mini notation and syntax reference (#514).
- Mini notation now supports implicit newline overlay for top-level pattern
  lines (#219): newline-separated top-level pattern expressions stack
  automatically alongside optional `$:` prefixes, `+`, and `stack(...)`, while
  multiline method chains, multiline `+`, comments/blank lines, `let`/`bpm`
  declarations, multiline `song(...)` arrangements, and `Draft` line-2+ origin
  tracking (with line-level error recovery) continue to work seamlessly.
- `@dsp.BandLimitedOscillator` (PolyBLEP band-limited `Saw`, `Square`, and
  `Pulse` oscillators with zero-allocation `tick_*`/`process_*` methods) and
  validated `@dsp.PulseWidth` in `[0.01, 0.99]` (`PulseWidth::clamped`,
  `PulseWidth::center`, `Smoothable`) (#334, #484).
- `@dsp.FractionalDelayLine` (fixed-capacity circular buffer with linearly
  interpolated `read`, `write`, `tick`, `tick_with_delay`, `process`, and
  `process_modulated` for smooth delay modulation) and
  `@dsp.FractionalDelaySamples` (#332, #486).
- Multiple `@transport.Track` instances can share one `Clock` (#436, #476).
  Call `clock.begin_block(frames)` once, then open and drain each track.
  Read `track.playhead.index()`, `payload()` and `phase()` for its position
  at the end of the block, even during a rest (#460, #463).
- `ControlTrace::change_end`, `ControlTrace::tail_period`, and optional
  `duration?` on `PatternDoc::once`, sizing one-shot signal graph windows
  (`ramp`, `fadeIn`, `fadeOut`, and composed forms) to where change ends
  (#288, #485).
- Control-range warnings: `Control::documented_range`, `Draft::warnings`,
  `DraftState::warnings`, `Playable::warnings`, and `SourceWarning` warn in
  Mini, `moondsp check`, and browser authoring when literal control values fall
  outside their documented range (#389, #483).
- `ExpansionDetail` and `ExpansionMetric` (`Events`, `Work`, `Depth`,
  `Magnitude`) on `SourceLimit` expansion refusals, reported in Mini
  diagnostics and `moondsp check` (#374, #482).
- `Rational::checked_add`, `checked_sub`, `checked_mul`, `checked_div`,
  `checked_neg`, `TimeScale::checked_times`, `Placement::checked_to_local_time`,
  `Controls::checked_placed`, and `Event::checked_placed` for overflow-checked
  rational arithmetic (#407, #488).
- `@dsp.FrequencyRatio` derives `Eq`, `Compare` and `Debug` (#405).
- `@transport.Steps[T]` holds 1 to 65,536 steps (#441). Write
  `steps[i] = Some(hit)` or `steps[i] = None` during playback.
  Bind a fill once with `let fill = track.cue(other)`. Call `fill.play()`
  or `track.main.play()` to change patterns at the next block while
  keeping the clock phase.
- `@dsp.ParamRamp[T]` moves a `Smoothable` value in a straight line to a new
  target over a `@dsp.RampLength` of whole samples, lands on it exactly and
  then rests, costing one comparison per sample: `set_target`, `reset`,
  `current`, `target` and `tick`. `RampLength(seconds, sample_rate)` rounds
  up and raises `DspValueError::InvalidRampTime` for a negative time or more
  than 2,147,483,647 samples (#450).
- `@pitch.MidiNote`, `@dsp.midi_to_hz`, `@dsp.hz_to_midi` and
  `PhaseStep::of_midi(MidiNote, SampleRate)`; `MidiToHz` bindings convert
  through them (#425).
- `@transport.Sequencer[T]` plays one pattern on its own clock (#417).
  Call `sequencer.begin_block(frames)`, then read the hits and their sample
  offsets with `sequencer.track.next_onset()`. The
  [step-hits example](examples/step_hits/step_hits.mbt) uses the borrowed
  reader to drive one DSP voice.
- `@player.Score::kind` and `Score::bpm` read a score's kind and tempo;
  `Player::query_window` is the window a score must be admitted for.
- `@mini.Playable::outline` lists a Mini song's authored parts in declaration
  order, followed by generated fills, as `PartOutline`s (identity, part name,
  section name and span). A pattern has an empty outline (#408, #517).
- `DspNode::oscillator_from(frequency, waveform, phase="node")` modulates
  an oscillator's phase with another node's signal (#328).
- `moondsp check <file>` (`moon run cmd/main -- check <file>`) reports
  whether the live editor and a player accept a Mini score (#377).
- `moondsp render <file>` renders a score to 32-bit float WAV with the
  built-in sample bank, and reports peak, RMS, clipped samples, leading
  silence, brightness (spectral centroid) and notes per second for the whole
  render and each song section (#377).
- `SmoothingTime(seconds, sample_rate)` is a parsed one-pole time constant,
  in seconds like `StageLength` (#378). It raises `InvalidSmoothingTime`
  unless `seconds` is finite, at least 0, and short enough at the sample rate
  that the share a smoother keeps each sample, `exp(-1 / (seconds * rate))`,
  stays below 1.
- `FrequencyRatio::or_abort` and `SmoothingTime::or_abort` build values known
  to be valid, such as constants, without an error path (#378).
- `harmony` voices and leads chords (#330). `Chord::voicings` lists close or
  drop-2 voicings in a `PitchRange` with an optional bass and omitted tone;
  a bass or omission outside the chord, or drop-2 on fewer than three
  tones, raises `VoicingRequestError`, while a range too narrow for the chord
  returns no voicing. `Voicing::transition_to`
  plans `Keep`/`Move`/`Add`/`Remove` per voice, keeping common tones and
  pairing the rest with least semitone displacement across unequal voice
  counts; `Voicing::lead_to` picks the candidate a caller-supplied cost
  function ranks lowest. `examples/voice-leading-ab.mini` compares four
  strategies by ear.
- `@dsp.clip_sample`, `@dsp.envelope_gain_sample` and `@dsp.mixdown_sample`
  are the per-sample arithmetic of clip, envelope gain and stereo mixdown
  nodes, which compiled graphs and constant folding share.
- `harmony` names chords without strings: `PitchClass`, `ChordQuality`,
  `Chord` (a root and a quality, with no octave), `Key` with diatonic
  `triad` and `seventh` on degrees 1 to 7, and `Voicing`, strictly ascending
  MIDI pitches 0–127. `ChordQuality::voice(root)` and
  `Chord::root_position(octave)` raise `InvalidVoicing` outside that range.
  Mini chord notation uses its qualities as its only interval table (#329).
- `Song::map` turns each section's content into another type, keeping the
  layout; a section that several occurrences share is turned once.
- Offline rendering: `@render.render(player, score, frames)` plays a score
  from its beginning on a `Player` and returns exactly `frames` of its
  interleaved stereo samples, for `@wav.encode` or any other consumer.
  `@render.Frames(count)` is parsed once and raises `FramesOutOfRange`
  outside what one array holds. `examples/render-to-file` writes a score to a WAV file
  on the native target. Based on #287 by e780671166-netizen.
- Offline renders play the built-in sample bank.
  `@sounds.load_bank(store, rate, recordings)` loads `ping` and `burst`, now
  generated in MoonBit, and a `@sounds.Recording` for each of
  `@sounds.recorded()`.
  `examples/render-to-file` decodes the bank's FLAC files and renders at
  their 48 kHz.
- `Score::end` gives the cycle a song that does not repeat ends at,
  `Player::sample_at` the sample the player reaches a score's cycle at, and
  `Player::block_size` the length of the buffers `process` takes.
- `@sounds.standard()` gives the drums, instruments and sampler the browser
  plays, for any other player. The browser host's
  `init_scheduler_graph_with_sounds` now takes that `@player.Sounds` instead
  of separate `drum~`, `instrument~` and `sampler~` arguments.
- `SampleRate` and `PhaseStep` are parsed values. `SampleRate(hz)` is finite
  and at least 1 Hz; `PhaseStep(freq_hz, sample_rate)` is a phase step per
  sample, folded into [-0.5, 0.5) turns, so a frequency above Nyquist becomes
  the alias it plays. Both raise `DspValueError` on bad input, where the value
  enters.
- `PhaseStep::scale(FrequencyRatio)` gives the step of an oscillator locked to
  a ratio of another, such as a phase modulation operator, and always
  succeeds: one smoothed step can drive every operator. `FrequencyRatio(value)`
  is finite and raises `DspValueError` otherwise.
- `PhaseStep::or_zero(freq_hz, sample_rate)` builds a phase step without
  raising, so without allocating on wasm-gc.
- `Oscillator::tick` and `Oscillator::tick_waveform` take an optional
  `phase_offset_turns` for phase modulation by any signal, on every waveform.
  The sample is read that many turns away from the oscillator's phase; the
  offset never accumulates in the phase.
- `DspContext::shorter_blocks` gives the context at every block size up to its
  own, for hosts that render shorter blocks.
- The built-in sample bank holds nine recordings from the Versilian Community
  Sample Library (CC0), named after their instrument and measured root:
  `piano_c2`, `piano_c4`, `piano_c6`, `upright_a4`, `mbira_e3`, `mbira_b4`,
  `mbira_fs5`, `kalimba_cs5`, and `kalimba_g5`. They play through `s("…")` at
  their root and through `note("…").s("…")` at each note. The browser
  downloads them as 48 kHz mono FLAC (1.19 MB) when audio starts, and the
  status line names samples still loading and any that failed. The sample
  status gains `failed`, which names recordings the page could not fetch or
  decode.
- `ramp` is a signal that rises from 0 to 1 once and then keeps 1.
  `.fadeIn(n)` fades a pattern up from silence over n cycles, and
  `.fadeOut(n)` fades it to silence and keeps it silent. In a song all three
  start at the section's start, so a fade-out stays silent through the
  release after the section ends; a periodic signal such as `isaw` jumps back
  to its start value there. Outside a song they start where the pattern
  enters: adding `.fadeOut(4)` by a live edit fades over the four cycles
  after the edit takes effect, while the rhythm and the cycle count go on.
  Resubmitting the same text keeps a running fade where it is.
- `.s("bass pad")` chooses the instrument of notes and chords per step
  (ADR-0022): `triangle` (the default), `bass`, `pad`, `pluck`, and
  `sawtooth`, each with its own voice pool in the browser. A note takes the
  instrument at its onset. `.s` on a pattern that plays drums is a mistake at
  its argument, and `s("…")` accepts drum names only.
  `PatternDoc::merge_values` gives each event the value another document has
  at its onset, and the browser host takes its sounds with
  `init_scheduler_graph_with_sounds(drum~, instrument~)`.
- `player` is a platform-free player of one score (ADR-0029, ADR-0030):
  `Player::compile` turns Mini input into a `Score`, and `Score::pattern`
  and `Score::song` build one from content with no source text. `Player` accepts scores with `update` and `restart`, plays,
  pauses and ends them, and `process(left, right)` renders each block into
  the caller's buffers, so offline rendering can drive the same performance
  as the browser. The browser host is its adapter; the browser ABI is
  unchanged.
- Dropped notes are reported. `PatternScheduler::rejected_note_count()`
  counts notes refused at dispatch because an onset value lies outside its
  domain, since the transport last reset; `Player::rejected_notes()` gives
  that count during this Play or Pause and 0 otherwise. The browser exports
  `player_rejected_count`, the worklet snapshot carries `rejectedCount`, and
  the live editor's status says how many notes were dropped.

### Changed
- **Compile-time channel safety with `StereoSignal[K]` and `Patch::build_stereo` (Phase 2, part 4; #555):**
  - Split stereo signals out of `Signal[K]` into a dedicated `StereoSignal[K]` type: `Signal::pan` now returns `StereoSignal[K]` and `Signal::stereo_mixdown` is replaced by `StereoSignal::mixdown() -> Signal[K]`.
  - Exposed only channel-preserving processors on `StereoSignal[K]` (`gain`, `Neg`, `biquad`/`lowpass`/`highpass`/`bandpass`, `delay`, `clip`, `named`, `bind`), preventing mono-only operations on stereo signals and stereo mixdowns on mono signals at compile time.
  - Added `Patch::build_stereo((PatchBuilder[K]) -> StereoSignal[K]) -> Patch[K]` alongside `Patch::build` (which now guarantees mono output), and re-exported `StereoSignal` from the root `dowdiness/moondsp` facade.
  - Migrated `clap_engine`, `browser/browser_exit_deliverable.mbt`, `browser_test/main.mbt`, and stereo graph benchmarks to `Patch::build` / `Patch::build_stereo`.

- Calibrated default loudness across built-in drums, synths, and samples (#537): normalized VCSL recordings (`web/live/public/samples/vcsl/*.flac` and `cli/bank/bank.mbt`) with pure linear gain to `-16 dBFS` active 0.5 s RMS (capped at `-1 dBFS` peak) while keeping `sampler_voice().amount` at `0.8` (`<= 1.0`), calibrated `burst` (`0.5` -> `0.85`), and tuned drum/synth templates (`cp` `0.7` -> `3.2`, `hh` `0.6` -> `0.8`, `oh` `0.45` -> `0.5`, `pluck` `0.3` -> `0.42`, `sawtooth` `0.3` -> `0.34`, `pad` `0.22` -> `0.26`).

- Tightened `MergeValues` and control-bus cost estimation plus exact
  arrangement-sweep admission so dense multi-layer songs (e.g., 10-layer
  arrangements) admit accurately without false expansion refusals (#383, #487).
- Unified note-name and chord-root pitch parsing through shared
  `parse_spelled_pitch` across `pattern`, accepting `C-1` (MIDI 0) through `G9`
  (MIDI 127) and rejecting out-of-range spellings consistently (#360, #475).
- Trimmed hot-path overhead across `dsp`, `pattern`, `player`, and `transport`
  without API changes (#461).
- **Breaking:** documents hold named nodes, and positions exist only inside
  analysis and compile (#349 step 16).
  - Edits insert, replace and delete by name; a delete rewires only the
    readers of the deleted node. An input that names no entry is
    `GraphDocumentError::UnknownInput(node, input)`, naming the reading node
    (was `MissingNodeId(input)`).
  - The same named nodes fold, bind and compile alike whatever order they
    were declared or edited in. Before, a constant feeding a `mul` or `mix`
    of constants was folded away only when declared before its reader, so a
    binding on it was accepted or refused depending on declaration order.
    When a graph has several compile errors, the one reported no longer
    depends on declaration order.
  - A topology controller sets written control values on the right nodes
    after an edit that changes declaration order; they could land on
    another node.
  - `GraphBuilder`s are values: combining builders never changes them, so a
    builder's document no longer gains the nodes of later expressions.
    `replay(document, root~)` evaluates the entry named `root`.
  - `Dsp`, `DspHotSwap` and `DspTopologyController` give their output as
    read-only `BufferView`s from `left()` and `right()`.

- **Breaking:** values outside their range are refused, never clamped
  (#349 step 14).
  - `PatternScheduler(tempo~ : Tempo, ctx~, pools~ : VoicePools,
    route~ : (Sound) -> PoolId)`: `VoicePools::add` names each pool with a
    `PoolId`, and `VoiceControlBatch(pool~ : PoolId, ...)` addresses one. A
    note routed to a pool the scheduler does not play is dropped and counted
    in `rejected_note_count()`; a retune naming one selects no voice.
  - `Player::set_gain` returns `Bool`: a gain outside 0..1 or not finite is
    refused and the gain kept. The browser's `set_scheduler_gain` returns it,
    and the scheduler worklet reports a refused gain instead of clamping.
  - The CLAP engine's setters return `Bool` and keep their value when the
    host sends one outside its declared range (cutoff also at or above
    Nyquist); a note-on velocity outside 0..1 starts nothing and leaves the
    held note on that key; `process` with a frame count outside
    1..max block renders nothing and returns 0.
  - Pan positions lie in -1..1: `PanPosition` parses one, the pan gain
    functions take it, a graph pan outside the range fails analysis or a
    write, and a voice pool refuses a template whose `voice.pan` cell range
    leaves it (`VoicePoolError::InvalidVoiceCellRange`).
  - `StereoReverb` raises for a decay outside 0.2–20 s or damping outside
    0–0.95. `PhaseStep::or_zero` is `PhaseStep::or_abort`.
  - The stateless `Gain`, `Clip` and `Pan` processors are removed; graphs
    compute those nodes themselves.
  - A sample player whose rate stops being finite falls silent instead of
    holding its last sample.

- **Breaking:** one graph type per role for every output channel count
  (#349 step 10). `StereoDsp`, `StereoDspHotSwap` and
  `StereoDspTopologyController` are removed; `Dsp`, `DspHotSwap` and
  `DspTopologyController` carry `channels()`, and their `process(context,
  outputs)` takes one buffer per channel, built once by the caller.
  `Dsp::compile` and `DspTopologyController::from_document` take
  `channels?`, and raise `WrongChannels` when the output has another count;
  voices and graph engines compile with `channels=Mono`. `queue_swap`
  refuses a graph with another count with `ChannelMismatch(active,
  replacement)`. Every `Dsp` method, `restart`, `cell`, `addressed_by` and
  `is_voice_finished` included, works for stereo graphs. A topology
  controller no longer writes its document: accepted control values carry
  into the document its next edit starts from, as before.

- **Breaking:** the graph vocabulary types are defined once (#349 step 11).
  `DspNodeKind`, `Channels`, `GraphParam`, `GraphTopologyInputSlot`,
  `GraphCompileError` and `HotSwapQueueError` live in `graph/vocab` and are
  re-exported by `dowdiness/moondsp/graph` and `dowdiness/moondsp`; names,
  constructors and patterns are unchanged, and generated interfaces now show
  them as `@vocab.*`. `Channels::width()` is public. `graph/vocab` is an
  implementation package: the architecture boundary check rejects importing
  it outside `graph/`. The `NodeFoldable`, `NodeStateful` and `NodeEditable`
  traits and `DspNode::is_foldable`, `fold_value`, `is_stateful`,
  `can_insert_after` and `can_delete` are removed.

- **Breaking:** a graph owns its output (#349 step 11). `Dsp`, `DspHotSwap`
  and `DspTopologyController` take `process(context)` and give the block
  through `left()` and `right()`, channel 0 and channel 1; a mono output's
  `right()` is its `left()`. A block renders the context's block size, then
  zeros up to the compiled capacity; the shortest caller buffer no longer
  bounds it, and the abort on a wrong buffer count is gone. A hot swap's
  buffers stay the same across swaps. Read the buffers after `process`; the
  next one overwrites them. `is_voice_finished` judges the output after
  non-finite samples are replaced, so an idle voice whose output was only
  non-finite is finished. Voices, graph engines and the browser graph slots
  read the graph's buffers instead of allocating their own.

- A compiled graph runs each node's arithmetic from one definition, whether
  or not it has feedback (#349 step 15); feedback graphs run only the nodes
  inside their cycles sample by sample. Every node advances exactly the
  samples it processed, so an output shorter than the block no longer moves
  oscillators, envelopes, filters and delays past what was heard.

- **Breaking:** non-finite samples are replaced with 0 only where an owner
  hands its output to its caller (#349 step 13): a compiled graph, a hot
  swap's crossfade, a voice pool, a pattern scheduler, a graph engine and a
  `Player`. `AudioBuffer`, `AudioBuffer::filled`, `fill` and `set` store
  values as given, so every processing path of a graph computes the same
  output; a voice pool's `last_sanitized_count` includes its send.

- **Breaking:** a graph no longer exposes its targets for other packages to
  drive, and `Dsp` has one control surface (#349 step 12). `Dsp::accepts`,
  `Dsp::assign`, `Dsp::targets`, `Dsp::values_by`,
  `ControlBindingMap::key_at` and `ControlBindingMap::target_at` are removed;
  `Dsp` keeps `slot`, `write`, `set`, `set_all`, `check_all` and
  `last_rejection`, and gains `restart(batch)` and `addressed_by(template)`.
  The gate is a key: `Control` gains `Gate` and `Velocity`, and templates
  bind their envelopes' gates under `Gate` instead of `Note`.
  `VoicePoolError` gains `GateKeyNotGate(target)`. The voice frame moves to
  cells: `ControlTarget::Voice`, `ControlBinding::voice`, `BoundTarget::Voice`
  and `DuplicateVoiceBinding` give way to `ControlTarget::Cell(name~, least~,
  greatest~, initial~)`, `ControlBinding::cell`, `BoundTarget::Cell`,
  `DuplicateCellBinding` and `InvalidCellRange`; `BoundTemplate::cell(name)`
  resolves a `CellRef`, and `Dsp::cell` reads one.
  `GraphControlError::InvalidVoiceValue` and
  `GraphRejection::InvalidVoiceValue` become `InvalidCellValue`. `VoiceParam`
  moves to `voice`, where `VoiceParam::binding(key)` binds a key to its cell;
  `voice_frame_bindings()` uses it, and the CLAP engine binds its note
  velocity to the frame gain under `Velocity`. `VoicePool::set_voice_pan`,
  `set_voice_gain`, `set_voice_send`, `VoiceControlError::InvalidFrameValue`
  and `VoiceRejection::InvalidFrameValue` are removed: frame writes are keyed
  writes to cells. `note_gate` and `GateSeconds` are removed, and
  `note_on(controls, start : NoteStart)` writes the new voice's handle and
  its `NoteGate` to a caller-made `NoteStart`; `VoiceControlError` and
  `VoiceRejection` gain `InvalidHeldValue`. Every `GraphRejection` but
  `BatchCapacityExceeded` carries `entry~ : Int32?`, which
  `Dsp::refused_entry()` also reads; the browser graph host names the
  refused node from it.
  These supersede the `Ref[VoiceHandle]` note start, the any-key gates,
  `InvalidVoiceValue`, `InvalidFrameValue` and `set_voice_*` that entries
  below describe.
- **Breaking:** `BoundVoicePool` is renamed `VoicePool`.
- **Breaking:** `NoteGate` is field-less (`EventEnd`, `AfterSeconds`).
- **Breaking:** the scheduler's active-voice effects follow the audio-thread
  convention: `apply_pattern_voice_effect`, `apply_song_voice_effect`,
  `queue_pattern_snapshot_effect` and `queue_song_snapshot_effect` (formerly
  `*_result`) take a caller-owned `ActiveVoiceEffectOutcome()`, write its
  counts in place, and return `VoiceControlError?`.
- The browser graph host compiles each mount from a `BoundTemplate[Int]` and
  controls it as a `Dsp[Int]`. Its JavaScript ABI is unchanged.

- **Breaking:** `Adsr::gate_on` starts the attack from the envelope's current
  level instead of from 0, so a retrigger while a note still sounds rises
  without a click; a zero-length attack still reaches 1 at once, and `reset`
  still returns to silence. A graph `Adsr` gated on while it sounds now does
  the same; a new voice is reset before its gate and still starts from
  silence. `Adsr::tick()` no longer takes a `DspContext`, which it ignored.
  A compiled graph's filters parse their cutoff and Q when they are set
  instead of every block (#347).
- **Breaking:** the scheduler worklet makes its player only over a sample
  store and at its rate: `init_scheduler_graph(block_size)` takes no sample
  rate and is refused before `init_sample_store`, and `init_sample_store`
  returns `Bool`, refuses a second store instead of ignoring it, and reports
  why it refused through the playback error (#366).
- **Breaking:** the worklet export `init_sample_store` takes the context's
  sample rate and loads the bank's `ping` and `burst` itself, so
  `web/sample-bank.js` sends only the recordings.
- **Breaking:** a chord name whose pitches leave MIDI 0–127, such as `G09` or
  `Cm7b59`, is now a parse error, as an explicit set such as `{128}` already
  was (#329).
- **Breaking:** a rejected control allocates nothing (#365). The audio-thread
  controls return field-less codes: `write`, `set`, `set_all` and
  `check_all` on graphs, hot swaps and topology controllers, and
  `MountedGraph::set_all`, return `GraphControlError?` (`UnknownKey`,
  `UnknownSlot`, `InvalidParamValue`, `InvalidGateValue`,
  `InvalidVoiceValue`, `BatchCapacityExceeded`), no longer generic; voice
  `note_on`, `note_off`, `kill`, `set_voice_*`, `apply_voice_control(s)` and
  `apply_controls_to_voices` return `VoiceControlError?`
  (`InvalidVoiceHandle`, `Graph`, `InvalidFrameValue`). The owner records
  the details in place, and `last_rejection()` reads them off the audio
  thread: `GraphRejection[K]` carries the key, node, param and value
  `GraphControlError` used to, and `BoundVoicePool::last_rejection` gives a
  `VoiceRejection` (`InvalidVoiceHandle(handle)`, `Graph(GraphRejection)` or
  `InvalidFrameValue(param, value)`); `apply_controls_to_voices` records in
  the pool of the voice that refused. `MountedGraph::last_rejection` reads
  the mounted graph's. Browser control errors still carry the details.

- **Breaking:** voices take their gates from their template, and reject
  out-of-range values (#349). A note opens every gate target its
  `BoundTemplate` binds, whatever the key, and its release closes them; value
  writes skip gate targets, and `Dsp::gate_envelopes` is removed. A pool or
  `set_template` rejects a template with an envelope the output reaches that
  no gate binding names (`VoicePoolError::UngatedEnvelope(node)`, replacing
  `OrphanAdsr`); an envelope optimization removed needs no gate. Both compile
  every slot's graph, so starting a note never compiles.
  `note_on(controls, handle : Ref[VoiceHandle])` returns
  `VoiceControlError?`: `None` writes the new voice's handle to `handle`, and a
  note whose onset value puts a target outside its domain is rejected whole,
  claiming nothing, with the first refusal in binding order
  (`Graph(InvalidParamValue(...))`, or the new
  `GraphControlError::InvalidVoiceValue(key, VoiceParam, value)` for a
  voice-frame target). Out-of-range values are rejected everywhere instead of
  taken to the nearest one: `note("60").lpf(30000)` at 48 kHz now plays
  nothing, `note_gate` returns `None` for a hold or attack outside its domain,
  a batch with an out-of-range voice-frame value is rejected, and a follower
  read some target refuses leaves its targets at their last value.
  `ParamDomain::project`, `VoiceParam::project` (now `VoiceParam::admits`) and
  `Control::project` are removed. `VoiceHandle` is one packed value read with
  `slot()` and `generation()`, so writing one allocates nothing;
  `packed_slot` and `packed_generation` are removed. `kill_result` and the
  `set_voice_*_result` mutators become `kill`, `set_voice_pan`,
  `set_voice_gain` and `set_voice_send` returning `VoiceControlError?`, which
  refuse a voice-frame value outside its range (`InvalidFrameValue`).
  `param_target`, `note_on_params4_id`, `VoiceParamTarget`, `follower`,
  `follow`, `VoiceFollower` and `FollowError` are removed: a note follows the
  readers its `ControlSource` gives, and `followed_key` orders followed keys
  as the template binds them. `Dsp::rekey` becomes `Dsp::values_by`, a view
  whose slots set no gate; `Dsp::write_param` and `Dsp::write_gate` give way
  to `Dsp::accepts(BoundTarget, value)` and `Dsp::assign(BoundTarget, value)`,
  and `ControlBindingMap::key_at`/`target_at` read bindings in order without
  allocating; the binding order is stored as references into the one table.
  `AnalyzedGraph::orphan_adsr_count` is removed. `NoteTemplate` is
  `{ template, voices }` with the pitch and gate bindings in the template,
  `Sounds.drum` gives a `BoundTemplate[Control]` with its gate bindings, and
  `voice_frame_bindings()` is public; `SetupError::InvalidInstrumentBindings`
  is removed. The CLAP engine is a bound instrument started with `note_on`
  through a control source over its parameter buses; a note's velocity is now
  its voice-frame gain and the voice-gain bus sets the envelope gain, which
  changes its output only by floating-point rounding. `ControlSource` is
  re-exported from the root package.
- **Breaking:** controls resolve once to slots and batches are staged
  (#349). `BoundTemplate::slot(key)` and `slot(key)` on every graph owner
  (graphs, hot swaps, topology controllers, `BoundVoicePool`) give a
  `ControlSlot`, `None` for an unbound key; `write(slot, value)` writes it
  without looking up a key, and `set(key, value)` resolves and writes.
  `ControlBatch[K]` replaces `Array[(K, Double)]` wherever a batch is set:
  make it once with `ControlBatch(capacity)`, then `clear()` and
  `push(slot, value)` without allocating; a push past the capacity makes the
  next `set_all` report `BatchCapacityExceeded`. `set_all` and `check_all` on
  every graph owner, `MountedGraph::set_all`, `apply_voice_controls` and
  `apply_controls_to_voices` take one, and `VoiceControlBatch` takes
  `(ControlSlot, Double)` pairs. `GraphControlError` gains `UnknownSlot` and
  `BatchCapacityExceeded`. A hot swap and a topology controller keep the
  slots of the graph they were made from: a key a replacement does not bind
  reports `UnknownKey`. A voice still playing an earlier template reads the
  pool's slots through its own template's targets. Construction raises:
  `Dsp::compile` and `StereoDsp::compile` raise `GraphCompileError`
  (`compile_result` is removed), `BoundTemplate::of` raises
  `ControlBindingError`, which is no longer generic and names the offending
  binding by its index in the bindings, and
  `DspTopologyController::from_document` and
  `StereoDspTopologyController::from_document` raise
  `TopologyControllerError` (`Bindings` or `Compile`).
  `BoundVoicePool::set_template` raises `VoicePoolError`.
  `GraphTopologyQueueError` is no longer generic, and `queue_swap` requires
  `K : Eq`. The compiled and compiled-stereo browser proof
  graphs stage one batch per block again, so a rejected value changes none of
  the block's controls; the browser ABI is unchanged.
- **Breaking:** graphs address controls by key (#349). Every owner of a
  running graph holds its `BoundTemplate`: `Dsp::compile(template, context)`
  and `compile_result` take a `BoundTemplate[K]` and give a `Dsp[K]`
  (likewise `StereoDsp[K]`); a graph without controls compiles from
  `BoundTemplate::of(graph, [])`. `set(key, value)` writes every target of a
  key, a graph parameter taking `unit.convert(value) * scale` and a gate
  opening at 1 and closing at 0; `set_all(controls)` checks a whole batch
  before applying it in order, and `Dsp::check_all` checks without applying.
  A rejected control changes nothing; each of them returns
  `GraphControlError[K]?`, `None` when applied, so a successful write
  allocates nothing. The error is
  `UnknownKey`, `InvalidParamValue(key, node, param, value)` or
  `InvalidGateValue`. `ControlBinding::gate(key~, node~)` binds a key to an
  envelope's gate; `BoundTemplate::of` rejects a gate on a node that is not
  an `Adsr` (`InvalidGateNode`) and a key bound twice to one gate
  (`DuplicateGateBinding`). Hot swaps are `DspHotSwap[K]` and
  `StereoDspHotSwap[K]`, and their controls reach the active and any pending
  graph. `DspTopologyController::from_document(document, bindings, context)`
  validates its bindings again against every edited document and rejects a
  batch they no longer fit with `GraphTopologyQueueError::InvalidBindings`.
  A voice graph gains `write_gate(GateTarget, open)` and
  `gate_envelopes(open)`. `GraphEngine[K]::mount` takes a `BoundTemplate[K]`
  and `MountedGraph::set_all` replaces `apply_controls`. Voice controls are
  keyed too: `apply_voice_control(handle, key, value)`,
  `apply_voice_controls` and `apply_controls_to_voices` take
  `(Control, Double)` pairs and return `VoiceControlError?`, as does
  `BoundVoicePool::note_off(handle)`. Removed, without replacement names: `GraphControl`,
  `GraphControlKind`, the `GraphControllable` trait, node-addressed
  `gate_on`/`gate_off`/`set_param`/`apply_control`/`apply_controls`/
  `validate_controls` on graphs, hot swaps, controllers and mounted graphs,
  `Dsp::start_note`, `Dsp::apply_controls_to_all`, every `_bool` twin,
  `ControlBindingMap::resolve_controls`, `BoundVoicePool::note_on_graph_controls`,
  `GraphEngineError::ControlRejected`, `node_accepts_param`, and the public
  `VoicePool`. The browser ABI is unchanged.
- **Breaking:** topology edits address entries by name only.
  `GraphTopologyEdit` is `Insert(name, node)`, `Replace(name, node)` and
  `Delete(name)`: a node is wired by its own inputs, and a deleted entry's
  readers read its first input instead. Splicing a node into an edge is an
  `Insert` plus a `Replace` of the consumer; rewiring is a `Replace`. The
  constructor functions (`replace_node`, `rewire_input`, `insert_node`,
  `delete_node`, `insert_chain`, `delete_chain`) are removed.
  `GraphTopologyEditError` is `UnknownNode`, `DuplicateNode`, `RetiredNode`,
  `UnknownInput` and `DeletedNodeHasNoInput`, and
  `GraphDocumentError::RetiredNodeId` is gone (an edit reports
  `Topology(index, RetiredNode(name))`). A topology controller holds one
  document, writes accepted `set_param` values into it, and compiles it
  through `AnalyzedGraph::analyze`, so a node nothing reads is optimized away
  instead of rejecting the graph; a control naming such a node reports
  `OrphanNode`, as on `Dsp`.
- **Breaking:** a document holds only parameter values in their domains.
  `GraphDocument::of` and `GraphDocument::edit` raise
  `GraphDocumentError::InvalidParamValue(node, param, value)` for a value
  outside its domain at every sample rate, and so do `GraphBuilder::document`
  and `GraphBuilder::analyze`; compile rejects only a biquad
  cutoff not below the compile rate's Nyquist frequency, and
  `GraphCompileError::InvalidDelayTime` is removed. `@dsp` primitives take
  parsed parameters instead of clamping: `Adsr` and `Adsr::set_parameters`
  take `StageLength(seconds, sample_rate)`, a stage time in seconds, finite
  and at least 0, held as samples, and `SustainLevel`,
  `DelayLine(DelaySamples(samples, capacity~), feedback~ : FeedbackAmount)`
  replaces
  `DelayLine(max_delay_samples, delay_samples~, feedback~)`,
  `set_delay_samples` and `set_feedback` take `DelaySamples` and
  `FeedbackAmount`, and `Biquad::update(mode, CutoffFrequency(hz,
  sample_rate), QFactor(q))` no longer takes a context or returns whether
  the parameters were valid. Each type raises `DspValueError` on bad input,
  `or_abort` builds one from a value known to be valid without raising, and
  `is_stage_time`, `is_sustain_level`, `is_feedback_amount` and
  `is_cutoff_frequency` state each domain. A compiled graph's filters use the
  compile rate. An envelope stage too long to count in samples now never ends
  instead of ending at once.
- **Breaking:** `DspNode` keeps only its own kind's inputs and parameters.
  Its positional accessors (`input0`, `input1`, `value0` to `value4`,
  `waveform`, `filter_mode`, `max_delay`, `delay_time`, `seed`) are removed;
  `DspNode::inputs()` gives the names of its inputs in input order, and nodes
  compare with `==`.
- **Breaking:** graph parameters are named by what they set. `GraphParam`
  (`Value`, `Frequency`, `Amount`, `Position`, `Threshold`, `Cutoff`, `Q`,
  `Feedback`, `DelayTime`, `Attack`, `Decay`, `Sustain`, `Release`, `Number`,
  `Pitch`, `Speed`, `Begin`, `End`) replaces the positional `GraphParamSlot`;
  each node kind accepts only its own parameters. Every `slot` argument,
  label and accessor is now `param` (`GraphControl::param`,
  `ParamTarget::param`, `ControlTarget::Graph(param~, ..)`,
  `NoteTemplate.pitch_param`, `node_accepts_param`), and
  `InvalidSlotForNode` is `InvalidParamForNode`.
- **Breaking:** control bindings are values bound to a graph in one step.
  `ControlBindingBuilder` is removed: write each binding with
  `ControlBinding::graph(key~, node~, param~, unit?, scale?)` or
  `ControlBinding::voice(key~, param~)`, and validate them with
  `BoundTemplate::of(graph, bindings)`, which returns the same
  `ControlBindingError`s `build` did. A `BoundTemplate` gives its `graph()`
  and its `bindings()`, the only way to get a `ControlBindingMap`.
  `BoundVoicePool(template, context, max_voices?)` and
  `BoundVoicePool::set_template(template)` take a `BoundTemplate` instead of a
  graph and a builder, and reject a graph with `VoicePoolError`;
  `BoundVoicePoolError` is removed. A player's `SetupError` carries that
  `VoicePoolError`, and reports an instrument template whose bindings are
  invalid as `InvalidInstrumentBindings(instrument, error)`. The CLAP engine's
  `PoolInitFailed` carries a `VoicePoolError`.
- **Breaking:** a worklet `player-receipt` names its result as one `outcome`,
  `accepted`, `rejected`, or `restart-required`, instead of the `accepted` and
  `restartRequired` booleans. Only refusals carry `message`. The live editor
  shows a restart-required refusal as "Restart to apply changes", not as an
  error in the code (#321).
- `parse`, `parse_doc`, `parse_song` and `methods_after` refuse calls,
  brackets and method chains nested deeper than 32, as playback sources
  already did, instead of recursing without bound.
- **Breaking:** `PlaybackInput::compile` requires `query_window~` and always
  admits the source for it. `PlaybackInput::lower()` lowers without admission,
  for callers that inspect the material instead of playing it.
- Playback admission reads the query cost each pattern document carries
  (ADR-0039) instead of estimating the source syntax. Nested and flat
  spellings of the same events now get about the same bound: a 4-bar
  arpeggio written as `[4 notes]*4` groups was estimated at about 16 times
  the same notes written flat, and a 7-part song was refused as too large to
  play. The work limit is 3,500 counted units per block, measured in a
  Chromium AudioWorklet; `note("60*1000 ~")` is now accepted. Each notation
  modifier counts as one nesting level, a Euclidean rhythm over 128 steps is
  a notation error before any player is known, query chains deeper than 64
  calls are refused, and `SourceLimit::SyntaxNodes` is gone.
- **Breaking:** a signal's channel count is inferred. `stereo_gain`,
  `stereo_clip`, `stereo_biquad`, `stereo_delay` and `stereo_output` are
  removed in favour of `gain`, `clip`, `biquad`, `delay` and `output`, with the
  tagless `StereoFilterSym`/`StereoDelaySym`, `NodeSpanning`, `signal_shape`
  and `@dsp.mono_shape`/`stereo_shape`. `GraphCompileError::WrongChannels`
  replaces `WrongOutputKind` and `InvalidTerminalShape`.
- **Breaking:** graph times are authored in seconds, and compile converts them
  to samples at the compile rate, so a template plays the same at every sample
  rate. `DspNode::adsr(attack~, decay~, sustain~, release~)` and the tagless
  `adsr` take seconds; `DspNode::delay` and `stereo_delay` take
  `max_delay~`/`delay~` in seconds, and `GraphParamSlot::DelaySamples` is
  `DelayTime`, in seconds.
  `GraphCompileError::InvalidDelaySamples` is removed, and a delay
  must have a positive maximum. `ControlUnit::SecondsToMs` is removed: score
  times bind `Linear`. `@dsp.Adsr` takes `StageLength`s, parsed from seconds at a sample rate. The
  `NoteVoice`/`SamplerVoice` fields are `attack`/`decay`/`release` in seconds.
- **Breaking (browser):** `adsr({ attack, decay, sustain, release })` takes
  seconds instead of `attackMs`, `decayMs` and `releaseMs`.
- **Breaking:** graph nodes are identified by name everywhere outside
  analysis and compile. `GraphDocument::of([(name, DspNode)])` is the
  authoring exchange type and checks names and references once;
  `AnalyzedGraph::analyze` takes a `GraphDocument`. `DspNode` inputs,
  `GraphControl`, `gate_on`/`gate_off`/`set_param`, `ControlBindingBuilder::bind`
  (`node=`), `GraphTopologyEdit`, `AnalyzedGraph::param_target` and every
  graph error name nodes instead of giving positions.
  `DspTopologyController::from_document` replaces `from_nodes`, and
  `GraphDocument::edit` applies a batch of named edits. A topology edit now
  carries every surviving node's state over by name, including after a
  delete, which used to restart every node. Removed: `GraphIndexMap`,
  `GraphDocument::from_nodes` and its per-edit methods, `GraphBuilder::nodes`
  (use `document()`), `AnalyzedGraph::adsr_authoring_indices` (use
  `adsr_nodes`), and `GraphCompileError::InvalidInput`, which a document
  cannot produce. The browser graph description stays positional.
- **Breaking:** values are parsed once instead of checked everywhere.
  `DspContext` takes a `SampleRate` and raises `InvalidBlockSize` for a
  negative block size, instead of turning bad values into 0;
  `DspContext::sample_rate` returns the `SampleRate`. Processors, graphs, and
  engines no longer re-check the sample rate, and
  `GraphCompileError::InvalidSampleRate` is gone. `StereoReverb` takes a
  `SampleRate`. `DspContext::with_block_size` is replaced by `shorter_blocks`.
- **Breaking:** `Oscillator::tick`, `tick_waveform`, `process`, and
  `process_waveform` take `step~ : PhaseStep` instead of a frequency and
  check nothing, so an oscillator's phase cannot become NaN. Graphs parse
  frequency signals and node values into steps and play silence for ones that
  are not finite, as before; the browser demo parses its numbers per call.
- **Breaking:** `ParamSmoother[T]` glides values of a `Smoothable` type
  (`PhaseStep`, or your own) instead of `Double`. It holds only valid values,
  so `set_target` no longer ignores bad input; its constructor raises
  `InvalidSmoothingTime` for a negative or non-finite time. `from_context`,
  `set_smoothing_time`, and `set_smoothing_time_from_context` are removed.
- **Breaking:** the playback-input wire is schema 2:
  `{ "schema": 2, "text": ..., "draft": { "version": ..., "sourceMap": ... } }`.
  `kind` is gone: the text decides whether it is a pattern or a song, and a
  wire without `draft` is text input, what `kind: "text"` was. Schema 1 is
  rejected. The wire lives only within a page load and both ends ship in
  one build, so no saved data changes. `player-receipt` no longer carries
  `draftVersion` or `operation`: the page knows what it sent under each
  request ID. The worklet's `PlaybackController` passes the wire to the Wasm
  unread, which validates it.
- **Breaking:** text input is tracked (ADR-0040). `PlaybackInput::text`
  prepares its text as a Draft with no history would, so its events carry
  origins local to that text; it raises `DraftEditError` only when draft
  identities run out. The wire's `kind: "text"` decodes the same way and is
  otherwise unchanged. `CompiledMaterial` is `Pattern` or `Song`
  (`TrackedPattern`, `UntrackedPattern`, `TrackedSong` and `UntrackedSong` are
  removed), `PlaybackInput::source()` and `version()`, which nothing read,
  are removed, and text input now has the same 32-level syntax depth limit as
  a Draft's.
- **Breaking:** a control's domain is tighter where its control cannot take
  a value: `lpf` and `hpf` need a finite frequency above 0, `sustain` a
  level from 0 to 1, `decay` seconds from 0 to 86400, and `note`, `gain`
  and `pan` a finite number. Mini reports `note("60").lpf(-5)` where it is
  written. `@control.Control::project(value)` gives the nearest value a
  control admits. `note_gate` takes `attack` and `hold` to it instead of
  dropping the note, so `NoteGate::InvalidDuration` is removed and the
  scheduler no longer reports `TimeOutOfRange` for a negative hold.
- **Breaking:** a parameter's domain is stated once (`ParamDomain`), and a
  bound value is parsed once into the parameter it sets. A binding resolves
  to a `ParamTarget` (a live node's settable slot) when its map is built;
  `Dsp::write(target, value)` takes the value to the nearest one the
  parameter accepts and cannot fail. A note whose value lies outside a
  parameter's range now plays at the nearest value instead of being dropped
  (`note("60").lpf(30000)` was silent), and a follower writes the nearest
  value instead of skipping it. A document rejects a parameter outside
  its domain, such as an envelope sustain above 1. `ControlBindingMap::bindings`
  and `BoundVoicePool::bindings` return `ReadOnlyArray[BoundTarget]`, and
  `in_order` replaces `each_voice_value`. `Dsp::set_param_bool` and
  `can_set_param_bool` are removed. `note_on_prevalidated_params4_id`
  becomes `param_target(node, slot)` resolved once and
  `note_on_params4_id(...)`, which rejects only a target from an earlier
  template; `apply_voice_param_bool` is removed. A rejected
  `note_on_graph_controls` batch changes no voice, so stealing an active
  voice no longer compiles a spare graph. Voice gain, pan and send take the
  nearest value in their ranges (`VoiceParam::project`).
- **Breaking:** a voice follows each control key once.
  `@control.ControlSource` gives a key's reader on request,
  `reader(key) -> reader?`, instead of visiting its varying keys through
  `each_varying`. `BoundVoicePool::note_on` asks for each key it binds, in
  the order of the key's first binding, so a voice cannot follow a key twice
  and no reader is built for a key the pool does not bind. A constant bus has
  no reader. `BoundVoicePool::follow` returns `FollowError?` instead of
  `Bool`: `None` when the voice follows, otherwise `InvalidVoiceHandle`,
  `StaleFollower` (made for another template), or `KeyAlreadyFollowed`; it
  allocates nothing on native or wasm-gc, so hosts may call it on the audio
  thread. `ControlBindingMap::keys` gives each bound key once.
- **Breaking:** `ControlBindingMap::bindings` and `BoundVoicePool::bindings`
  return a `ReadOnlyArray` instead of the map's own array, which a caller
  could change after validation.
- **Breaking:** one control key drives several targets, each at its own scale
  (ADR-0038). A graph target carries its unit and scale:
  `ControlTarget::Graph(node~, slot~, unit~, scale~)` takes
  `unit.convert(value) * scale`, so a note instrument can send `Note` to a
  detuned second oscillator or an FM modulator and its depth.
  `ControlBinding` is `{ key, target }`. `DuplicateKey` becomes
  `DuplicateGraphBinding(key, node, slot)` and
  `DuplicateVoiceBinding(key, param)`, refused only for the same parameter
  twice; a zero or non-finite scale is `InvalidScale`.
  `ControlBindingMap::binding` and `BoundVoicePool::binding` become
  `bindings`, which return a key's bindings or `None`. Existing sounds
  render the same samples.
- **Breaking (`pattern`):** pattern parameters are types that hold only
  values with a meaning, parsed once where they enter: `TimeScale` (a
  positive factor) for `fast`, `slow`, `TimeTransform` and a song section's
  rate; `CycleCount` for `every`; `EuclidRhythm` for `euclid`; `Probability`
  for `degrade_by`; `GateFraction` for `gate`; and `WeightedSlots` for
  `sequence_weighted`. Each `new` returns `None` for a value the old API
  silenced, passed through or clamped. `PatternDocError::InvalidSequenceWeights`
  and `SectionBuildError::NonPositiveRate` are gone.
- **Breaking (`pattern`):** `PatternDoc::from_pattern` and
  `PatternDoc::replace_with_pattern` are removed; documents are built from
  their constructors only. `PatternDoc::query_cost` always returns a cost.
- `.degradeBy(p)` with `p` outside 0 to 1 is an error instead of being
  clamped.
- **Breaking:** playback reports typed observations to its host (ADR-0037).
  `PatternScheduler::observe_onsets` and `Player::observe_onsets` take a
  function given each tracked onset's sample and `EventWithOrigin`;
  `observe_signals` takes one given, at each block start, what every sounding
  voice reads from each signal it follows (sample, source atom, material
  time, value). `None` stops. `OnsetBuffer`, `SignalBuffer`,
  `attach_onset_buffer`, `attach_signal_buffer`, `Player::onsets` and
  `Player::signals` are removed, and the 64-signal follower limit is gone:
  the scheduler follows voices by slot (`BoundVoicePool::max_voices`). The
  browser host encodes the rows it reports; the browser ABI and row layout
  are unchanged.
- **Breaking:** a song part cannot start before cycle 0.
  `@song.SongPart::at` raises `NegativeStart`, and Mini reports it as "part
  start cannot be negative" where the start is written. Every song
  therefore ends after its beginning: `@player.Score::song` no longer raises,
  and `ScoreError::EmptySong` ("song must end after its beginning") is
  removed.
- **Breaking:** a song is built one way (ADR-0034). `@song.Song(parts~)`
  takes `SongPart(id~, section~)` / `SongPart::at(id~, start~, section~)`,
  sections are `Section(id~, length_cycles~, rate?, layers~)` of
  `SectionLayer(id~, content~)`, and the `Song` is what the scheduler, the
  player and Mini pass on: `PlaybackSnapshot::song`, `Score::song`,
  `CompiledMaterial::TrackedSong` / `UntrackedSong` take a `Song`,
  `ParsedSong::song()` replaces `snapshot()`, and `Song::entries()` replaces
  `SongSnapshot::entries()`. Occurrences, sections and layers have no names.
  `rate` replaces `TimeScope`. `Section` raises `SectionBuildError`
  (`NonPositiveLength`, `NonPositiveRate`, `EmptyLayers`, `DuplicateLayer`)
  and `Song` raises `SongBuildError` (`EmptySong`, `DuplicateOccurrence`).
  Removed: `SongDoc`, `SongSnapshot`, `SongOccurrenceDoc`, `SectionDoc`,
  `SectionLayerDoc`, `SectionDocBody`, `SectionBody`, `SectionPatch`,
  `TimeScope`, all revisions and edit methods, `Song::query`,
  `Section::query` / `body`, name and time lookups, `Song::fill_gaps`,
  `Song::from_sections`, `SongPart::with_id` / `with_id_at`, and their
  errors. Mini parts with distinct `part_id`s may share a display name.
- **Breaking:** the scheduler owns how long the accepted song plays.
  `PatternScheduler::check_fits(snapshot, tempo)` reports a repetition
  shorter than a block or an unrepresentable finite end
  (`PlaybackFitError`); `accept_playback` returns it as `Unfit` and
  `set_tempo(tempo)` returns it directly, checking the latest
  accepted snapshot's end instead of an `end_?` argument, which is removed.
  `song_end()` reports reaching a finite end (`SongEnd`).
  `PlaybackSnapshot::is_song` is added; `set_bpm` is removed (use
  `set_tempo(Tempo::from_bpm(bpm))`). `player`'s `Score` no longer keeps a
  span of its own; browser codes and messages are unchanged.
- **Breaking:** the scheduler decides whether an update can replace the
  playing song (ADR-0033): `accept_playback` returns `ArrangementChanged`
  when occurrence ids, starts or ends, or repetition differ, or a pattern and
  a song are swapped; the player maps it to `RestartRequired`. Renaming a
  section or a part with a `part_id` no longer needs a Restart.
  `PlaybackSnapshot::revision`, `song_layout_revision` and
  `PlaybackPattern::revision` are removed.
- **Breaking:** `@mini.PlaybackInput::compile` returns one shape, a
  `CompiledPlayback` of lowered `CompiledMaterial` (tracked or untracked
  pattern or song snapshot) and its `bpm()`, and raises `SourceProblem`.
  `PreparedPlayback` is removed. Mini's song parser builds a `SongDoc` with
  the identities its source declares and lowers it once: a part's id (or its
  name) and its section's name, encoded into the identity alphabet. `parse_song` returns `ParsedSong::snapshot()` instead of
  `song()`, and `player` no longer rebuilds songs from names;
  `parse_play_source`, `PlaySource` and `PlayBody` are private. Part
  names, `part_id`s and `fill` prefixes may be any text (they were limited
  to the identity alphabet), and a repeated part is reported where it
  repeats; `ScoreError::InvalidSource` carries the
  `SourceProblem`, and `PatternLowering` and `SongLowering` are removed: a
  lowering failure is Mini's `Internal` problem (ADR-0032).
- **Breaking:** playback takes one view of a pattern, whatever tracks it
  (ADR-0031). `@pattern.PlaybackPattern` comes from an untracked or tracked
  snapshot's `playback()`; `@scheduler.PlaybackSnapshot`
  is opaque, built by `pattern(PlaybackPattern)` or
  `song(SongSnapshot[C], repeat?)` for any `SongContent`, which gains
  `playback()`. `SongMaterial`, the `PlaybackSnapshot` variants,
  `untracked_pattern`, `tracked_pattern`, `repeat_song`,
  `queue_pattern_snapshot` and `queue_song_snapshot` are removed; use
  `queue_playback_snapshot`. The `*_snapshot_effect_result` functions take a
  `PlaybackSnapshot`. `SongEntry` gains `content`, `content_entry` and
  `placement`; `SongSlice`, `SongEntry::slice` and `SongSnapshot::slices`
  are removed. Untracked songs hold `UntrackedPatternSnapshot` sections:
  `SongContent` is no longer implemented for `Pat`, and `parse_song` returns
  `ParsedSong[UntrackedPatternSnapshot[ScoreEvent]]`.
  The scheduler plays one way, snapshots through `render_block`:
  `process_block`, `process_section_block`, `process_song_block`,
  `process_events`, `push_active_note`, `push_active_note_until`,
  `ActiveNoteError`, `accepted_snapshot`, `queued_snapshot` and
  `VoiceOrigin::Anonymous` are removed.
- **Breaking:** tracked and untracked material are named alike everywhere
  (see `CONTEXT.md`). `PatternSnapshotWithOrigins` is `TrackedPatternSnapshot`
  and `PatternSnapshot` is `UntrackedPatternSnapshot`;
  `PatternDoc::lower_with_origins` is `lower_tracked`, while `lower` and
  `lower_with_cache`, which return untracked snapshots, keep their names;
  `PlaybackSnapshot::pattern` and `pattern_with_origins` are `untracked_pattern`
  and `tracked_pattern`, and the variants `Pattern` and `PatternWithOrigins` of
  `PlaybackSnapshot` are `UntrackedPattern` and `TrackedPattern`.
  `SongMaterial::Runtime` and `Exact` are `Untracked` and `Tracked`;
  `PlayBody::Arrangement` and `ExactArrangement` are `UntrackedArrangement`
  and `TrackedArrangement`; `PreparedPlayback::Pattern` and `Runtime` are
  `TrackedPattern` and `Source`.

- `PatternDoc::continuous` takes a required `signature` that names its
  function, and `PatternDoc::once` builds a one-shot signal (ADR-0025). A live
  edit keeps a material with a signal only when its signatures are unchanged;
  before, such a material was replaced at every edit.
- Every Mini parser reads call, method, callback, and signal names through
  one closed set of names per position (ADR-0023), and the names a `let`
  binding may not take derive from them: `let silence = …` and
  `let bpm = …` are now mistakes.
- `@mini.vocabulary()` publishes every name a score writes, each call with
  its position, description, and arguments, and `@mini.methods_after` names
  the methods the compiler accepts after a pattern or `song(…)` (ADR-0023).
  They replace `browser_authoring.sound_vocabulary()` and
  `takes_instruments`. The editor completes every position from them once
  the score tools load and has no list of names of its own: methods after
  `.`, the calls at the top, in patterns, in `song(…)`, and in callbacks,
  signals in control arguments, and sounds in `s("…")` and `.s("…")`.
  Snippets fill in only the required arguments, so `.lpf` completes to
  `lpf(cutoff)` and `bpm` to `bpm(tempo);`. Before the score
  tools load, completion offers only bindings, `let`, and `$:`.

### Removed

- **Breaking:** `GraphControlError::MissingRuntimeState` and
  `GraphValidationError::InvalidStateIndex` are removed: a compiled node
  always holds its runtime state, so neither can occur.
- **Breaking:** the graph debug validation mode is removed: `GraphDebuggable`,
  `enable_debug_validation`, `disable_debug_validation`,
  `last_validation_errors` and `GraphValidationError`. It re-checked input
  indices that compile already proves. A rejected control batch is now found
  before anything is applied, so a batch no longer copies the graph to stage
  its changes.
- **Breaking:** `BoundVoicePool::followed` and `VoiceFollower::key`/`read`
  are replaced by `BoundVoicePool::followed_key` and `followed_reader`.
  `ControlBindingMap::in_order` lists each binding's key and target in
  binding order. A note's onset no longer allocates closures or a follower
  per followed key.
- The demo page `web/index.html` loses its Pattern Mode, and the demo
  worklet `web/processor.js` its scheduler mode. Pattern and song playback
  has one worklet, `web/scheduler-processor.js`, used by the live editor.
  The Pattern Mode tests sent their first pattern from a fixed 200 ms timer
  and failed under load when the engine had not started by then (#302).
- **Breaking:** the `set-scheduler-bpm` worklet message and its
  `tempo-updated` / `tempo-error` replies are gone; only the Pattern Mode
  sent them. Tempo comes from `bpm(...)` in source. The
  `set_scheduler_bpm` Wasm export remains for probes.

### Fixed

- Query expansion limit diagnostics now report the offending `let` layer
  name or user stack branch (`in layer "..."` / `in layer #N`) when a
  pattern or song section exceeds the expansion limit (#515).
- Stopped advancing `PatternScheduler`'s transport clock once a finite song
  reaches its end and all active notes have finished gating off, preventing idle
  `Ended` playback from exhausting the clock (#446).
- Eliminated silent `Int64` wraparound in `Rational` arithmetic across
  `pattern`, `scheduler`, `song`, and `mini` (#407, #488).
- Bounded arrangement position denominators at admission so coprime section
  durations cannot overflow rational denominators (#433, #478).
- Hardened parsers, DSP primitives, and hosts against overflow and malformed
  input: exponential `let` DAG expansion in Mini (#473), `MergeControl` / bus
  explosion and `BusSignal::eval` overflow (#474), `PLAYBACK_MAGNITUDE_LIMIT`
  clock-scale overflow (#471), `Rational::lcm(0, 0)`, `EuclidRhythm` rotation,
  and chord octave overflow (#470), `PhaseStep::toward`, square-wave NaN,
  `SampleStore`/`StereoReverb` overflow, and `SamplePlayer` copy (#466),
  `Clock::ceil_ticks` `UInt64` wraparound (#468), `VoicePool` oversized and
  zero-length block sizes (#467), FLAC decoded sample bounds and
  `playback_host` ABI edge cases (#469), `graph_host_push_char` input bounds
  and invalid scalars (#472), `cli/render` `Int64` truncation and repeat-song
  abort (#465), and unclosed parenthesis diagnostics reported at the opening
  position (#390, #464).
- `DspNode::fold_value` of a gain with an envelope multiplies by the
  envelope.

- A feedback graph's `envelope_gain` multiplies by its envelope; the
  per-sample feedback path ignored it.

- Compiled graph oscillators and `DemoSource::tick_source` no longer
  allocate on wasm-gc every sample, block, or call (#354).
  `scripts/check-render-allocations.sh` fails when rendering allocates per
  block: compiled graphs with every node kind, feedback, and hot-swap
  crossfades, and `DemoSource::tick_source`.
- A note's `decay` control set the envelope's decay in milliseconds although
  it is in seconds, so `.decay(0.4)` decayed in 0.4 ms instead of 400 ms.

- `ParamSmoother` ends every glide exactly on its target and then rests.
  Rounding used to stall it a few hundred ulps short, so it kept computing
  every sample. A step that does not land strictly between the current value
  and the target now ends the glide. `ParamSmoother::tick` now needs
  `T : Smoothable + Compare`, and `PhaseStep` derives `Compare`.
- An oscillator's phase stays in [0, 1). A tiny negative step used to round
  to exactly 1.0; it now wraps to 0.0.
- `Biquad::update` accepts a cutoff below Nyquist at any sample rate. At a
  huge rate, `2π · cutoff` used to overflow before the divide and reject it.
- `.s(...)` no longer gets slower as a note goes on. To read the instrument
  at a note's onset, each later block queried the instruments over the whole
  note so far: `note("60").slow(65536).s("bass pad")` cost about 16 times the
  playback work limit per block, and passed admission. It now queries from
  the onset over no more than the block, so every block costs the same.
- `rev()` reverses each cycle in place. A pattern longer than one cycle, such
  as `note("60 64 67").slow(3).rev()`, used to replay its first cycle forever,
  and a control under `rev` read its signal from the first cycle, so
  `.fadeOut(4).rev()` and `saw.slow(4)` under `every(n, rev)` or `jux(rev)`
  stopped moving after it.
- A step inside a sequence keeps playing its later cycles. In
  `note("60 [64 67]/2")`, the slowed step plays 64 and then 67 in turn,
  as `/2` documents; it used to restart at 64 in every cycle and never
  play 67. The same holds for weighted steps, Euclidean hits, and signals
  inside them. A live edit now waits until such a pattern repeats: a
  sequence, `rev`, or grouped stack repeats after the least common multiple
  of its parts' lengths, such as 15 cycles for `note("60/3 64/5")`. A decimal
  factor can make that long, such as 100 cycles for `fast(1.01).rev()`. The
  editor's inline step controls are not shown for patterns that repeat over
  more than 16 cycles.
- `?` and `degradeBy` inside a sequence step roll again in every cycle. They
  used to repeat the first cycle's choice, because each step saw only its
  first cycle.
- Notation that is valid but over a playback limit, such as
  `note("c4(3,200) e4")`, no longer reports "Couldn't prepare this code"
  before the player's format is known. Quoted notation is now parsed once into
  a syntax tree that the pattern, document, projection, source facts and
  playback admission all read, so the player's limits no longer cut short
  the reading of source facts.
- A stray `]` at the top level of quoted notation, as in `note("c4 e4]")`, is
  now reported as a mistake instead of being ignored.
- An expression's syntax is checked first; then its quoted notation, control
  values and names are read in source order. An undefined name, or a mistake
  in a control string such as `.gain("0.5 y")`, used to be reported before an
  earlier mistake in a pattern's notation. A mistake in one quoted string no
  longer hides the rest of its expression from the editor's source tracking.
- Relative durations in one layer adding up to more than 256, such as
  seventeen `c4@16` steps, are now marked at the step that goes over. Quoted
  notation nesting 32 or more brackets is now refused by every parser, not
  only during playback admission.
- A step with more than one `@`, such as `c4@2@3`, is now a mistake. The
  last weight used to win silently, and the editor refused to edit it.
- A Euclidean rhythm with no pulses or no steps, such as `c4(0,200)`, is no
  longer refused as over 128 steps, since it plays nothing, and its pattern
  is a rest. Rhythms that play the same, such as `(3,8,-1)` and `(3,8,7)`,
  now share one pattern identity.
- The live editor marks only real mistakes in the code. A score that is valid
  but too large to play, such as one with too many overlapping parts, now shows
  "Score is too large to play" with its reason instead of an error mark on the
  first character. Errors in the editor or the player that the author cannot
  fix are shown as messages, not as marks in the score.
- **Breaking authoring adapter:** `draft_state` reports `problem` as
  `{ kind: "mistake", at, message }`, `{ kind: "over-limit", message }`, or
  `{ kind: "internal", message }` instead of a `diagnostic` string.
- Mistakes inside quoted notation, such as `note("c4 ?? e4")`, are reported at
  their position in the whole source instead of within the string, so the
  editor marks the right place. Unknown song sections, duplicate song parts and
  colliding `fill(...)` prefixes are now reported as positioned mistakes
  instead of "song construction failed".
- **Breaking MoonBit API:** a refused source is a typed `SourceProblem`:
  `Mistake(at, message)` for code that is wrong at a whole-source offset,
  `OverLimit(SourceLimit)` for valid code that exceeds what playback affords,
  and `Internal(message)` for a compiler bug. `parse_play_source` returns it,
  and `DraftDiagnostic::problem()` replaces `DraftDiagnostic::kind()` and
  `DraftDiagnostic::message()`; `DraftDiagnosticKind` is removed. A Draft over
  8192 code units reports `OverLimit(Length)`.
- The live editor now reports sources the player would refuse, such as
  arrangements whose overlapping parts exceed the query expansion limit,
  instead of showing no diagnostic until Play. With a configured sample rate
  it does so from the start; with the native rate, once audio has opened.
- **Breaking MoonBit API:** `DraftDiagnosticKind::CompilerContract` is gone.
  `Draft::prepare_playback` no longer lowers the source; a lowering failure is
  a compiler bug and is reported by `PlaybackInput::compile`.
- **Breaking MoonBit API:** `parse_play_source` and `PlaybackInput::compile`
  take `query_window : @pattern.QueryWindow` instead of
  `max_query_span : Rational?`. `QueryWindow::from_span` builds one only from a
  positive span. The scheduler owns the window:
  `@scheduler.max_query_window_for(sample_rate~, block_size~)` and
  `PatternScheduler::max_query_window()`. `Draft::check_playback_within(window)`
  adds the player's limits to a Draft. The page parses a format into a window
  once with `browser_authoring.player_query_window` and applies it with
  `check_draft_within`.
- **Breaking MoonBit API:** `TransportError` gains `InvalidBlockSize`, which
  `PatternScheduler` and `max_query_window_for` now return for a block size
  outside 1–65536 instead of `TimeOutOfRange`.

### Changed

- **Breaking MoonBit API:** score events carry the sound they play
  (ADR-0022). A new `score` package defines `Drum`, `Instrument`,
  `Sound = Hit(Drum) | Note(Instrument, pitch~)`, and
  `ScoreEvent { sound, controls }`; Mini, `song`, and the scheduler carry
  `ScoreEvent` instead of `ControlMap`. `Control::Sound` is gone, and Mini no
  longer writes `Note`: the scheduler gives a note's pitch to its voice as
  `Note` at note-on. `PatternDoc` and its snapshots, origins, and lowering
  cache take their payload type again; `merge_control` merges a
  `PatternDoc[ControlMap]` into any `A : WithControls`. `PatternScheduler`
  takes `pools~` and `route~ : (Sound) -> Int` instead of
  `InstrumentSelector` pairs. `@pattern.note`, `sound`, `note_name`, and
  `chord`, and `@mini.drum_midi`, are removed; use `@score.note` and
  `@score.hit`. Mini parses from the text alone: `previous` is gone from
  `parse_doc`, `parse_snapshot`, `parse_play_source`, and
  `PlaybackInput::compile`, and `MiniDocBuilder::new()` replaces
  `with_previous`. Content signatures now name the sound, so `degradeBy`
  over drums may drop different events.
- **Breaking MoonBit and browser API:** `Draft` has no disposal. `dispose`,
  `DraftTracking::Disposed`, `DraftDiagnosticKind::Disposed`,
  `DraftEditError::Disposed`, and `browser_authoring.dispose_draft` are gone,
  along with the TypeScript `Draft.dispose`. A Draft is released when it is
  dropped, and prepared `PlaybackInput` values never depended on it.
- **Breaking tempo semantics:** BPM now counts beats with four beats per cycle
  (one 4/4 bar), and the default source tempo is 120 BPM. A four-step pattern
  such as `s("bd hh sd hh")` plays quarter notes without `.slow(4)`. Scores
  written for the old cycles-per-minute tempo play four times slower; remove
  one `.slow(4)` factor (and divide section lengths by four) to keep their
  speed. Bundled examples and guides are rewritten in bars. `@mini.DEFAULT_BPM`
  is the single source of the default, and `scheduler_bpm()` returns 0 before
  scheduler initialization, as documented, instead of a stand-in tempo.
- **Breaking MoonBit API:** song structure is generic over its content, not
  over an event payload (ADR-0021). `Section[C]`, `Song[C]`, `SongDoc[C]`,
  and the other song types hold one content value per layer; pattern queries
  need `C : @song.SongContent`, implemented for `Pat[ControlMap]` and
  `PatternSnapshotWithOrigins`. `Section::source_snapshot`,
  `Section::with_origins`, and `SectionDoc::single_with_origins` are removed:
  an exact song is a `Song[PatternSnapshotWithOrigins]`.
  `Section::from_pattern` is renamed `Section::single`. `SongSnapshot` drops
  `query`, `query_sourced_events`, `query_sourced_events_for_entry`,
  `section_id_for_occurrence`, and `SongSnapshotEvent` for `entries()`
  (`SongEntry`), `SongEntry::slice`, `slices`, and `SongSlice`, whose content
  the caller queries. Song playback entries are keyed by layer identity
  instead of stack position. Mini's `PlayBody` gains `ExactArrangement` for
  tracked songs, and `parse_song` returns `ParsedSong[Pat[ControlMap]]`.
  The scheduler's song snapshots take `@scheduler.SongMaterial`
  (`Runtime` or `Exact`).
- **Breaking MoonBit API:** the pattern document layer is specialized to
  `ControlMap`. `PatternDoc`, `PatternSnapshot`, `PatternSnapshotWithOrigins`,
  `EventWithOrigin`, `PatternSnapshotEvent`, `ControlBus`, and the lowering
  cache lose their payload parameter; `Pat[A]` stays generic.
  `@pattern.EventBuses` is replaced by `@pattern.Controls`, read through
  `.controls()` instead of `.buses()`.
- **Breaking MoonBit API:** each control's domain is stated once, in
  `@control.Control::admits(value)`. Mini checks it for the keys it parses
  with a range, and `note_gate` checks `attack` and `hold`.
  `NoteGate::AfterSeconds` carries a `@voice.GateSeconds` that only
  `note_gate` creates, so the scheduler no longer checks the duration again.
- **Breaking MoonBit API:** a voice reads a note's controls through one
  source, `@control.ControlSource` (ADR-0020 step 4).
  `BoundVoicePool::note_on(controls)` replaces `note_on_controls(map, follow~)`:
  it reads each key's onset value and follows every key whose value varies.
  `note_gate` takes the same source. The scheduler passes
  `@pattern.Controls(event.value, buses~)` and no longer copies controls into
  a `Map` or builds a follow list; a `Map[Control, Double]` is a source of
  fixed controls. A control value is `@control.ControlValue`
  (re-exported as `@moondsp.ControlValue`): `EventBuses::reader` and voice
  followers return it, so `NaN` no longer marks absence in any public API.
  `EventBuses::each_reader` is removed. `ControlBindingMap::resolve_controls`
  and `each_voice_value` take a lookup `(K) -> Double?` instead of a `Map`.
- **Breaking behavior:** a `NaN` control value is no value. A note whose
  `hold` is `NaN` keeps its event gate instead of being rejected as an
  invalid duration, a `NaN` `attack` takes the bound default, and a `NaN`
  graph or voice-frame value leaves the template's value in place.
- **Breaking behavior:** where an outer control rests while a note sounds,
  the note's own value of that key applies again, for every key; before,
  only `gain` fell back to it and other keys held their last value. Lowering
  no longer writes bus values into event payloads (ADR-0020 step 3), so
  pattern queries with merged controls run 7–17% faster in the benchmark
  scores. Mini's own values are `note` and `sound`, so Mini scores sound the
  same.
- **Breaking behavior:** nested `gain` multiplies, as ADR-0019 decided:
  `.gain(0.5).gain(0.25)` plays at 0.125 instead of 0.25, so fading a group
  keeps the relative levels inside it. Where the outer gain rests, the inner
  one applies alone. This holds for a gain already in the note's own
  controls, and for a provider that itself merges gain into gain. Every other
  key still takes the outermost value. The live editor no longer marks an
  earlier gain knob as overridden.
- **Breaking MoonBit API:** control merging has one semantics, the
  `PatternDoc::merge_control` bus lowering. The runtime `@pattern.merge_control`
  is removed; put several controls on one event with the new
  `@pattern.controls(map)`. `@mini.parse_song` returns `ParsedSong` (layout
  plus BPM) and replaces `parse_song_with_bpm`. The deprecated
  `note_off`, `kill`, and `set_voice_pan` wrappers on `VoicePool` and
  `BoundVoicePool` are removed; use their `_result` forms. No compatibility
  aliases.
- **Breaking MoonBit API:** control keys are a closed enum, `@control.Control`
  (re-exported as `@moondsp.Control`), parsed once where Mini text enters
  (ADR-0020 step 2). `ControlMap`, `control`, `continuous`, `select_control`,
  `PatternDoc::control_atom`, `PatternDoc::continuous`,
  `MiniDocBuilder::control`, `EventBuses::reader`, `InstrumentSelector`, and
  `BoundVoicePool`'s `note_on_controls`, `note_gate`, `follower`, and
  `binding` take `Control` instead of `String`. The graph binding types are
  generic over their key (`ControlBindingBuilder[K]`, `ControlBindingMap[K]`,
  `ControlBinding[K]`, `ControlBindingError[K]`): voice pools bind
  `Control`, and external graph authoring keeps naming its own parameters
  with `String`. The envelope keys the voice writes for `hold` are
  `Decay` and `Sustain` (formerly `envelope_decay` and `envelope_sustain`),
  and the CLAP engine's filter buses are `Lpf` and `LpfResonance` (formerly
  `cutoff` and `q`). Mini syntax and content signatures do not change.
- **Breaking MoonBit API:** one `PatternScheduler(bpm~, ctx~, instruments~)`
  drives every instrument pool. Each event plays on the first instrument whose
  `InstrumentSelector` matches its controls, so an event carrying both `sound`
  and `note` plays only on the drum. Rendering, expiry, voice effects, and kill
  no longer take a pool; `set_tempo` and `accept_playback` replace their `_all`
  forms, `apply_controls_to_voices` replaces `apply_voices_controls_result`,
  `VoiceControlBatch` names its instrument, and pushing a note for an unknown
  instrument returns `ActiveNoteError::UnknownInstrument`. Rendered browser
  output is bit-identical to the per-route schedulers.
- **Breaking MoonBit API:** every control key resolves through the pool's
  bindings. A binding targets a graph parameter, converted by a `ControlUnit`
  (`MidiToHz`, `SecondsToMs`), or a voice-frame parameter through
  `bind_voice(key~, param~)` (`Gain`, `Pan`, `Send`).
  `BoundVoicePool::note_on_controls` takes score controls and sets the voice
  frame itself. `ControlMapper`, `default_control_mapper`, `midi_to_hz`,
  `VoiceAction`, and the synth-only `gain` graph binding are removed; no
  compatibility path.
- **Breaking MoonBit API:** lowering a `PatternDoc` derives control buses
  (ADR-0019), and every snapshot event carries `EventBuses`, read through
  `EventBuses::reader` / `each_reader`. `Placement` places an event and its
  buses together (`Event::placed`, `EventBuses::placed`), and songs derive
  their query span from it. Controls outside the closed signal set fail with
  `PatternDocError::UnsupportedControl`. `Event::with_spans` is removed. A key
  set twice now reads the outer bus and falls back to the inner one where the
  outer one rests: `note("C3").pan(saw).pan("1 ~")` follows `saw` on the rest
  instead of holding 1.
- The CLAP prototype's voice gain, cutoff, resonance, and pan are buses holding
  the host's latest value, so a note in its release tail also follows host
  automation. Velocity is a constant on the envelope gain, and voice gain is
  the voice-frame gain; held-note output is unchanged up to rounding, and the
  audio-callback allocation audit still measures zero.

- **Breaking MoonBit API:** `VoicePool`, `BoundVoicePool`, `ClapSynthEngine`,
  `PatternScheduler`, `OnsetBuffer`, and `Draft` are built with `Type(...)`
  constructors instead of `Type::new`. `VoicePoolError`, `BoundVoicePoolError`,
  and `ClapEngineError` become suberror types that the constructors raise
  instead of returning `Result`. Every remaining `#alias(new)` constructor
  alias is removed; call `Type(...)`. No compatibility alias.
- **Breaking MoonBit API:** every Mini source compiles through `PatternDoc`
  documents. `@mini.parse` lowers `parse_snapshot`, and untracked play sources
  and text songs build their section bodies with `MiniDocBuilder`; the separate
  runtime Mini compiler is removed. Entries are addressed by document node ID
  only: `Pat::entry_key` replaces `Pat::named_entry` and
  `PatternSnapshot(WithOrigins)::entry_key`, so text songs keep stable entry
  addresses when sections are reordered, and reparsing keeps unchanged
  `every` and `jux` entries. `MiniDocBuilder` gains `control`, `every`, and
  `jux`, and `degrade` takes the `?` step.
- **Breaking behavior:** `degradeBy` and `?` seed from expression content. The
  same expression drops the same events in the editor and in text playback,
  whether or not it is named with `let`, wherever it appears, and after
  whitespace-only edits; each `?` in a notation string also salts its seed with
  its step order. Scores that use them drop different events than before.

- Move to MoonBit `0.10.21+06da1ed44` (CI, orb setup, and the Cloudflare
  build) with `incr` 0.16.0, `quickcheck` 0.15.1, and the browser host's
  `moonbitlang/async` 0.22.9. Generated `.mbti` files now spell `Int` as
  `Int32`; the browser ABI is unchanged.
- The CLAP prototype's MoonBit payload exports stable `mb_engine_*` C symbols
  through `#export_name` instead of package-mangled names, so the bridge no
  longer depends on compiler name mangling. Real host/DAW loading and the
  audio-thread allocation audit remain the gates before calling it DAW-ready.
- **Breaking browser API:** replace the exposed `engine.output` Worklet with
  synchronous `engine.connect` / `engine.disconnect`, preserving native routing
  overloads. New connections reject after closing/failure; disconnection remains
  available for cleanup. No additional audio node or compatibility alias.
- **Breaking browser API:** `mount` accepts only opaque values created by
  `Graph` in the same module instance. Node indices and wire descriptions are
  private; raw objects and cloned values are rejected. Remove public numeric
  node-shape types, with no compatibility fallback or raw-data import API.
- Reuse scalar bounded trigonometry for Wasm-GC biquad coefficients, removing
  measured render-time sine/cosine scratch construction without changing PCM.
- **Breaking worklet error ABI:** replace JSON errors with primitive code,
  message, and node-index getters. Control errors use static category messages
  instead of formatting internal enums; public JS error codes and node indices
  are unchanged. No old-protocol fallback is retained.
- **Breaking browser API/ABI:** replace `MountedGraph.setParams(values)` with
  `update({ params: values, gates? })`. Named ADSR gates and parameters resolve
  to one atomic control batch; gate actions retain array order. Replace the
  `graph_host_set_params` export with `graph_host_update`; deploy matching JS,
  Worklet, and Wasm. No compatibility aliases remain. This requires a breaking
  pre-1.0 release (next minor, not a 0.6.x patch); no release is published here.
- Rename the browser graph type from `GraphDescription` to `Graph`, without
  a compatibility alias.
- Add `Graph(params, build)` for synchronous, single-owner node-reference
  authoring with inferred parameter/gate names. It produces the existing graph
  description format and retains MoonBit validation and compilation. Migrate
  both basic-synth adapters' shared core to this API.
- Resolve browser control targets during construction before registration,
  without dummy controls or a post-construction reconfiguration method.
  Numeric binding IDs and batches stay internal; the normal MoonBit API does
  not expose `GraphControlBatch`, `GraphControlTarget`, or numeric `update`.
- Remove the browser JavaScript `applyControls` method and `GraphControl` type;
  runtime updates use declared parameter and gate names. Remove the unused
  `graph_host_apply_controls` JSON ABI. Native MoonBit `apply_controls` remains.
- Capture browser updates as data properties at the call boundary; reject
  getters, boxed values, unknown fields, and serialization hooks without calling
  them. Encode parameters then gates directly into numeric commands without
  intermediate snapshots or prototype changes. Retain exact parameter-key
  TypeScript checking for prebound objects.
- **Breaking worklet ABI:** `graph_host_update` consumes a numeric batch built
  with `graph_host_begin_update` / `graph_host_push_update`, not JSON input.
  `graph_host_bindings_length/char` expose mount-time name-to-ID bindings.
  Updates no longer parse JSON, look up names, or allocate control arrays in
  MoonBit. MessagePort delivery and replies still prevent a whole-path
  allocation-free guarantee. Deploy matching JS, Worklet, and Wasm; no fallback.

### Fixed

- **Breaking MoonBit API:** `PatternDoc::continuous` and `PatternDoc::once`
  take `f(cycles, before)`, where `before` asks for the limit from below;
  `continuous` also takes an optional `period`.
  `rev` reads that limit, so a reversed saw or square now starts a cycle at
  the value it approaches instead of the value after its jump: a note at a
  cycle start under `.lpf(saw).rev()` reads the saw's top, not its bottom.
- A `$:` layer may now continue over several lines, as in the editor's
  grammar: a new layer starts only at a `$:` that begins its line, outside
  quotes and comments. Continued method chains, `+`, line breaks inside
  arguments, and comments between layers, including a layer commented out
  with `/* */`, no longer fail with `expected '$:' stack line`.
- `sine` and `cosine` control signals no longer allocate on the audio thread
  in the browser: core `@math.sin`/`cos` construct on wasm-gc on every call,
  so each block of every voice following one did. They now use
  `@trig.sine_of_turns` / `cosine_of_turns`, the oscillator's scalar kernel,
  which gives bit-identical values. The kernel moved from `dsp` to a new leaf
  package, `trig`, that both `dsp` and Mini import, so Mini still depends on
  no DSP layer (ADR-0027); `dsp` no longer exports `sine_of_turns` or
  `cosine_of_turns`.

- A merged control's value no longer depends on the query length: an onset
  reads the value at its own start instead of the last value overlapping the
  queried span, which could differ between a 1/8-cycle and a 1-cycle query.
- Every note starts at center pan unless it sets one. A note without `.pan`
  no longer inherits the pan of the last note that used its voice slot.
- The editor no longer rejects a song whose sections play one after another as
  if they all sounded at once; only overlapping parts count toward the query
  budget, as in text playback.
- In Safari and other WebKit 27 browsers, pressing Enter while dragging a note
  in the note grid no longer inserts a line break into the code and cancels
  the drag. Keys pressed during a pointer drag no longer reach the editor.
- Pin the Cloudflare Pages MoonBit toolchain to the same version as GitHub
  Actions, preventing untested manifest-parser changes from rejecting dependencies.
- Start live audio from Play in Firefox and WebKit, which start audio only while
  the page is handling a click. The editor now asks for running audio inside the
  Play click, before it loads the worklet and WASM. Pressing Play while Stop is
  fading out resumes the same audio at once, and Play right after a cancelled
  start opens a new one; neither waits for the previous session to close, which
  would ask for audio after the click had been handled. A start that has not
  produced audio after five seconds fails with "Press Play again".
- Share on a plain-HTTP page, which has no Clipboard API, now says that the link
  was not copied and that Download keeps the score, instead of showing nothing.
- With reduced motion, the signal horizon records the level for the whole time
  between its 250 ms redraws, instead of one bar per redraw.
- The live editor's code no longer shifts right when a score reaches 10 or 100
  lines; the line-number gutter has room for three digits.

### Added

- Each control's nesting rule is public: `@control.Control::nesting()`
  (`Nesting::Override` or `Multiply`), and `Control::all()` lists the
  controls (ADR-0020 step 5). The main-thread
  `browser_authoring.control_nesting()` export returns the rules as JSON; the
  live editor reads them at build time instead of special-casing `gain`.

- The live editor draws a small graph before each signal passed to a control,
  such as `.lpf(saw.range(200, 4000).slow(4))`: the curve the voices it
  controls follow, computed from the compiled score with every transform
  around the control applied. A pattern's graph spans the whole cycles after
  which it repeats (at most 64); a song's graph spans the song, with the
  signal only where its sections play, placed as playback places them. A
  reversed `range` shows as a falling line, `jux` shows its second copy, and
  an outer `gain` over an inner one also shows their product. Hovering, or
  tapping on a touch screen, shows the span and each curve's start, end, low,
  and high. While the score does not parse, graphs stay with their signals
  until their own text changes. The reference now names the arguments
  `.range(from, to)`: 0 maps to `from` and 1 to `to`.
- `@mini.Draft::signal_graphs` and `@pattern.PatternSnapshotWithOrigins::
  control_traces` expose those curves, found by the signal's source identity
  (`PatternDoc::continuous` takes an optional `source`); `ControlTrace` reads
  one bus at exact times, placed like events, with its period when its signals
  declare one. `Rational::lcm` is public.
- While playing, each signal graph marks where its signal is and shows the
  value the sounding notes follow from it, read from what the scheduler
  executed, not recomputed by the editor. Signal arguments carry source
  identity, so the marker stays with its signal across unrelated edits and
  disappears once the signal's own text changes, until the edited signal
  plays. A song's marker moves along the song timeline. The browser ABI gains
  `player_signal_enable`, `player_signal_count`, `player_signal_field`,
  `player_signal_clear`, and `player_signal_dropped`, plus
  `browser_authoring.locate_signals`; the scheduler Worklet takes an optional
  `signalBuffer` shared ring. `@scheduler.SignalBuffer`,
  `PatternScheduler::attach_signal_buffer`, `@mini.Draft::
  locate_signal_fields`, `@pattern.Controls::signal_source`,
  `on_playback_clock`, `material_origin`, and `material_rate`, and `@voice.BoundVoicePool::
  followed` with `VoiceFollower::key` and `read` are public. Observation
  constructs nothing on the render path
  ([audit](docs/performance/2026-11-19-signal-observation-allocations.md)).
- Parameter automation through automatic control buses (ADR-0019). Control
  arguments in Mini take a number, a quoted step pattern such as
  `s("hh*8").gain("0.2 0.6 0.3 0.8")`, or a signal (`sine`, `cosine`, `saw`,
  `isaw`, `tri`, `square`) refined by `.range(lo, hi)`, `.slow(n)`, and
  `.fast(n)`, as in `note("C2").slow(4).lpf(saw.range(200, 4000).slow(4))`.
  A sounding note follows its controls once per audio block, including its
  release tail, without retriggering. Range limits such as room 0–1 apply to
  every value a pattern or signal can take; `?` is rejected inside quoted
  control steps. `.gain`, `.pan`, and `.room` now apply to every sound,
  drums included, through each voice's frame. The live editor completes signal
  names, marks knobs overridden by a later step or signal argument, and Help
  gains a moving-controls example. MoonBit hosts attach buses with
  `note_on_controls(..., follow=...)` or `BoundVoicePool::follower` / `follow`
  and apply them with `update_follows`; `PatternDoc::continuous` and
  `continuous(key, f)` add continuous controls. Audio-thread bus updates
  allocate nothing.

- Simplify the live workspace into a quiet, mostly wordless surface. It keeps
  the established palette and adds an icon-only toolbar, larger code, and a
  single compact status line. A signal horizon draws a scrolling history of the
  measured output level as bars, with the live waveform behind them and cycle
  ticks. Add Share links that copy the score, carried in the URL fragment, to the
  clipboard, and a fourth starting sound, Moonrise. Compact the percussion
  matrix with one hue per sound. Remove Add melody and the load-only starter
  buttons. No audio-thread or render-path code changed.
- Split live production JavaScript into MoonBit authoring, CodeMirror/Lezer,
  and application chunks without raising the bundle-size warning limit.
  Basic editing, saving, and Undo/Redo start before asynchronous authoring and
  score-tool initialization. Preparation uses the latest editor text and retains
  its history and selection; load failures leave text editable with reload advice.
  Short startup no longer flashes loading labels; an editable-code notice appears
  only when score-tool preparation lasts 500 ms. Installing notation preserves
  focus, selection, and scroll position instead of following the expanded document end.

- Added direct inline chord-tone editing: transpose the whole chord, drag one
  tone, add/remove tones, and share keyboard edits and Undo with code.
  Exact named voicings retain chord names; arbitrary combinations and inversions
  serialize losslessly as explicit MIDI sets such as `{60,63,68}`.
  Weights, linked repetitions, surrounding code, and the main transport remain
  shared. Name-based Root/Type choices are optional; a separate progression
  diagram opens on demand. Chord steps and tones show actual playback
  independently of edit selection.
  Corrected accidental/suspended-quality parsing (for example, `Dbsus4`) and
  added zero-prefixed chord octaves (`C07`) so major-chord register survives
  quality changes without confusing octave digits with chord extensions.

- Added source-linked phrase selection, block movement/transposition, and
  independent duplication with shared Undo/Redo. Structure controls now open
  on demand. Local-cycle division guides and displaced-note previews clarify
  timing edits; phrase-local feedback distinguishes queued edits from accepted
  code with score-wide pending material.

- Added diagonal note dragging for pitch and source-order changes, direct
  note-edge resizing, and keyboard movement/resize/delete controls. Occupied
  steps rotate without losing notes; weights, repetitions, and shared history
  survive. Rests now appear as blank space while remaining editable.

- Added direct note entry in source rests, with pitch preview, cancellation,
  keyboard entry, and shared Undo. Weights and linked repetitions survive edits;
  selected note/chord rests also offer Add note/Add chord. Percussion now has
  separate sound rows and source-step columns, including distinct closed/open
  hats, hit toggling, keyboard navigation, and a touch-sized scrolling matrix.

- Replaced the inline notation's connecting curves and thin note marks with
  labelled pitch rows, note blocks, and a cycle ruler. Selection and playback
  have distinct outline/fill states. Dragging and grid arrows use chromatic
  pitches; source-linked repeats, structural edits, and shared Undo remain intact.

- Linked actual dispatched notes to code and the focused inline notation in
  Pattern and Song playback. Exact occurrences stay highlighted until the next
  onset; simultaneous notes light together and rests retain the previous group.
  Named references and surviving source identities remain traceable across edits.
  Listener-time estimates, bounded shared-memory transport, and pause/visibility
  retirement prevent a second visual clock or replay of stale observations.

- Added parser-backed structural editing for nested notation, repeated source
  atoms/groups, subdivision, and adjacent duration boundaries in the live editor.
  Compiled notation events retain exact source links instead of flattening
  repeated occurrences. Phrase stretch and gate have separate timing controls;
  source formatting, surrounding transforms, and shared Undo are preserved.
- Corrected direct Mini `.fast()` and `.slow()` decimal factors: `1.5` and `0.5`
  now retain exact rational timing instead of truncating to integers. Callback
  factors retain their positive-integer contract.

- Reduced the live editor to source editing, direct pitch/rhythm manipulation,
  one transport, and shared Undo/Redo. Removed proposal, variation, comparison,
  answer, and auxiliary-preview workflows and their state instead of hiding them.
  Selected-step Length and Rest remain beside the drawing; chromatic editing is
  optional. Mini-notation retains `@1`–`@16` relative lengths, bounded at 256 units.

- Expanded the live editor edge-to-edge and to the remaining viewport height.
  Removed the outer card and page gutters, merged toolbars, moved starting sounds
  into Help and the waveform into Playback details, and kept long-score scrolling
  inside CodeMirror with transport and file actions available.

- Simplified the live workspace's default copy: compact named starters, a shared
  score title, stable Help action, and concise state feedback. Consolidated
  editing, files/recovery, and playback-timing instructions in Help while keeping
  actionable errors and playback/save states visible.

- Refined inline melody editing into a compact, neutral, source-aligned contour.
  Pitch steps and the chromatic keyboard open on demand without losing source
  selection, edits, or shared Undo history.

- Embedded the drawable melody directly beneath its source phrase in the editor,
  sharing selected notes with the pitch controls and removing the separate
  workspace and phrase selector. The score toolbar can add a melody.
- Added source-bound pointer and keyboard contours with single-step Undo.
  Graphical edits preserve surrounding source, rhythmic weights, and effects;
  unsupported notation stays editable in code. Starting sounds are directly
  playable. A post-master waveform shows the main transport's actual output
  without claiming full-score note provenance.
  Draft recovery controls also retain focus if a queued disclosure event arrives
  after a user begins interacting with a saved snapshot.
  See the [experience and verification record](docs/development/2026-10-03-musical-experience.md).
- Reworked the browser live workspace around a text-first score, with cursor-scoped
  drum/note controls editing the same undo history, starter scores and explanations
  in Help, native modal Help on narrow screens, local draft persistence, and
  undoable plain-text import/export. Invalid edits retain accepted playback.
  Pattern controls follow the editor typography, with wrapping source steps,
  an inline pitch keyboard or direct drum choices, and no step-count captions.
  See the [workspace design and evidence](docs/development/2026-10-02-musical-workspace.md)
  for supported notation, research sources, and verification limits.
- Added a source-bound chromatic keyboard, octave browsing, and direct drum
  choices, replacing note/sound dropdowns. Numbered buttons select without
  starting audio. Melodic Rest sits beside Length; drum Rest stays in the sound
  grid. Numeric/flat spellings and exact prior source survive shared Undo.
  Play/Pause and history shortcuts work from the drawing and sound controls.
- Added live playback status separating the runtime transport, current Draft
  submission/acceptance, and pending musical-material transitions. Browser
  `player_mode` and `scheduler_cycle_position` expose primitive status on JS and
  wasm-gc without route handles. Musical position follows the piecewise clock
  across tempo changes, freezes while paused, and retains the completed run's
  endpoint after an Ended source update. Reordered receipts cannot roll back
  accepted source versions or overwrite a newer rejection.
  Status receipts now require `mode` and `cyclePosition`; deploy the UI, Worklet,
  and WASM together.
- Published the `PlaybackMode` value enum through the browser facade.
  MoonBit `player_mode()` now returns that enum instead of `Int`; compiled
  JS/wasm-gc mode codes remain `0`/`1`/`2`. Worklet status and receipts now carry
  string-valued `state` and `mode`; UI decoders reject legacy numeric messages.
  The browser policy permits reviewed semantic value types while keeping mutable
  route, pool, and scheduler state private.
  `browser` is now an export library with a facade-owned enum, allowing external
  MoonBit consumers to match its constructors without private imports.
- Simplified live status into playback information and actionable edit feedback.
  Pending parts remain explicit; internal version IDs and material counters move
  behind Technical details. Narrow screens retain usable editor space when the
  disclosure is expanded.
- Added origin-preserving pattern snapshots with checked epoch-qualified source
  IDs, explicit atom and resolved-reference constructors, immutable event origins,
  and exact-preserving control routing. General and exact document lowering now
  share the `Pat` kernels instead of separate provenance time calculations.
  Missing atom/reference attribution fails during exact lowering; voice scopes,
  material keys, periods, musical content policy, and random seeds are retained.
  This adds the compiler API, not editor highlighting or playback telemetry.
- Added `mini.Draft` with versioned atomic UTF-16 edit transactions, checked
  source lifetimes, partial atom/reference recognition through invalid drafts,
  and complete-path `locate_origin`. Same-text replacement, deletion/recreation,
  and broken-then-restored bindings never revive old identities. A missing
  declaration terminator makes later reference bindings unavailable when it
  hides another declaration, even beyond the partial parser's depth limit.
- Added immutable `PlaybackInput` and `PreparedPlayback`: tracked patterns
  compile with exact origins; songs and explicit text inputs retain runtime-only
  capability. Source tracking is bounded to 8192 UTF-16 code units and current
  live facts, without per-spelling lifetime history.
- Connected the live editor's persistent Draft to immutable playback submissions.
  Schema-1 wire validation checks complete source witnesses before admission;
  malformed tracked inputs never fall back to untracked text. Receipts echo the
  submitted draft version, and stale replies cannot overwrite newer diagnostics.
  Automatic updates keep one request in flight and only the latest unsent input;
  manual Update/Restart remain immediate. Exact origins survive scheduler
  material transitions. Playback observations and highlighting remain separate.
- Added exact `Tempo::span_for_samples` conversion through the scheduler clock;
  browser repeat admission no longer reconstructs tempo arithmetic.
- Added the opt-in `@moondsp/browser/audio` entry point with `AudioPower`,
  `PoweredAudio`, and typed setup/end results. MoonBit owns gesture-time
  admission, cancellation, retained cleanup, processor failure observation,
  and replacement ordering; the root `GraphEngine` API remains caller-owned.
  The browser tarball includes the generated JS-target ownership core.
  Generation tasks use MoonBit structured concurrency and typed internal
  completions; JS promises remain at public/browser boundaries. Native error
  identity and cause are preserved across realms, including iframe errors.

- Added explicit Mini `.lpf(hz, resonance?)` and `.hpf(hz, resonance?)`
  controls and connected them, together with `.gain(n)`, to browser note and
  chord voices. Each filter accepts an optional independent resonance/Q value;
  omitting it keeps the `0.707` template default. Low-pass and high-pass filters
  run before the envelope so release completion still reaches exact silence;
  drum templates retain their authored level and filter shape.

- Added retained browser `EngineExit` results and independently cancellable
  `engine.wait({ signal })` observers. Fatal processor errors notify observers
  without another command; normal shutdown and cleanup cannot erase an earlier
  failure. Close acknowledgement has a configurable 5000ms default deadline
  with forced local release on timeout.
- Added the separate JS-target MoonBit `dowdiness/moondsp-browser-host` module,
  pinned to `async@0.21.3`, with `EngineLifetime`, cancellable waits, protected
  close results, and native error/cause identity preservation. DSP/Wasm imports
  and render callbacks are unchanged. Browser tests exercise real Worklet
  lifetime, cancellation, structured errors, and task-group cleanup ordering.
- Added `~` rests to quoted sound, note, and chord notation, plus `.gate(n)`
  for tempo-relative note lengths from 0 through 1 without moving onsets.
- Added live Examples for an overlay groove and a 20-second grouping comparison,
  demonstrating `+` layers and parenthesized transforms with playable Mini scores.
- Added `examples/basic-synth`, with a framework-independent core plus vanilla
  TypeScript and Svelte 5/Vite UI adapters for the same monophonic C4–C5
  instrument. It provides volume and low-pass cutoff controls, release tails, a
  single Power on / Power off control, asset-error recovery, active/held-note
  feedback, bounded keyboard navigation, touch scrolling, and desktop keycaps.
  Both adapters import only the public browser package and use the same shared
  audio owner, graph, keyboard reducer, styles, package lock, and browser
  lifetime scenarios. The Svelte adapter replaces selector configuration and
  manual DOM projection with declarative state, events, and keyed piano markup.
- Added named graph parameters to the browser facade: descriptions can declare
  finite initial values and supported scalar fields can reference them;
  `MountedGraph.setParams()` updates shared targets atomically. Both synth
  adapters use named `volume` and `cutoff` updates while retaining raw atomic note
  frequency/gate batches.
- Added `npm run pack:browser` to build a local `@moondsp/browser` tarball
  containing matching JS, TypeScript declarations, Worklet, Wasm, and license.
  Consumers can build and deploy either adapter without a MoonBit toolchain.
- Added transactional `MountedGraph::apply_controls` and browser
  `applyControls`, plus ADSR, biquad, and multiply browser node descriptions.
  Invalid batches reject without partial mutation; gate-off releases an
  envelope without pausing its graph.
- Added a host-independent MoonBit `GraphEngine` with typed `MountedGraph`
  capabilities, checked errors, independent engine instances, and mono mixing.
  It consumes canonical `Array[DspNode]` values through the existing compiler.
  The browser graph API and standalone `web/graph-example.html` use this engine
  through a thin WASM adapter; graph decoding and lifecycle policy live in MoonBit.
- Added creation-only `AbortSignal` support to the external graph engine.
  Cancellation preserves the caller's context and reports `ABORTED` with the
  original reason. Late initialization cannot publish an abandoned engine.
  Context closure now settles pending initialization and graph commands, releases
  local resources, and lets an in-flight engine close finish without a reply.
- Added adjacent TypeScript declarations for the public graph engine, including
  readonly graph descriptions, discriminated node variants, lifecycle handles,
  creation options, and structured error codes. Added `npm run typecheck:graph`
  to validate consumer usage and rejected API shapes without changing runtime behavior.

### Changed

- The live editor's Playwright suite runs in Chromium, Firefox, and WebKit; CI
  runs one job per engine. Each run builds and serves its own end-to-end bundle,
  so tests need no prior `npm run build`. Firefox and WebKit need an audio
  device; CI and the orb setup provide a PulseAudio sink.
- Restructured the live note grid and structure strip as pure layouts that
  decide what a pointer hits, rendered through keyed SVG patching so elements
  keep their identity across renders. Pattern controls apply every source edit
  through one dispatch, Help's starting sounds and examples come from one
  catalogue (`web/live/src/examples.ts`), and phrase update status is derived
  from editor state.
- Reduced pattern-query allocation with immutable shared node-path tails,
  compilation-time leaf paths, rational identity fast paths, zero-offset event
  shifts, and reuse of contained time spans. Public interfaces, exact event
  origins, and PCM are unchanged. The measured dense 600-block case executes
  about 33% fewer Wasm GC construction instructions; queries are not yet
  allocation-free. See the [measurement summary](docs/performance/2026-10-02-pattern-allocation-summary.md#initial-batch).
- Precomputed sequence slot indices and exact bounds when constructing the
  pattern, reused its invariant `[0,1)` child-query span, and removed duplicate
  cycle-end arithmetic. Two reversed-order real AudioWorklet comparisons show
  another 10.2% reduction in V8 Wasm-stack allocation count and 11.7% in recorded
  bytes against the previous improvement. PCM, exact origins, and public
  interfaces remain unchanged; this is not an allocation-free or deadline
  guarantee. See the [follow-up findings](docs/performance/2026-10-02-pattern-allocation-summary.md#follow-up-loop).
- Aligned MoonBit sources with compiler warning rules: test package APIs are fully
  qualified, trait-implementation methods use explicit extensions, and unused
  package imports are removed. The browser facade explicitly exposes the
  `PlaybackMode` equality/debug methods; its ABI baseline now records them.
  CI now rejects compiler warnings across all targets before the JS test suite.
- **Breaking:** replaced `MiniAuthoringPipeline` with `mini.Draft`. Use
  `edit(EditTransaction)` or explicit `reset`, not full-text setters or
  separately supplied text/edit spans. The public accepted-document channel,
  reactive recomputation counters, and lowering-cache counters are removed;
  preparation is not playback acceptance. `Draft::new` can raise identity
  exhaustion, and `edit`/`reset` return explicit errors atomically.
- **Breaking:** `PatternDoc::every` and `PatternDoc::jux` now take
  `transform~ : TimeTransform` instead of `f~` pattern callbacks. Raw `Pat`
  callbacks remain supported. Removed `PatternSnapshotEvent::pattern_node`;
  scope consumers use `pattern_node_path()`, while exact source consumers use
  `EventWithOrigin::origin()`.
- Renamed graph lifecycle types to `GraphDocument`, `GraphDocumentError`,
  `AnalyzedGraph`, `Dsp`, and `StereoDsp`, including their hot-swap and topology
  controller wrappers. Removed the obsolete `GraphCompileError::InternalRejected`
  case; compilation now retains checked programs before constructing independent
  runtime instances.

  | Previous type | Replacement |
  |---|---|
  | `GraphTemplateDoc` | `GraphDocument` |
  | `GraphTemplateDocError` | `GraphDocumentError` |
  | `CompiledTemplate` | `AnalyzedGraph` |
  | `CompiledDsp` | `Dsp` |
  | `CompiledStereoDsp` | `StereoDsp` |
  | `CompiledDspHotSwap` | `DspHotSwap` |
  | `CompiledStereoDspHotSwap` | `StereoDspHotSwap` |
  | `CompiledDspTopologyController` | `DspTopologyController` |
  | `CompiledStereoDspTopologyController` | `StereoDspTopologyController` |

- Runtime control batches retain prepared per-node updates and adopt them once.
  `BoundVoicePool::apply_voices_controls_result` replaces the separate voice
  validation operation, preserving all-target atomicity and ordered diagnostics.
- Voice template admission retains its compiled graph for a slot or the next
  note instead of discarding it and compiling again during adoption.
- Consolidated snapshot playback into `PatternScheduler::render_block` for dry
  stereo and `render_block_with_send` for dry stereo plus effect send, backed
  by one block-processing implementation. Removed the pattern/song-specific
  rendering aliases and migrated callers. Preserved the base implementation's
  separate send buffer arguments and removed redundant caller-side route
  clearing. This is an API simplification, not a measured speedup over the base.

- Bounded live Player source admission by text size, syntax depth, Euclidean
  steps, arrangement occurrences, and conservative event/work expansion.
  Admission covers future callback branches and full-cycle sequence queries;
  over-budget edits preserve the accepted song and transport. The shipped
  musical examples remain supported; these limits are not a real-time guarantee.
- Made live audio initialization cancellable, with one five-second deadline
  across resume, WASM loading, compilation, module loading, and readiness.
  Startup Pause and close abort pending work and await partial-resource cleanup;
  late native completions cannot activate an obsolete graph or replace a newer run.
- Migrated both basic-synth adapters to `AudioPower`; their shared core retains
  only UI state, graph commands, settings, and stale-note protection. Package
  lifecycle assertions now live in direct public-API browser tests.

- Both synth adapters observe engine termination, report processor failure
  immediately, and treat caller context closure as normal shutdown. Cleanup
  closes the engine as a whole instead of issuing commands to a potentially dead Worklet.
- Both synth adapters use a discriminated lifecycle state and one resource owner
  across partial initialization, a complete session, and retirement. Commands
  serialize per session; cleanup bypasses pending commands, and stale work
  cannot publish into a replacement session.
- Both synth adapters have one Power on / Power off button, with no separate Start,
  Stop notes, or Retry controls. Power on admits audio in the user gesture and
  completes suspended mounting and playback automatically. Power off cancels
  startup or releases the active session; automatic note-release safety remains.
- Updated browser documentation with Wasm synchronization in the demo startup
  commands, packed-package reinstall steps, JS-host lifetime navigation, and
  the public `EngineExit` and `GraphEngineWaitOptions` types. README performance
  claims now distinguish measured sine-kernel allocation removal from
  whole-audio-thread and hard-real-time guarantees.

- Named the asynchronous JavaScript/TypeScript engine factory `GraphEngine`,
  matching the MoonBit public type. Call it as `await GraphEngine({ context })`;
  the same import also names the returned engine's TypeScript type.

- Changed the external graph lifecycle to `engine.mount(graph)`,
  mounted-graph `play()` / `pause()` / `unmount()`, and `engine.close()`,
  without legacy aliases. Concurrent and repeated unmount calls share a
  result; unmounting rejects playback immediately. The browser adapter's
  builder ABI is replaced with JSON input/error transport and explicit engine
  initialization/close. The pre-playback-only mounting restriction remains.

- Added native `Pat[A] + Pat[A]` and Mini `+` overlays with transparent grouping
  parentheses and method-chain precedence, including live editor grammar and
  highlighting.
- Normalized raw overlays in the pattern core while preserving event order,
  duplicates, and opaque transform queries. Separated content identity from
  playback occurrence metadata and authored source ancestry.
- Preserved known material clocks across overlay regrouping while refreshing
  source provenance. Mini references now keep use-site identity across
  definition edits; document reuse checks input revisions instead of assuming
  stable IDs imply unchanged content.
- Resolved Mini references retain declaration witnesses (compiled bodies and
  binding-name spans), preserving strict declaration validation and diagnostic
  precedence while exact lowering checks source binding endpoints.
- Documented the dedicated live scheduler and compiled/demo worklet roles,
  asset synchronization, and separate automated-rendering/listening workflows.
  Live Playwright tests can opt into Chromium virtual audio output with
  `MOONDSP_VIRTUAL_AUDIO=1`; default device selection and runtime ABI are unchanged.
- Updated `dowdiness/incr` from `0.9.0` to `0.15.1`. Mini authoring now uses
  explicit Draft transactions instead of reactive text backdating; the
  incremental value-trait integration remains in `pattern`.
- Updated `PatternDoc`'s incr integration to use the closed monotonic
  `Revision` API while preserving full identity-revision comparison for
  backdating and fingerprint-collision safety.
- Simplified playback internals with source-bound materials, explicit waiting
  and transition states, and shared raw/sourced entry traversal. Public
  interfaces, reserved replacement timing, and event output are unchanged.
- Redesigned live editor playback around parsed tempo/source/request values,
  a closed lifecycle state union, and session capabilities.
  DOM callbacks submit intent and render a projection; one wire decoder reports
  malformed messages explicitly. Stop/Retry invalidate retired-session replies.
- Named live audio session operations explicitly: `openSession`, `submitScore`,
  `requestTempoChange`, and `fadeIn`. `SessionCommandResult` distinguishes
  `issued` from `session-expired`; issuing a command does not acknowledge DSP
  acceptance. Session opening and closing return `OpenSessionResult` and
  `CloseSessionResult`.
- Changed `set_scheduler_bpm` to return success/rejection status and added
  `scheduler_bpm` for authoritative effective tempo. Worklet tempo commands now
  require a revision and return correlated success/error acknowledgements;
  score receipts include effective tempo and the processed tempo revision.
  MoonBit rendering and next-entry timing remain unchanged.
- Application admission now returns `2` when starting/restarting is required,
  distinct from ordinary rejection (`1`). Playback error receipts carry
  structured `recovery`; editor behavior no longer depends on diagnostic wording.
  The nonediting tempo field state is named `displaying`, not `synced`.

### Removed

- Removed the live editor's `?audioMode=compiled` demo and its telemetry and
  scheduler-timing URL switches. The live editor always plays through the
  scheduler worklet; `processor.js` remains for the other demos but is no longer
  copied into the live app.
- Production builds of the live editor no longer expose
  `window.__moondspEngine`; only the end-to-end build (`npm run build:e2e`) that
  the tests use sets it.
- Removed the ambiguous Mini `.cutoff(hz)` method and pattern `s_cutoff`
  constructor. Use `.lpf(hz, resonance?)` / `s_lpf` for low-pass control or
  `.hpf(hz, resonance?)` / `s_hpf` for high-pass control.

### Fixed

- Preserve separate browser-session recovery copies before shared score writes,
  including page-exit saves. Overlapping tab saves can no longer destroy the
  overwritten draft: Saved drafts restores either copy with Undo support.
  Recovery-write failures leave the shared score untouched; confirmed deletion
  of an older checkpoint cannot remove a newer save from another tab.

- Prevented an untouched stale browser tab from overwriting a newer saved score
  on exit. Conflicting edits retain the local draft and remain downloadable,
  with a warning instead of silently replacing another tab's saved work.
- Isolated browser pattern-control keys from the code editor: pitch-menu arrows
  no longer move the source selection, and Escape returns to the retained
  selection for continued typing. Shared Undo/Redo and playback shortcuts remain
  available from the controls.
- Prepared exact event origins during pattern compilation instead of extending
  them in reference query callbacks. Context-aware cache reuse preserves
  distinct reference uses and retained snapshots without changing public APIs.
  This removes the identified query-time origin allocations, not all rendering
  allocations; cold compilation costs increase for shared reference paths.
  A measured follow-up keeps the first cached variant directly accessible and
  indexes additional contexts, retaining full identity checks on hash collisions.
  Large reference sets prepare faster; small cases can be slightly slower.
- Kept the strict cookbook parser check compatible with MoonBit v0.10.14:
  identity, pattern, song, and Draft types now explicitly expose their
  existing trait methods, and Mini parser tests use qualified package calls.
  Validation still rejects warnings; runtime behavior is unchanged.
- Restored the mono/stereo single-control prepare/commit path without creating
  a one-element batch. The native release probe records 4 allocations per update
  instead of 7, with retained-batch allocation counts unchanged; this is not an
  allocation-free control API claim. See the
  [measurement summary](docs/performance/2026-09-20-dsp-and-authoring-summary.md#graph-control).
- Run MoonBit target-matrix tests and boundary checks for pull requests against
  any base branch, including stacked PRs and PR base changes.
- Preserve the browser demo's first DSP telemetry across asynchronous startup:
  initialization silence no longer consumes the first-block report or its
  warmup counters, so legitimate delay startup samples remain observable.
- Fixed topology-crossfade state aliasing: old and replacement graphs now own
  independent oscillator, noise, envelope, filter, and delay histories.
  Replacement envelope/delay settings are retained; delay capacity changes
  and deletion batches retain their existing fresh-state policy.
- Topology edits now carry their old-to-new node correspondence with the result;
  rewiring a gain's signal input preserves its envelope input.
- Kept source lifetimes independent from parsing success: surviving atoms and
  uniquely proven references remain locatable through unrelated syntax errors,
  while retained playback inputs keep their original immutable witnesses.
  Exact and general atom lowering now retain identical material entry keys.
- Reject unterminated Mini block comments without publishing a valid prefix, and
  share comment scanning between parsing and playback admission so `/* // */`
  cannot hide excessive nesting. Bounded recursive descent now checks depth
  before descending as well.
- Route the legacy demo BPM slider through the current Player controller and
  reflect accepted tempo in both its label and range input, including fractional
  source tempos.
- Reject source or accumulated retained material state above 256 entries per
  browser route. All route clocks, deadlines, and reconciled states are checked
  before installation; rejection preserves playback and Restart can recover
  retained capacity. Source counts include future song occurrences.
- Document the removed scheduler validators/snapshot queries and browser
  prepare/apply tokens with explicit migration paths. Add generated admission
  consistency coverage and opt-in actual-AudioWorklet measurements; measured
  owner updates can still exceed one audio quantum.

- Player now rejects repeated arrangements shorter than one audio block at the
  accepted tempo, including source and demo tempo edits, instead of allowing
  unbounded repetition splitting during rendering. Finite song endpoints are
  checked before source publication or transport/voice reset.
- Canceling initial Player startup no longer sends Pause to an Empty song or
  displays a false error. Closing waits for pending initialization and session
  cleanup, and reopening waits for that retirement to complete.

- The live syntax reference is embedded from `docs/mini-notation.md` at build time,
  with automatic reloads during development and stacked syntax/description pairs
  that remain readable in the narrow help sidebar.
- Corrected implicit song placement help to use the latest end of all preceding
  parts, with regression coverage for out-of-order explicit placements.
- Corrected the browser help: gain and cutoff controls are parsed but are not
  connected to the current browser instruments.
- Removed per-sample scratch allocations from Wasm-GC sine oscillators while
  preserving the existing coefficients, floating-point evaluation order, and
  phase-wrap behavior. Public DSP APIs and other target implementations are unchanged.
- Fixed the external graph example getting stuck after unmount failure. Cleanup
  now attempts each resource independently, preserves the original error, and
  restores the controls so another graph can be mounted.
- Added public graph API type checking to browser CI after the existing
  web/live dependency installation.

- Unified external graph-engine error precedence: closing/closed engines and
  closed contexts reject new requests with `ENGINE_CLOSED`, even after playback.
  Native initialization failures now use `INITIALIZATION_FAILED` and preserve
  the original exception as `cause`. Added browser regressions for these errors,
  pause/resume phase preservation, and immediate rejection during unmount.

- Made concurrent browser graph-engine close calls share one completion promise,
  preventing spurious `ENGINE_CLOSED` rejections and closing admission as soon
  as shutdown starts.

- Fixed overlay content comparison depending on subgroup names, nested material
  boundaries, or named silence. Content normalization is now independent of
  playback scopes, without flattening opaque queries or removing playback
  placeholders.
- Preserved uncommitted live-editor BPM input across unrelated playback replies,
  while retaining normalization on Enter or blur.
- Prevented stale tempo acknowledgements from undoing newer edits. Runtime
  rounding and song tempo below the manual input minimum are reflected in the
  editor; contextual tempo rejection restores the effective BPM and reports
  the error without stopping playback.
- Kept graph failure handling active through Stop, suspension, and resume.
  Faulty graphs are discarded, interrupted opens complete with failure, and
  delayed close/resume completions cannot overwrite failure or Retry.
  Retired audio session commands now return `session-expired` without changing output
  or posting commands to a later playback run.
- Fixed authored Euclid playback dropping notes from stacked child patterns.
  Its sourced query now follows the single canonical Euclid entry while
  preserving every child's note timing and authored path.

## [0.6.0] - 2026-09-12

This release advances moondsp from its browser audio proof into a live
pattern-and-song authoring environment, adds the native CLAP prototype, and
hardens the graph, scheduler, browser, and incremental-authoring boundaries.

### Breaking changes

- Consolidated the Mini `PatternDoc` reuse helpers into optional arguments:
  replace `parse_doc_reusing(input, previous)` with
  `parse_doc(input, previous=Some(previous))`, and replace
  `parse_snapshot_reusing(input, previous)` with
  `parse_snapshot(input, previous=Some(previous))`.
- Replaced the browser eval/parse-and-set/update playback entry points and
  separate pattern/song input and error buffers with a shared input buffer,
  token-returning `prepare_pattern_input` / `prepare_song_input`,
  `apply_prepared_playback`, `discard_prepared_playback`, and
  `restart_playback`. Worklet hosts now use `apply-score` with an explicit
  continue/restart policy or `restart-playback`; no compatibility aliases
  remain.
- Removed the legacy browser facade route shell types `SoundPool`,
  `SchedulerRouteSelector`, and `SchedulerRoute`. Runtime routing remains
  behind the browser worklet exports.
- Removed the graph package's accidental DSP facade re-exports. Import DSP
  types, traits, and helpers from `dowdiness/moondsp/dsp` or the root
  `dowdiness/moondsp` facade instead of `dowdiness/moondsp/graph`.
- Replaced scheduler `AffectedVoiceTarget`, `AffectedVoicePolicy`, and
  `AffectedVoiceEditScope` with separate `PatternVoiceScope` /
  `SongVoiceScope` selectors and explicit `ActiveVoiceEffect` operations.
  Retune now requires a non-empty `VoiceControlBatch`; preserve behavior is
  snapshot queuing without an active-voice effect.
- Renamed scheduler `PlaybackEditOutcome` to `ActiveVoiceEffectOutcome`,
  `controlled_voice_count` to `retuned_voice_count`, and
  `removed_active_note_count` to `detached_note_count`. Detachment counts
  scheduler note records, not destroyed pool voices; Release tails may continue
  sounding. Effect behavior is unchanged; no compatibility aliases remain.

### Added

- Added browser live song playback with explicit Pattern/Song modes, global
  BPM handling, multiline song authoring, inline parse diagnostics, and
  last-good playback on invalid edits.
- Added immutable named pattern definitions with `let name = expression;` for
  reuse from both pattern and song inputs. Name resolution preserves authoring
  structure, event provenance, and dependency-aware lowering-cache reuse.
- Added prepared live edits that preserve playback position by default, apply
  changed material at its next entry, acknowledge success after the committed
  block renders, and provide an explicit restart path.
- Added independent synth-note envelopes, expanded musical examples, and a
  shared stereo room-reverb bus across synth and drum routes.
- Added Strudel-style `$:` stack lines, note-name and chord parsing, and editor
  highlighting, completion, and help for the new Mini notation.
- Added `MiniAuthoringPipeline`, an `incr`-backed text → `PatternDoc` →
  snapshot pipeline with stable token and node identities, persistent lowering
  reuse, source-edit-span realignment, compute diagnostics, and an
  `AcceptedDerived` last-good document channel across parse failures.
- Added `MiniDocBuilder` as the semantic `PatternDoc` construction surface used
  by Loom/CST evaluation, plus ADRs and parity evidence for a future
  production authoring-parser decision. The shipping authoring path remains
  whole-source `MiniAuthoringPipeline`.
- Added structural equality for `DspNode` and `CompiledTemplate`, result-typed
  `CompiledDsp::compile_result` / `CompiledStereoDsp::compile_result`
  diagnostics, and documented external DSL lowering and editor-preview
  boundaries.
- Added typed voice mutation APIs:
  `VoicePool::note_off_result`, `VoicePool::set_voice_pan_result`,
  `BoundVoicePool::note_off_result`, `BoundVoicePool::kill_result`, and
  `BoundVoicePool::set_voice_pan_result`.
- Added browser facade/worklet ABI documentation, generated ABI baseline
  checks, and stable parse/control result-code and error-message transport.
- Added a native CLAP synth prototype with official CLAP 1.2.8 headers, Linux
  and Windows builds, validator and dlopen/process smoke tests, a generated
  MoonBit bridge-symbol guard, timestamped note/parameter processing, and a
  verified Bitwig Studio 6.0.6 load on Windows 11. CLAP support remains
  prototype-only pending broader real-host coverage.

### Changed

- Migrated the root manifest from `moon.mod.json` to `moon.mod`, updated
  `moonbitlang/quickcheck` to `0.14.0`, and advanced `dowdiness/incr` to
  `0.9.0`.
- Extracted graph, scheduler, and browser implementation packages behind their
  existing facades. The canonical graph boundary remains
  `Array[DspNode]` → `CompiledTemplate::analyze` → runtime compilation.
- Tightened browser playback-host helper exposure so package-local probes no
  longer leak host-owned pools, schedulers, or buffers.
- Simplified the live editor to one Play/Stop transport and moved complete,
  playable examples ahead of concise reference help.
- Unified scheduler provenance and edit execution around typed voice origins.
  Pattern origins carry a non-empty authored path; song origins carry
  occurrence, section, and layer identity. Snapshot effect calls preflight all
  retunes and queue replacement only after the effect succeeds.

### Deprecated

- Deprecated the Bool-returning voice-control compatibility wrappers
  `VoicePool::note_off`, `VoicePool::set_voice_pan`,
  `BoundVoicePool::note_off`, `BoundVoicePool::kill`, and
  `BoundVoicePool::set_voice_pan`. Use the corresponding `*_result` methods to
  preserve `VoiceControlError` rejection details.

### Fixed

- Stabilized browser synth playback and added page-thread/AudioWorklet
  comparison probes for scheduler, voice-pool, and waveform paths. Production
  playback retains the Triangle fallback while issue #212's affected-Windows
  real-time A/B investigation remains open.
- Preserved current playback through valid live score edits and invalid
  intermediate text instead of implicitly restarting or tearing down audio.
- Preserved runtime-updatable `Gain` and `Clip` nodes through constant folding
  so authoring-index controls and bindings retain their parameter semantics
  while pure arithmetic subgraphs can still fold.

### Performance

- Added cross-target external-authoring benchmarks and dated snapshots for
  valid, diagnostic, and realistic graph shapes; the measurements did not
  justify an early-cutoff optimization.
- Measured AudioWorklet preparation separately from render-quantum processing
  and kept parsing, projection, and snapshot preparation outside the audio
  callback.
- Eliminated audited allocations from steady CLAP render, note/release, MIDI,
  transport, all-notes-off, and active-parameter event paths.

## [0.5.1] - 2026-05-20

### Added

- Mini notation now accepts `.cutoff(f)` method chains such as
  `s("bd").cutoff(200)`, lowering through the existing `ControlMap` and
  `merge_control` path in both runtime parsing and PatternDoc parsing.
- Mini notation now accepts `.gain(g)` and `.pan(p)` method chains with the
  same runtime and PatternDoc lowering path as `.cutoff(f)`.

## [0.5.0] - 2026-05-20

### Breaking changes

- **`AudioBuffer::as_fixed_array` has been removed.** The method exposed
  the buffer's internal storage directly, letting callers bypass the
  `AudioBuffer` write methods and any validation attached to them.

  **Migration:** use `AudioBuffer::all` / `AudioBuffer::any` for
  predicate-style scans, or use `length` + `get` for indexed reads.
  Use `AudioBuffer::adopt` only when an explicit zero-copy shared-storage
  contract is required.

- **`AudioBuffer::new` (and `AudioBuffer::AudioBuffer`) now defensively
  copies its argument.** Previously, the constructor stored the caller's
  `FixedArray` by reference, so the buffer and the source array shared
  storage in both directions: writes to the source appeared in the
  buffer, and writes through `AudioBuffer::set` / `AudioBuffer::fill`
  mutated the source. Both directions are now decoupled.

  **Migration:** callers that depended on the shared-storage behavior
  should replace `AudioBuffer::new(arr)` with `AudioBuffer::adopt(arr)`.
  See the constructor docstrings in `dsp/buffer.mbt` for the full
  contract on both forms.

- **`AudioBuffer` now normalizes non-finite samples on MoonBit-owned
  writes.** Values written through `AudioBuffer::new`, `AudioBuffer::filled`,
  `AudioBuffer::fill`, and `AudioBuffer::set` convert `NaN`, `+Inf`, and
  `-Inf` to `0.0`; finite values, including values outside `[-1, 1]`, pass
  through unchanged. `AudioBuffer::adopt` remains the explicit zero-copy
  bypass for retained source-handle mutation, though writes through
  `buf.set(...)` and `buf.fill(...)` on an adopted buffer still normalize.

### Added

- `AudioBuffer::all((Double) -> Bool raise?) -> Bool raise?` and
  `AudioBuffer::any((Double) -> Bool raise?) -> Bool raise?` — predicate
  scans over buffer samples with `raise?` parity to the underlying
  collection helpers.

- `AudioBuffer::adopt(FixedArray[Double]) -> AudioBuffer` — explicit
  zero-copy adoption for FFI / SharedArrayBuffer–style buffer bridging.
  The buffer and the source array share storage; mutations through the
  retained source handle bypass any future write-time validation by
  design.

## [0.4.0] - 2026-05-18

This release bundles two breaking refactors of the graph public API plus
a `dsp` package visibility tightening:

1. **Graph runtime exchange boundary is now `CompiledTemplate`.**
   `Array[DspNode]` remains the *authoring* exchange type; `CompiledTemplate`
   is the *runtime* exchange type, produced by the single canonical crossing
   `CompiledTemplate::analyze`. See
   ADR-0010 for
   the contract and `scripts/check-public-boundary.sh` for enforcement.
2. **Runtime graph control API is now `Result`-typed.** Across all six
   `Compiled*` wrapper types in the graph package and the
   `GraphControllable` trait, every control method (`gate_on`, `gate_off`,
   `set_param`, `apply_control`, `apply_controls`, `queue_swap`,
   `queue_topology_edit`, `queue_topology_edits`) returns
   `Result[Unit, ErrorType]` with a specific rejection reason. The
   `_result` suffix is gone from these graph control methods:
   `apply_control_result` is now `apply_control`, etc. This closes the
   silent-failure footgun class addressed previously by `BoundVoicePool`
   (see
   `docs/superpowers/specs/archive/2026-05-11-bound-voice-pool-design.md`),
   where `ignore(...)` on a Bool control return swallowed the rejection
   reason and let stale-template errors propagate unnoticed. (Note:
   `BoundVoicePool::apply_voice_control_result` / `_controls_result` /
   `validate_voice_controls_result` in the `voice/` package keep their
   suffix; that surface is unchanged by this release and will be
   harmonized in a follow-up.)
3. **`dsp` package visibility tightening.** `EnvStage` enum tightened from
   `pub(all)` to `pub`; `ChannelSpec` trait tightened from `pub(open)` to
   `pub`. External `is EnvStage::X` pattern matching continues to work;
   external variant construction and external `ChannelSpec` impls are
   no longer permitted. See "Breaking changes — `dsp` visibility
   tightening" below. (Also in this release, but non-breaking: a
   per-block-constant hoisting pass on `Adsr::process` and
   `Oscillator::process_waveform` — see "Performance" below.)

### Migration — `CompiledTemplate` boundary

```moonbit
// Before (v0.3.x)
CompiledDsp::compile(nodes, ctx)
CompiledStereoDsp::compile(nodes, ctx)
VoicePool::new(nodes, ctx, max_voices=4)              // -> VoicePool?
VoicePool::set_template(pool, nodes)                  // -> Bool
BoundVoicePool::new(nodes, ctx, builder, max_voices=4)
BoundVoicePool::set_template(pool, nodes, builder)

// After (v0.4.0)
let template = CompiledTemplate::analyze(nodes)
CompiledDsp::compile(template, ctx)
CompiledStereoDsp::compile(template, ctx)
VoicePool::new(template, ctx, max_voices=4)           // -> Result[VoicePool, VoicePoolError]
VoicePool::set_template(pool, template)               // -> Result[Unit, VoicePoolError]
BoundVoicePool::new(template, ctx, builder, max_voices=4)
BoundVoicePool::set_template(pool, template, builder)
```

### Migration — Result-typed control API

```moonbit
// Before (v0.3.x)
let ok = compiled.gate_on(0)                          // -> Bool
let ok = compiled.set_param(1, GraphParamSlot::Value0, 0.5)  // -> Bool
let ok = compiled.apply_control(GraphControl::gate_on(0))    // -> Bool (via trait)
let ok = hot_swap.queue_swap(replacement)             // -> Bool
let ok = topology.queue_topology_edit(edit)           // -> Bool
// Result-typed peers were spelled with a `_result` suffix:
let r = compiled.gate_on_result(0)                    // -> Result[Unit, GraphControlError]

// After (v0.4.0)
let r = compiled.gate_on(0)                           // -> Result[Unit, GraphControlError]
let r = compiled.set_param(1, GraphParamSlot::Value0, 0.5)   // -> Result[Unit, GraphControlError]
let r = compiled.apply_control(GraphControl::gate_on(0))     // -> Result[Unit, GraphControlError]
let r = hot_swap.queue_swap(replacement)              // -> Result[Unit, HotSwapQueueError]
let r = topology.queue_topology_edit(edit)            // -> Result[Unit, GraphTopologyQueueError]
// The `_result`-suffixed methods are gone. Drop the suffix to get the same behavior.
```

Common assertion-rewrite patterns:

| Before                                              | After                                                        |
| --------------------------------------------------- | ------------------------------------------------------------ |
| `assert_true(x.gate_on(i))`                         | `assert_true(x.gate_on(i) is Ok(_))`                         |
| `assert_false(x.queue_swap(g))`                     | `assert_true(x.queue_swap(g) is Err(_))`                     |
| `if !x.apply_controls(params) { ... }`              | `if x.apply_controls(params) is Err(_) { ... }`              |
| `match x.gate_on_result(i) { ... }`                 | `match x.gate_on(i) { ... }` — drop the `_result` suffix     |
| `ignore(x.gate_on(i))` in production code           | `ignore(x.gate_on(i))` still type-checks, but consider whether swallowing the error is correct; in tests, prefer `is Ok(_)`; in benchmarks where success is required, `.unwrap()` |

### Breaking changes — `CompiledTemplate` boundary

- **`CompiledDsp::compile(Array[DspNode], DspContext)` removed.**
  `compile_template` renamed to `compile(CompiledTemplate, DspContext)`.
  Same for `CompiledStereoDsp`.
- **`VoicePool::new` and `set_template` now take `CompiledTemplate` and
  return `Result[..., VoicePoolError]`.** Variants: `InvalidMaxVoices`,
  `OrphanAdsr`, `CompileRejected`. Mirrors `BoundVoicePoolError` minus
  `Binding(...)`.
- **`BoundVoicePool::new` and `set_template` now take `CompiledTemplate`.**
  Return shape (`Result[..., BoundVoicePoolError]`) unchanged.
- **`optimize_graph` is now package-private.** Use
  `CompiledTemplate::analyze` instead — it runs constant folding and
  dead-node elimination exactly once and produces the runtime boundary
  type in one step. Removed from the root facade re-export list.

### Breaking changes — Result-typed control API

- **Bool-returning control methods deleted on `CompiledDsp` and
  `CompiledStereoDsp`** (`gate_on`, `gate_off`, `set_param`,
  `apply_control`, `apply_controls`). The previously-named `_result` peers
  absorb those names and return `Result[Unit, GraphControlError]`.
- **Bool-returning `queue_swap` deleted on `CompiledDspHotSwap` and
  `CompiledStereoDspHotSwap`.** `queue_swap_result` is renamed
  `queue_swap` and returns `Result[Unit, HotSwapQueueError]`. The other
  control methods (`gate_on`, `gate_off`, `set_param`, `apply_control`,
  `apply_controls`) on these types had no Bool peer — they are renamed
  (suffix dropped) but no API was deleted.
- **Bool-returning `queue_topology_edit` / `queue_topology_edits` deleted
  on `CompiledDspTopologyController` and
  `CompiledStereoDspTopologyController`.** `_result` peers absorb those
  names and return `Result[Unit, GraphTopologyQueueError]`. Other control
  methods are renamed (no Bool peers existed).
- **`GraphControllable` trait now returns `Result[Unit, GraphControlError]`**
  from both `apply_control` and `apply_controls`. The trait was also
  tightened from `pub(open)` to `pub` in this release, sealing it against
  external impls; only the in-package `Compiled*` types implement it, and
  they have been updated.
- **All `*_result`-suffixed public methods on graph `Compiled*` types
  removed** (their behaviour is now the only behaviour, exposed without
  the suffix): `apply_control_result`, `apply_controls_result`,
  `validate_controls_result`, `gate_on_result`, `gate_off_result`,
  `set_param_result`, `queue_swap_result`, `queue_topology_edit_result`,
  `queue_topology_edits_result`. The `voice/` package's
  `BoundVoicePool::apply_voice_control_result` family is *not* part of
  this change and keeps its current names.
- Pure Bool queries on `Compiled*` types — `is_voice_finished` and
  `has_feedback_edges` — are intentionally kept; they are queries, not
  control operations. Other Bool-returning public APIs across the package
  (`node_accepts_slot`, `GraphTemplateDoc::contains_node` / `contains_retired_node`,
  trait methods on `NodeEditable` / `NodeFoldable` / `NodeStateful`,
  the module-level `is_finite`) are unaffected.

### Breaking changes — `dsp` visibility tightening

- **`EnvStage` enum tightened from `pub(all)` to `pub`.** External
  `is EnvStage::X` pattern matching continues to work per MoonBit
  access-control rules (`pub` types remain readable / destructurable from
  outside the package). External *construction* of `EnvStage` variants is
  no longer permitted; downstream code that needs an `EnvStage` value
  should read it from `Adsr::stage(self)`. No call site in the workspace
  constructed `EnvStage` variants externally.
- **`ChannelSpec` trait tightened from `pub(open)` to `pub`.** Only `Mono`
  and `Stereo` implement `ChannelSpec`, both inside `dsp/`. Downstream
  packages can no longer add their own `ChannelSpec` impls. The
  tagless-algebra traits (`ArithSym`, `DspSym`, `FilterSym`, `StereoSym`,
  `DelaySym`, `StereoFilterSym`, `StereoDelaySym`) stay `pub(open)` —
  alternate interpreters like `GraphBuilder` need them.

### Added

- `CompiledTemplate::adsr_authoring_indices(Self) -> FixedArray[Int]` —
  authoring indices of surviving ADSR nodes, used by `voice/` for
  note_on / note_off gating.
- `GraphBuilder::analyze(Self) -> CompiledTemplate` — sugar over
  `CompiledTemplate::analyze(builder.nodes())`.
- `BoundVoicePoolError::from_voice_pool(VoicePoolError) -> Self` —
  remaps a `VoicePoolError` into a `BoundVoicePoolError` for callers
  composing the two error types.
- `VoicePoolError` re-exported through the root `@moondsp` facade so
  consumers can pattern-match `VoicePool::new` Results ergonomically.

### Performance — `dsp` per-block hoisting

- **`Adsr::process` no longer re-validates `sample_rate` per sample.**
  Validation runs once at block entry; a new private `Adsr::tick_step`
  stepper assumes a finite positive `sample_rate` and is called directly
  inside the per-sample loop. The public `Adsr::tick(context)` retains
  its full validation contract for direct callers.
- **`Oscillator::process_waveform` hoists `freq_hz / sample_rate` out of
  the per-sample loop.** A new private
  `Oscillator::tick_step(waveform, phase_increment)` is called inside the
  loop, eliminating both per-sample validation and per-sample division.
  Added a guard on the quotient: the buffer is silenced if
  `phase_increment` is non-finite (e.g. `Double::MAX / Double::MIN_POSITIVE`
  → `Inf`), matching dsp's existing fill-0-on-invalid pattern. The
  block-processing path (`process_waveform`) is now safe against
  pathological quotients that would previously NaN-poison the oscillator
  phase. Direct callers of `tick_waveform` still need to validate the
  quotient themselves; that path is unchanged in this release.
- Replaced the magic literal `6.283185307179586` with `2.0 * @math.PI` in
  `sample_for_phase`, matching the convention in `filter.mbt` and
  `pan.mbt`.

### Carve-outs (NOT migrated — see ADR-0010 § Boundary exceptions)

The following public APIs keep `Array[DspNode]` in their signatures by
design. Each is enforced by an allowlist entry in
`scripts/check-public-boundary.sh`.

- `CompiledTemplate::analyze(Array[DspNode])` — the canonical authoring
  → runtime crossing; the entire migration is built around this entry
  point.
- `replay(Array[DspNode])` — pre-optimize debug / round-trip.
- `CompiledDspTopologyController::from_nodes(Array, ctx, crossfade?)` and
  `CompiledStereoDspTopologyController::from_nodes(...)` — edit-as-you-go
  composites.
- `GraphBuilder::nodes`, `GraphTemplateDoc::nodes` — authoring /
  inspection accessors.
- `GraphTemplateDoc::from_nodes`, `::insert_chain` — authoring artifact
  construction.
- `GraphIndexMap::insert_chain`, `GraphTopologyEdit::InsertChain` (and
  constructor) — authoring payloads.

### Internal

- `voice/` internal storage migrated from `Array[DspNode]` snapshots to
  `FixedArray[Int]` ADSR-authoring-index snapshots. The PR-2 pinning
  tests (`voice/voice_pinning_test.mbt`) pin the public outcome of
  `VoicePool::new` and `set_template` across the migration.
- Added `scripts/check-public-boundary.sh` and
  `.github/workflows/boundary-check.yml` enforcing ADR-0010 carve-outs
  in CI.

## [0.3.1] - 2026-05-17

### Added

- **`PatternScheduler::bpm()` read accessor.** Restores public read access
  to the current tempo after v0.3.0 privatized the `bpm` field. The
  accessor returns the sanitized value (NaN/Inf rejected, clamped to
  ≥1.0 at construction and `set_bpm`). Symmetric with the existing
  `sample_counter()` reader; non-breaking.

## [0.3.0] - 2026-05-16

### Breaking changes

- **`DspNode::delay`, `DspNode::stereo_delay`, `DspNode::envelope_gain` now
  require labelled arguments.** Each of these constructors takes two `Int`
  positions for distinct roles (input source vs delay-buffer capacity;
  input signal vs envelope modulator) where order is silently flippable.
  New signatures (label names match the existing parameter names — no
  rename, no defaults changed):
  - `DspNode::delay(input~, max_delay_samples~, delay_samples?, feedback?)`
  - `DspNode::stereo_delay(input~, max_delay_samples~, delay_samples?, feedback?)`
  - `DspNode::envelope_gain(input~, envelope~, amount~)`
- **`PatternScheduler` struct fields are now private.** The fields `bpm`,
  `sample_counter`, `ctx`, `active_notes`, and `mapper` were exposed as
  public on the struct, allowing external readers (and external writers
  for the `mut` ones) to bypass the scheduler's invariants. They are now
  `priv`. Purpose-built observation remains through methods
  (`sample_counter`, `current_block`, `active_note_count`,
  `active_note_source`, `active_note_matches`); BPM changes go through
  `set_bpm`. Direct reads of `bpm`, `ctx`, `mapper`, and the backing
  `active_notes` array are no longer public API. (A `PatternScheduler::bpm()`
  read accessor lands in v0.3.1.)
- **`NodeSpanning`, `NodeFoldable`, `NodeStateful`, `NodeEditable` traits
  removed from the public `@moondsp` facade.** These are graph-internal
  implementation-detail traits (used to classify `DspNode` variants
  during compile/optimize/edit). They had no documented external
  consumers and the trait surface itself remains usable inside
  `@dowdiness/moondsp/graph` for internal extension.

### Changed

- **Constructors migrated to canonical `Type::Type` form** across the
  codebase (v0.9.2 toolchain alignment; 30 `#alias(new)` shims total,
  of which 21 are public constructor aliases in the generated
  interfaces). Old `Type::new(…)` call sites continue to work via the
  shims — no migration required for consumers, but new code should
  prefer the canonical form (`Adsr::Adsr(...)`,
  `DspContext::DspContext(...)`, `Rational::Rational(...)`, etc.).

## [0.2.0] - 2026-05-16

### Breaking changes

- **`PatternScheduler::new` signature** — the `bindings~ : ControlBindingMap`
  parameter was removed. `BoundVoicePool` now owns the binding map and is
  passed to scheduler block-processing methods in place of the raw
  `VoicePool`. Migrate by constructing a `BoundVoicePool` from your pool
  plus bindings and replacing `pool` arguments to `process_block`,
  `process_events`, and `expire_notes` with the bound pool.
- **Positional-to-labelled DSP/browser helper arguments** — to surface
  ordering mistakes at compile time, the following calls now require
  labelled arguments instead of positional ones: `Oscillator::process`,
  `Oscillator::process_waveform`, `Oscillator::tick`,
  `Oscillator::tick_waveform`, `Gain::process`, `Clip::process`,
  `Pan::process`, `DspNode::stereo_gain`, `DspNode::stereo_clip`,
  `DspNode::stereo_biquad`, `DemoSource::tick_source`, browser `tick`,
  browser `tick_source`, and the matching `browser_test` shims.
- **Public struct field/raw-constructor abstraction** — several DSP/graph
  structs no longer expose raw fields or internal constructors as part of
  the public surface. Affected types include state fields on `Adsr`,
  `AudioBuffer`, `Biquad`, `DelayLine`, `DspContext`, `Noise`,
  `Oscillator`, `ParamSmoother`; dummy unit fields on `Gain`, `Clip`,
  `Mix`, `Pan`; raw `DspNode` and `GraphControl` fields and internal
  constructors; `GraphBuilder` and `ControlBindingBuilder` internals; and
  `PatternScheduler.bindings`. Use the public constructors (`DspNode::adsr`,
  `Gain::new`, etc.) and accessor methods (`DspNode::kind`, `input0`,
  `value0`, …) instead of field access.

### Removed

- **`pattern.ControlMap::inner`** — was marked `#deprecated` in `v0.1.0`;
  use `ControlMap::entries`, `each`, `get`, `set`, `merge`, `single`, or
  `empty` instead.

### Added

- **Mini-notation grammar extensions:**
  - **Top-level `stack(p1, p2, ...)` primitive** (#20) — combine independent
    patterns at the expression level, including cross-source mixes like
    `stack(s("bd sd"), note("60 64"))`. Each argument is a full expression,
    so per-arg method chains and result method chains both work. Closes
    the gap that previously forced layer-stacking inside a single notation
    string (which can't mix `s` and `note`).
  - **Euclidean rhythms** (#15) — `s("bd(3,8)")` and `s("bd(3,8,2)")` for
    pulses, steps, and rotation.
  - **Step operators `*n` / `/n`** (#18) — in-slot replication and stretch
    (`s("bd*4")`, `s("bd/2")`).
  - **`degradeBy(p)` method, `every(n, f)` method, `?` step operator** (#17)
    — probabilistic event drop, periodic transformations, and per-step
    50% drop with deterministic seeding.
  - **`.jux(f)` method** (#19) — Strudel-style stereo split with `f`
    applied to the right channel only.
- **Drum sounds:** `cp` (clap, MIDI 39) and `oh` (open hi-hat, MIDI 46),
  with synthesis templates and per-sound routing (#21).
- **Live-coding REPL** (#12) — `web/live/` Strudel-style editor surface
  with CodeMirror 6, debounced eval, inline parse-error squiggles via
  the canopy adapter, and a "kept last good" recovery model. Includes
  runtime-error teardown coverage (#14), design-system overhaul
  (typography, tokens, motion, a11y), and a mini-notation cheatsheet
  sidebar.
- **Live REPL autocomplete + syntax highlighting** (#23) — context-aware
  completions across four cursor positions: top-level functions
  (`s`, `note`, `stack`), method chain (`.fast` / `.slow` / `.rev` /
  `.degradeBy` / `.every` / `.jux`), drum names inside `s("…")`, and
  callbacks inside `jux(…)` / `every(_, …)`. Backed by a small Lezer
  grammar for the outer surface; the inner mini-notation stays opaque
  to keep the wasm-side parser the single source of truth. Includes
  default syntax highlighting and bracket auto-pairing.
- **Phase 6 identity groundwork** — new dependency-free `identity/` package
  with typed stable IDs, `Revision`, and revision comparison plus ordered
  aggregation helpers; `song/` now supports explicit occurrence IDs, stable-ID
  lookup, and ID-preserving tests across reordering and section length changes.
- **Phase 6 pattern authoring groundwork** — `pattern/` now has an
  identity-bearing authoring document with private node storage, revisioned
  edits, stable node lookup helpers, and lowering back to the existing runtime
  pattern query model. Aggregate pattern documents derive their revision from
  an ordered child-revision mix so changed child content invalidates parent
  snapshots. The authoring layer covers the runtime pattern operations,
  including filtering, Euclidean rhythms, degradation, periodic transforms,
  stereo split, and control-map merging.
- **Phase 6 pattern lowering cache** — lowering reuse keyed by stable node
  identity, a private subtree token, and full revision equality, with
  per-node revision metadata inside authoring storage. Editing one child
  invalidates that child and its ancestors while sibling lowerings are
  reused; divergent edits forked from the same base document do not alias
  cache entries.
- **Phase 6 mini-notation stable-ID reconciliation** (#36) — deterministic
  `PatternNodeId` assignment for parsed mini atoms, combinators, sequences,
  stacks, and method chains. New `parse_doc`, `parse_doc_reusing`,
  `parse_snapshot`, and `parse_snapshot_reusing` entry points expose mini
  output through `PatternDoc` / `PatternSnapshot` while preserving the
  existing `parse` API. `PatternDoc::subdoc` lets reconciliation reuse
  unchanged parsed subtrees so whitespace-only and unaffected-token
  reparses hit the lowering cache.
- **Phase 6 graph identity mapping** (#37) — new `GraphTemplateDoc` owns
  stable `GraphNodeId` authoring IDs, graph nodes, revisions, and a
  retired-ID set; `GraphIndexMap` maps stable IDs to existing graph
  indices and builds existing `GraphControl`, `ControlBindingBuilder`, and
  `GraphTopologyEdit` values at API boundaries. Document edits preserve
  IDs across replacements/rewires, append for inserts, compact for
  deletes, and reject reuse of retired IDs in the same document. The root
  `@moondsp` facade re-exports `GraphNodeId`, `Revision`, and
  `StableIdError` for documented facade consumers.
- **`song/` package — long-form arrangement layer** — new `song/` package
  introduces `Section`, `SectionBody` / `SectionLayer`, `SectionPatch`,
  and `Song` / `SongPart` as the long-form arrangement layer between the
  pattern engine and the scheduler, before the explicit-start ranges and
  identity-bearing authoring docs land in the entries below.
- **Sample-time scheduler note expiry** — scheduler note expiry switched
  from a tick counter to sample time via `PerformanceTime`,
  `cycle_to_sample`, and `expire_notes_at`, so already-active notes keep
  stable gate-off sample times across tempo changes.
- **Phase 6 song authoring** — explicit-start layout ranges with
  gaps/overlaps and `Song::occurrences_at` / `occurrences_intersecting`
  point and range lookup (#38); `Song::gap_spans` plus `Song::fill_gaps`
  for derived boundary fills that preserve existing IDs (#39); song
  mini-notation (`parse_song`, `section`, `part`, `part_id`, `fill`) over
  the existing pattern mini surface (#40); `TimeScope` rate transforms
  (`at_rate`, `fast`, `slow`) routed through both `Song::query` and
  direct section playback (#41); secondary indexes for occurrence name,
  stable ID, start time, and end time, preserving authoring-order overlap
  semantics (#42); identity-preserving section/layer authoring with
  display rename stability and revision boundaries (#43); and an
  identity-preserving song layout authoring model that survives rename,
  insertion, removal, reorder, explicit-start, and section-length edits
  (#44).
- **Phase 6 scheduler snapshot swap and edit orchestration** —
  block-boundary snapshot swap (`PatternScheduler::queue_pattern_snapshot`
  + `process_snapshot_block`) with let-ring across silent replacements
  and coalescing of multiple staged snapshots (#35); shared pattern/song
  snapshot staging with whole-document and layout-scoped revision tokens
  plus authored source provenance on active notes (#45); affected-voice
  selectors targeting pattern node, section, layer, occurrence, or
  combined identities, with explicit preserve / release / immediate-stop
  policies and authored provenance on sourced snapshot queries (#46);
  `AffectedVoiceEditScope` and
  `PatternScheduler::apply_affected_voice_policy_for_edit` mapping
  pattern-node / occurrence / section / section-bounded layer edits to
  affected-voice targets (#47); unified
  `PatternScheduler::queue_playback_snapshot_edit` plus
  pattern/song-specific wrappers that stage replacement and apply the
  selected policy together (#48); active-voice live-control batches with
  preflighted all-or-nothing rejection on invalid controls and
  stale-handle rejection (#49); and live-control changes integrated into edit
  application so successful edits report both live-controlled voice count
  and scheduler-owned active-note removals (#50).
- **Scheduler edit orchestration documentation** (#51) — `scheduler/`
  ships a checked-markdown README example walking the public edit
  orchestration workflow from a sourced active pattern snapshot through
  replacement staging, affected-voice policy, optional live-control
  changes, and outcome counts. The example is run as part of package
  checks so future API drift fails the build.

### Changed

- Drum names cheatsheet trimmed to only the implemented sounds
  (`bd, sd, hh, cp, oh`); `cb`/`rim`/`tom` removed pending real
  synthesis design.
- DSP/browser demo helper APIs now label the remaining ambiguity-prone
  `Oscillator::process`, `DemoSource::tick_source`, `tick`, and
  `tick_source` parameters.
- Topology queue diagnostics now report
  `InvalidEdit(index, reason)` with stable `GraphTopologyEditError` reasons
  instead of only the failing batch index.
- `BoundVoicePool` now owns template validation and `ControlBindingMap`
  lifetime, so `PatternScheduler` no longer carries stale bindings.
- Graph control, hot-swap queue, topology queue, and runtime-control
  wrappers now provide `Result`-typed companion APIs
  (`GraphControlError`, `HotSwapQueueError`, `GraphTopologyQueueError`)
  on the mono and stereo paths so callers can observe errors instead of
  silently dropping invalid operations. The existing `Bool`-returning
  helpers remain for compatibility. Browser graph queue/control paths
  expose last-error string/code helpers while preserving the boolean
  wasm ABI.

### Fixed

- Feedback-recurrence Playwright flake — replaced fixed-sequence guard
  with polling for actual convergence band, removing CI runner timing
  dependence.

## [0.1.0] - 2026-04-22

First public release. MoonBit DSP audio engine covering Phases 0–5 of the
Salat Engine roadmap: AudioWorklet proof, DSP primitives, compiled graph
runtime, polyphonic voice pool, pattern engine, and a pattern-to-DSP
scheduler with mini-notation support.

### Added

- **DSP primitives** (`dsp/`) — sine/saw/square/triangle oscillators, white
  noise, ADSR envelopes, biquad filters (LPF/HPF/BPF), delay lines with
  feedback, gain, mix, hard clip, equal-power pan, and parameter smoothing.
  Primitive `process` methods and the compiled-graph per-sample render
  loop are zero-allocation; allocation paths (graph/voice instantiation,
  graph rebuild and topology/hot-swap setup, scheduler pattern query and
  control resolution, browser scheduler routing, debug validation,
  browser telemetry) live outside that loop.
- **Compiled graph runtime** (`graph/`) — declare signal graphs as `DspNode`
  arrays, compile to topologically sorted execution plans, process
  context-sized blocks (the browser AudioWorklet path uses 128-sample
  render quanta at 48 kHz). Hot-swap via equal-power crossfade, runtime
  topology editing (insert/delete/replace), control binding with
  orphan-binding detection, and mono-to-stereo routing.
- **Stereo graph path** — `CompiledStereoDsp` carries terminal-stereo
  graphs (`Mono → Pan → stereo post-processing → StereoOutput`), with
  `StereoGain`/`StereoClip`/`StereoBiquad`/`StereoDelay` post-processing
  nodes, `StereoMixDown` for fold-down, and parallel hot-swap and
  topology controllers (`CompiledStereoDspHotSwap`,
  `CompiledStereoDspTopologyController`).
- **Feedback graphs** — automatic `z^-1` back-edge insertion via a
  self-register model. Direct self-feedback, multiple simultaneous
  back-edges, and mixed-shape feedback (mono back-edges through `Pan`
  into terminal stereo) all compile to bounded recurrences.
- **Finally Tagless DSP algebra** — the same graph definition serves as a
  concrete AST for optimization and a trait-driven interpretation for
  extensibility.
- **Polyphonic voice pool** (`voice/`) — 32+ simultaneous voices with
  priority stealing (idle > oldest releasing > oldest active),
  generation-tagged handles, two-stage silence detection, per-voice
  equal-power pan.
- **Pattern engine** (`pattern/`) — standalone package built on rational
  time arcs with nine combinators (`silence`, `pure`, `fast`, `slow`,
  `rev`, `sequence`, `stack`, `every`, `filter_map`) producing events
  over `ControlMap`. Zero dependency on the DSP layers.
- **Mini-notation parser** (`mini/`) — text-to-pattern compiler
  (`s("bd sd hh sd").fast(2)`, `note("60 64 67")`), producing
  `Pat[ControlMap]`.
- **Pattern → DSP scheduler** (`scheduler/`) — drives `VoicePool` from a
  `Pat[ControlMap]`. Each event triggers `note_on` with control values
  resolved through a `ControlBindingMap`, and schedules the matching
  `note_off` from the event's end time.
- **Browser AudioWorklet integration** (`browser/`) — wasm-gc build with
  multi-pool drum routing and a Playwright-tested end-to-end path.
- **Facade re-export** — the top-level `dowdiness/moondsp` module
  re-exports the core DSP/graph/voice surface via `pub using` from `@dsp`,
  `@graph`, and `@voice`, so consumers write `@moondsp.X` for primitives,
  the compiled graph runtime, and the voice pool. The higher-level
  `pattern/`, `mini/`, `scheduler/`, and `browser/` packages are imported
  directly under their canonical paths.
- **Test suite** — 573 MoonBit tests across DSP, graph, voice, pattern,
  mini, and scheduler, plus a separate Playwright browser-integration
  suite (`npm run test:browser`).

### Notes

- This is the first tagged release. The library was previously developed
  under the name `mdsp`; all consumer-facing identifiers now use `moondsp`.
- **Labelled constructor arguments**: five constructors take labelled
  arguments at the call site to make intent explicit and surface ordering
  mistakes at compile time (ms vs. s on ADSR times, sample-rate vs.
  block-size on `DspContext`, cutoff vs. Q on biquad):
  `DspContext::new(sample_rate~, block_size~)`,
  `Adsr::new(attack_ms~, decay_ms~, sustain~, release_ms~)`,
  `DspNode::adsr(attack_ms~, decay_ms~, sustain~, release_ms~)`,
  `DspNode::biquad(input~, mode~, cutoff_hz~, q~)`,
  `Oscillator::process(..., freq_hz~)`. The corresponding trait methods
  (`DspSym::adsr`, `FilterSym::biquad`) remain positional for now.
- The `moondsp-browser-tools` npm workspace is `private: true` and exists
  only to host Playwright tests for the browser demo.

[Unreleased]: https://github.com/dowdiness/moondsp/compare/v0.6.0...HEAD
[0.6.0]: https://github.com/dowdiness/moondsp/compare/v0.5.1...v0.6.0
[0.5.1]: https://github.com/dowdiness/moondsp/releases/tag/v0.5.1
[0.5.0]: https://github.com/dowdiness/moondsp/releases/tag/v0.5.0
[0.4.0]: https://github.com/dowdiness/moondsp/releases/tag/v0.4.0
[0.3.1]: https://github.com/dowdiness/moondsp/releases/tag/v0.3.1
[0.3.0]: https://github.com/dowdiness/moondsp/releases/tag/v0.3.0
[0.2.0]: https://github.com/dowdiness/moondsp/releases/tag/v0.2.0
[0.1.0]: https://github.com/dowdiness/moondsp/releases/tag/v0.1.0
