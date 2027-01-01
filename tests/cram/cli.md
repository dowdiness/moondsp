# The `moondsp` command line

```mooncram
$ moondsp() { main.exe "$@"; }
```

```mooncram
$ cd "$TESTDIR/../.."
```

Errors name files in the test's own directory, which moves. This runs a
command, keeps its status, and shows that directory as `TMP`.

```mooncram
$ shown() { "$@" >"$TMPDIR/shown" 2>&1; code=$?; sed "s|$TMPDIR|TMP|g" "$TMPDIR/shown"; return $code; }
```

## Help and version

Without a score, the command says how it is used and what a score can play.

```mooncram
$ moondsp --help | head -n 46
Usage: moondsp [options] <score>

Say what is wrong with a score, how near it is to the limits of live playback, and how it sounds. Nothing is played aloud.

Arguments:
  score  A file, or - for standard input. A samples.json beside it (for -, in the current directory) adds your own samples.

Options:
  -h, --help           Show help information.
  -V, --version        Show version information.
  --loop               Write one pass of a score that repeats, to be played over and over: what rings past its end is heard at its start. Without it, files hold what the report describes, with its ring.
  -o <file>            Write the sound (.wav, 16-bit stereo at 48 kHz) or its notes (.jsonl). Repeatable.
  --cycles <from..to>  Measure and write only these cycles, as 16..32, as they sound in the whole score. The report has the cycles of each part.
  --compare <old>      Also say what changed in the sound from this older version of the score, or from - for standard input. Both use the same samples.json.
  --normalize <dB>     Scale the WAV to this peak, from -90 to 0. Without it, a sound above 0 dB is not written.

Examples:
  echo 'bpm(96); s("bd hh sd hh").room(0.3) + note("c2 ~ g2 ~").s("bass").gain(0.4)' | moondsp -
  moondsp song.mini -o song.wav -o notes.jsonl
  moondsp loop.mini --loop --normalize -1 -o loop.wav
  moondsp song.mini --cycles 16..32
  moondsp song.mini --compare old.mini

A score can define a sound, whose inputs are then methods:
  sound reed(pitch, open = 900) { output 0.3 * saw(pitch).lpf(open); } note("c3 g3").s("reed").open("400 2000")

More: docs/mini-notation.md, and for sounds docs/sound-notation.md, in
https://github.com/dowdiness/moondsp

The exit status is 2 for a refused score and 1 for any other failure.

Patterns. a + b plays both, and let name = a; gives one a name for later:
  s("sounds")        play drums, instruments and samples by name, each at its own pitch
  note("notes")      play pitches (melody, bass line): note names or MIDI numbers
  chord("chords")    play chords by name (harmony)
  silence()          play nothing (rest, pause)
  stack(pattern, …)  play patterns together, as a + b does (layers)
  cat(pattern, …)    play patterns in turn, one cycle each, or as many as the number before one says (fill, phrase, arrangement)

Inside the quotes, with any names in place of these:
  bd sd        one after the other: the steps share the cycle evenly
  ~            a rest
  [bd sd]      several steps in the time of one
  <bd sd>      one step per cycle, in turn
  bd, hh*4     at the same time
  bd*2         play it 2 times within its step
```

```mooncram
$ moondsp | cmp - <(moondsp -h) && moondsp | cmp - <(moondsp --help)
```

```mooncram
$ moondsp --version
moondsp 0.6.0
```

## The report

The first part is known before anything is played: what the score is, warnings
about its text, and how near it is to each limit of live playback. The nearest
limit is explained: where the score spends the most, and on what. From half of
the limit on, the report also shows how each call along the heaviest single pattern
changes the count, and how to make room.

A limit counts what the score spends in its most demanding audio block, but
`text`, `parts`, `notation` and `compiled size` count the whole score. Some
rules have no share to report, such as a pattern that repeats only after more
than 1024 cycles.

The rest is measured from playing the score.

```mooncram
$ moondsp examples/kalimba-garden.mini
A song of 40 cycles at 84 bpm.

It can be played live. The nearest limit is pattern work, at 29% (1046 of 3500), around cycle 28.
  The largest shares come from:
    keys in bloom (line 6)   4%
    keys in chops (line 6)   4%
    mbira in bloom (line 4)  3%
    beat in bloom (line 11)  3%
    beat in chops (line 11)  3%
  Other limits: nesting 28%, notes at once 17%, text 16%, note copies 13%, compiled size 12%.
  Under 10%: pattern lookups, pattern steps, notation, parts, control reads, time precision.

Played once, it lasts 114.3 s.
The sound peaks at -15.1 dB and never clips.
Its loudness is -34.0 LUFS, with a range of 5.4 LU and a true peak of -15.1 dBTP.

Part        Cycles  Level   Peak  Brightness  Notes/s
whole song   0..40  -37.3  -15.1     3918 Hz      8.0
p1  seed      0..4  -41.8  -21.8     5287 Hz      3.1
p2  grove    4..12  -37.8  -18.3     4755 Hz      5.8
p3  ground  12..20  -35.4  -15.5     3666 Hz      7.7
p4  chops   20..28  -38.0  -17.5     2350 Hz      9.5
p5  bloom   28..36  -35.4  -15.1     3618 Hz     13.3
p6  fade    36..40  -48.4  -20.7     4222 Hz      4.7

Line  Layer     Level  Brightness  Notes/s  Room  Delay  Plays in
   3  kal       -43.1     5042 Hz      2.6  0.30      -  p1 (-42.6), p2 (-42.6), p3 (-42.6), p5 (-42.6), p6 (-49.8)
   4  mbira     -40.2     4459 Hz      2.1  0.25      -  p2, p3, p5
   5  low       -49.7     5982 Hz      0.3     -      -  p1, p2
   6  keys      -54.0     1333 Hz      0.5  0.40      -  p2 (-53.7), p3 (-53.7), p4 (-53.7), p5 (-53.7), p6 (-56.7)
   7  bassline  -47.5      845 Hz      0.2     -      -  p3, p4, p5
   8  sparkle   -54.2     2096 Hz      2.8  0.50      -  p4 (-53.6), p5 (-53.6), p6 (-58.2)
   9  chop      -55.3      731 Hz      2.8     -      -  p4 (-52.3), p5 (-70.7)
  10  rewind    -50.0     4708 Hz      1.1     -      -  p4
  11  beat      -39.4     2294 Hz      2.1     -      -  p3, p4, p5

Levels are average (RMS) dB, where 0 is full scale.
Loudness is of all that was played, before --normalize, by ITU-R BS.1770 and EBU Tech 3342.
Layers are measured only while their parts play, before room, delay and master.
A layer includes any lets it uses, so layers can overlap.

The samples it plays.
The part from .. to is what .begin and .end take. Played backwards, a note starts at .end:
set it one note's length after the start of that part, and no later than its end.
  kalimba_cs5  kalimba, C#5       2.0 s, loud from 0 to 0.23 (0.45 s), peak -1.0 dB
  mbira_b4     mbira, B4          2.5 s, loud from 0 to 0.14 (0.35 s), peak -1.0 dB
  mbira_fs5    mbira, F#5         2.0 s, loud from 0 to 0.35 (0.70 s), peak -1.0 dB
  mbira_e3     mbira, E3          3.0 s, loud from 0.01 to 0.31 (0.89 s), peak -1.0 dB
  piano_c4     grand piano, C4    10 s, loud from 0 to 0.12 (1.2 s), peak -4.0 dB
  piano_c2     grand piano, C2    12 s, loud from 0 to 0.34 (4.0 s), peak -5.6 dB
  piano_c6     grand piano, C6    6.0 s, loud from 0 to 0.06 (0.35 s), peak -1.0 dB
  upright_a4   upright piano, A4  8.0 s, loud from 0 to 0.08 (0.61 s), peak -8.0 dB
  kalimba_g5   kalimba, G5        1.5 s, loud from 0 to 0.11 (0.16 s), peak -1.0 dB
```

```mooncram
$ moondsp tests/cram/fixtures/two-layers.mini
A song of 2 cycles at 120 bpm.

It can be played live. The nearest limit is nesting, at 18% (12 of 64), in cycles 1..2.
  The largest share comes from keys in b (line 2).
  Under 10%: pattern work, text, notes at once, parts, note copies, compiled size, pattern lookups, pattern steps, notation, control reads, time precision.

Played once, it lasts 4.8 s, including 0.8 s of ringing.
The sound peaks at -14.3 dB and never clips.
Its loudness is -30.6 LUFS, with a range of 0.4 LU and a true peak of -14.3 dBTP.

Part        Cycles  Level   Peak  Brightness  Notes/s
whole song    0..2  -34.5  -14.3     1200 Hz      1.5
p1  a         0..1  -37.7  -18.7     1746 Hz      1.0
p2  b         1..2  -32.7  -14.3     1086 Hz      2.0

Line  Layer  Level  Brightness  Notes/s  Room  Delay  Plays in
   1  kick   -37.7     1746 Hz      1.0     -      -  every part
   2  keys   -34.6      923 Hz      1.0  0.30      -  p2

Levels are average (RMS) dB, where 0 is full scale.
Loudness is of all that was played, before --normalize, by ITU-R BS.1770 and EBU Tech 3342.
Layers are measured only while their parts play, before room, delay and master.
A layer includes any lets it uses, so layers can overlap.

The samples it plays.
The part from .. to is what .begin and .end take. Played backwards, a note starts at .end:
set it one note's length after the start of that part, and no later than its end.
  piano_c4  grand piano, C4  10 s, loud from 0 to 0.12 (1.2 s), peak -4.0 dB
```

```mooncram
$ echo 's("bd ~ sd ~").gain(1.5)' | moondsp -
A pattern at 120 bpm that repeats every cycle.
Warning at 1:16: gain 1.5 is above unity (1) and may clip

It can be played live. The nearest limit is nesting, at 10% (7 of 64).
  Under 10%: compiled size, notes at once, pattern work, note copies, text, pattern lookups, notation, pattern steps, control reads, time precision, parts.

Played once, it lasts 2.0 s.
The sound peaks at -9.2 dB and never clips.
Its loudness is -23.3 LUFS, with a true peak of -9.2 dBTP. It is too short or too quiet for a range.

Part           Cycles  Level  Peak  Brightness  Notes/s
whole pattern    0..1  -28.2  -9.2     1746 Hz      1.0

Line  Layer                     Level  Brightness  Notes/s  Room  Delay
   1  s("bd ~ sd ~").gain(1.5)  -28.2     1746 Hz      1.0     -      -

Levels are average (RMS) dB, where 0 is full scale.
Loudness is of all that was played, before --normalize, by ITU-R BS.1770 and EBU Tech 3342.
Layers are measured before room, delay and master.
A layer includes any lets it uses, so layers can overlap.
```

The averages, the brightness and the notes per second cover the cycles in the
table, without the ring. The peak and the loudness in the text above it
cover the whole sound. Loudness is what a listener and a streaming service go by: two songs with the same
LUFS are about as loud. The true peak can be above the peak, as it also counts the wave between two samples.
A part's row holds everything heard during it, including notes of overlapping
parts and the decay of earlier ones. A part is named by its display name, with
its `part_id` in brackets when that is another.

A layer is a used `let`, or a branch of a pattern, such as a `$:` line. One that
is the only use of a `let` is that `let`. In a song, `(rest)` holds the notes
outside every `let`. Each layer adds up its notes as the mix plays them, after
gain, pan, ducking and voice stealing, over the parts that use it. A part shows
the layer's level there only when it differs from another part's. Reverb, delay
and master belong to no layer. `Room` and `Delay` show how much the layer sends,
weighted by the energy of its notes.

Each argument of `stack` is a layer, and a limit names it as the table does.

```mooncram
$ printf 'stack(\n  s("bd"),\n  s("hh*64").ply(2)\n)\n' | moondsp - | grep -E 'share|^ +[23] ' | cut -c 1-50
  The largest share comes from s("hh*64").ply(2) (
   2  s("bd")            -33.5      123 Hz      0.
   3  s("hh*64").ply(2)  -23.6    11354 Hz     64.
```

A layer's line counts the lines of the sounds above it.

```mooncram
$ printf 'sound it() {\n  output decay(1);\n}\n$: s("it")\n$: s("bd")\n' | moondsp - | grep -A 2 '^Line' | cut -c 1-15
Line  Layer    
   4  s("it")  
   5  s("bd")  
```

A layer that makes no sound gives a warning. It follows the notes that a part
starts, for as long as they sound: a layer used in a part warns if none of
those notes exceeds -75 dBFS there. Indirect references and all-rest layers
count as used. A pattern is judged as one part. When only the first 8 cycles of
a longer pass are played, its layers are not judged. When no repeat was found, a
layer that has not started a note by then is not judged.

```mooncram
$ echo 'let muted = s("bd").gain(0); let unused = silence(); song(bpm(480), section("a", 1, muted), part("p", "a"))' | moondsp - | grep ^Warning
Warning at 1:5: muted makes no sound in part p
```

### How much is played

A song is played once, and a score that repeats for one pass. Then the sound
rings until it is silent, for at most a minute, and no new note starts.

```mooncram
$ moondsp examples/iter-and-ply.mini | grep -E 'repeats|^Played'
A pattern at 108 bpm that repeats every 4 cycles.
Played once, it lasts 10.5 s, including 1.6 s of ringing.
```

Changes that happen only once, such as a fade, come before the pass. They take
whole passes, so the last one starts where the loop does.

```mooncram
$ echo 'bpm(480); s("hh").slow(3).fadeIn(4)' | moondsp - | grep -E 'repeats|^Played|^whole' 
A pattern at 480 bpm that repeats every 3 cycles after 6 cycles of one-shot changes.
Played once, it lasts 4.5 s.
whole pattern    0..9  -46.3  -13.1    11393 Hz      0.7
```

When no repeat is found, or one pass with what comes before it is more than 8
cycles and three minutes, only 8 cycles are played.

```mooncram
$ echo 's("hh*8").degradeBy(0.5)' | moondsp - | grep -E 'repeat|^Only|^all' 
A pattern at 120 bpm with no repeat found.
Only its first 8 cycles were played, which last 16.0 s.
all played    0..8  -38.9  -13.1    11359 Hz      1.9
```

```mooncram
$ echo 'stack(s("bd").slow(33), s("hh").slow(35))' | moondsp - | grep -E 'repeat|^Only' 
A pattern at 120 bpm that repeats every 1155 cycles.
Only its first 8 cycles were played, which last 16.0 s.
```

A sound that would ring longer than a minute is cut there.

```mooncram
$ echo 'delay(4, 4, 0.95, 0); s("bd").delay(1)' | moondsp - | grep ^Played
Played once, it lasts 60.1 s, including 58.1 s of ringing that was still not over.
```

### The same score gives the same report

The report names no file, and says nothing of what was written, so two versions
of a score can be compared with `diff`. What was read and written goes to
standard error.

```mooncram
$ mkdir "$TMPDIR/copy" && cp tests/cram/fixtures/two-layers.mini "$TMPDIR/copy/song.mini"
```

```mooncram
$ moondsp tests/cram/fixtures/two-layers.mini > "$TMPDIR/one" && (cd "$TMPDIR/copy" && main.exe song.mini -o song.wav -o song.jsonl) | diff "$TMPDIR/one" -
```

```mooncram
$ (cd "$TMPDIR/copy" && main.exe song.mini -o song.wav -o song.jsonl 2>&1 >/dev/null)
song.mini -> song.wav, song.jsonl
```

A refusal names the file, for an editor to open.

## Refused scores

```mooncram
$ echo 'note("csaw.range(0,1)")' | moondsp -
-:1:8: The saw signal is inside the pattern quotes. Move it outside, for example: note("C4").lpf(saw.range(500, 3200))
[2]
```

```mooncram
$ echo 'note("cosine.range(0,1)")' | moondsp -
-:1:7: The cosine signal is inside the pattern quotes. Move it outside, for example: note("C4").lpf(cosine.range(500, 3200))
[2]
```

```mooncram
$ echo 's("bd").gain("sine")' | moondsp -
-:1:15: Remove the quotes around 'sine' to use it as a control signal.
  .gain(value)  volume (amp, level, velocity, louder, quieter, mute); 1 changes nothing, from 0 up
                as in s("bd*4") + s("hh*8").gain(0.4)
Run moondsp without a score for all that a score can say.
[2]
```

```mooncram
$ echo 's("bd").gain(" sine.range(0,1).slow(2) ")' | moondsp -
-:1:16: Remove the quotes around 'sine.range(0,1).slow(2)' to use it as a control signal.
  .gain(value)  volume (amp, level, velocity, louder, quieter, mute); 1 changes nothing, from 0 up
                as in s("bd*4") + s("hh*8").gain(0.4)
Run moondsp without a score for all that a score can say.
[2]
```

```mooncram
$ echo 's("bd").gain("sine.range(0,1) 0.5")' | moondsp -
-:1:15: expected number
  .gain(value)  volume (amp, level, velocity, louder, quieter, mute); 1 changes nothing, from 0 up
                as in s("bd*4") + s("hh*8").gain(0.4)
Run moondsp without a score for all that a score can say.
[2]
```

```mooncram
$ echo 'note("C4").gain(sine.ragne(0,1))' | moondsp -
-:1:22: unknown signal method 'ragne'; did you mean '.range'?
  .range(from, to)  move between these two values in place of 0 and 1 (depth, scale)
                    as in s("hh*8").pan(sine.range(-1, 1))
Run moondsp without a score for all that a score can say.
[2]
```

```mooncram
$ echo 'song(section("a",1,s("bd")),part("p","a")).repaet()' | moondsp -
-:1:44: unknown song method 'repaet'; did you mean '.repeat'?
  .repeat()  start the song again when it ends (loop)
             as in song(section("a", 1, s("bd*4")), part("p", "a")).repeat()
Run moondsp without a score for all that a score can say.
[2]
```

```mooncram
$ echo 'song(section("a",1,s("bd")),part("p","a")).wobble()' | moondsp -
-:1:44: unknown song method 'wobble'; use '.repeat'
  .repeat()  start the song again when it ends (loop)
             as in song(section("a", 1, s("bd*4")), part("p", "a")).repeat()
Run moondsp without a score for all that a score can say.
[2]
```

A word that is no name is looked for in what the methods are described with.

```mooncram
$ echo 's("bd*4").reverb(0.5)' | moondsp -
-:1:11: unknown method 'reverb'; did you mean '.room'?
  .room(value)  reverb: how much goes to the shared room (space, hall, wet), from 0 to 1
                as in s("bd*4") + s("~ sd").room(0.5)
Run moondsp without a score for all that a score can say.
[2]
```

A value that no voice can play is refused.

```mooncram
$ echo 's("bd").pan(-2)' | moondsp - | head -n 1
-:1:9: pan() expects a value from -1 to 1
```

```mooncram
$ echo 'note("C4").gian(0.5)' | moondsp -
-:1:12: unknown method 'gian'; did you mean '.gain'?
  .gain(value)  volume (amp, level, velocity, louder, quieter, mute); 1 changes nothing, from 0 up
                as in s("bd*4") + s("hh*8").gain(0.4)
Run moondsp without a score for all that a score can say.
[2]
```

```mooncram
$ echo 'note("C4").pf(500)' | moondsp -
-:1:12: unknown method 'pf'
What can stand here: fast, slow, late, early, fadeIn, fadeOut, gate, rev, iter, loopCycle, scramble, ply, transpose, degradeBy, lpf, hpf, vib, attack, hold, decay, sustain, release, gain, pan, room, delay, duck, param, begin, end, speed, slice, struct, loopAt, every, jux, off, superimpose, range, spacing, top, bass, rootless, voiceLead, arp, bassline, s.
Run moondsp without a score for all that a score can say.
[2]
```

```mooncram
$ echo 'note("[C4 [D4 E4]")' | moondsp -
-:1:7: This '[' starts a group. Add ']' after its last step.
[2]
```

```mooncram
$ for modifier in '*' '/' '@'; do echo "s(\"bd${modifier} sd\")" | moondsp -; done
-:1:6: Write the repeat count after '*'. Use *2 to play the step twice.
-:1:6: Write the slowdown factor after '/'. Use /2 to play the step at half speed.
-:1:6: Write the relative duration after '@'. Use @2 for twice the length of an unweighted step.
[2]
```

```mooncram
$ echo 'note("~ C#4Bb3D5")' | moondsp -
-:1:12: Separate these notes with spaces: C#4 Bb3 D5
[2]
```

```mooncram
$ moondsp tests/cram/fixtures/mistake.mini
tests/cram/fixtures/mistake.mini:2:33: The saw signal is inside the pattern quotes. Move it outside, for example: note("C4").lpf(saw.range(500, 3200))
[2]
```

```mooncram
$ moondsp tests/cram/fixtures/over-limit.mini
tests/cram/fixtures/over-limit.mini: section a is over the limit for notes at once (466 of 256, 182%) in cycles 0..4
  How it adds up along the heaviest single pattern:
    1:20  s("bd*256")                     5
          96 parts played in one block  466
  To make room, lower a *n, .ply or .fast, or play fewer layers together.
[2]
```

The refusal starts at the call that multiplies the count the most, and the steps show what each
call does to the count.

```mooncram
$ printf 'let g = s("hh*64").ply(12).fast(4).fast(8);\n$: g\n$: s("bd*4")\n' | moondsp -
-:1:35: the score is over the limit for notes at once (278 of 256, 108%)
  The largest shares come from:
    g (line 1)              107%
    s("bd*4") (line 3)  under 1%
  How it adds up along the heaviest single pattern:
     1:9  s("hh*64")             3
    1:19  .ply(12)              11
    1:27  .fast(4)              37
    1:35  .fast(8)             276
     2:4  2 patterns together  278
  To make room, lower a *n, .ply or .fast, or play fewer layers together.
[2]
```

```mooncram
$ python3 -c "print('s(\"bd\")' + ' ' * 9000)" | moondsp -
-: the score is over the limit for text (9008 of 8192, 109%)
  To make room, shorten the source.
[2]
```

An unknown name also lists the sounds that would do.

```mooncram
$ echo 'sound it() { output decay(1); } s("it ti")' | moondsp - | cut -c 1-70 | head -n 12
-:1:39: unknown sound name 'ti'
This score can use:
  Written above it: it
  Drums and instruments: bd, sd, cp, hh, oh, triangle, bass, pad, pluc
  Samples: ping, burst, piano_c2, piano_c4, piano_c6, upright_a4, mbir
```

## Files

`-o` writes the sound (`.wav`) or its notes (`.jsonl`), and can be repeated.
Without `--loop`, a file holds all that the report describes, with its ring. A
WAV is 16-bit stereo at 48000 Hz.

At 480 bpm a cycle lasts 24,000 frames. Two cycles play A and B. The muted kick,
the chord and a separate unison note all start together.

```mooncram
$ score=tests/cram/fixtures/onsets.mini; notes="$TMPDIR/notes.jsonl"; wav="$TMPDIR/mix.wav"
```

```mooncram
$ moondsp "$score" -o "$wav" -o "$notes" 2>/dev/null >"$TMPDIR/report" && python3 tests/cram/check-onsets.py "$notes" "$wav"
```

```mooncram
$ echo 's("piano_c4")' | moondsp - -o "$notes" >/dev/null 2>&1; cat "$notes"
{"seq":0,"sample":0,"seconds":0,"kind":"play","sound":"piano_c4","pitch":60,"note":"C4","part":null,"layers":[],"playback":{"duration_samples":96000,"duration_seconds":2,"gain":1,"pan":0,"slice":{"start":0,"end":1,"rate":1}}}
```

```mooncram
$ echo 'song(bpm(480), section("a", 2, s("bd*256")), part("p", "a"))' | moondsp - -o "$notes" -o "$TMPDIR/dense.wav" >/dev/null 2>&1 && python3 tests/cram/check-onsets.py "$notes" "$TMPDIR/dense.wav" dense
```

```mooncram
$ echo 'silence()' | moondsp - -o "$notes" >/dev/null 2>&1 && test -f "$notes" && test ! -s "$notes"
```

One file can be written without the other, and is the same.

```mooncram
$ cp "$wav" "$TMPDIR/both.wav" && moondsp "$score" -o "$wav" 2>/dev/null >/dev/null && cmp "$wav" "$TMPDIR/both.wav"
```

### A loop

`--loop` writes one pass of what repeats, as it sounds when the score has been
playing: what rings from the pass before is in it, and its end goes on where it
begins. The report is still that of the score played once, so what the file
holds is told on standard error.

```mooncram
$ echo 'bpm(480); s("bd hh").room(0.6)' > "$TMPDIR/loop.mini" && (cd "$TMPDIR" && main.exe loop.mini --loop -o loop.wav -o loop.jsonl 2>&1 >report-of-loop) && moondsp "$TMPDIR/loop.mini" | cmp - "$TMPDIR/report-of-loop"
The loop is one pass of 0.500 s, after 4 passes to settle. It peaks at -12.9 dB.
loop.mini -> loop.wav, loop.jsonl
```

One pass is 24,000 frames of 4 bytes, and holds the notes that start in it.

```mooncram
$ python3 -c 'import sys, wave; print(wave.open(sys.argv[1]).getparams()[:4])' "$TMPDIR/loop.wav"; wc -l < "$TMPDIR/loop.jsonl"
(2, 2, 48000, 24000)
2
```

```mooncram
$ echo 's("hh*8").degradeBy(0.5)' | moondsp - --loop -o "$TMPDIR/none.wav" 2>&1 >/dev/null
error: this score has no loop: no pass of it is played again the same way
[1]
```

```mooncram
$ echo 'song(section("a", 1, s("bd")), part("p", "a"))' | moondsp - --loop -o "$TMPDIR/none.wav" 2>&1 >/dev/null; test ! -e "$TMPDIR/none.wav"
error: this score has no loop: no pass of it is played again the same way
```

```mooncram
$ echo 's("bd")' | moondsp - --loop 2>&1
error: --loop says what a file holds: add -o with its name
[1]
```

### A range

`--cycles` takes what the report gives for a part. The range sounds as it does in the
whole score, so its row is the same.

```mooncram
$ echo 'let hat = s("hh*4"); song(bpm(480), section("a", 8, note("c3 ~ e3 ~").s("pad").release(2).slow(2)), section("b", 4, hat.room(0.5)), part("p", "a"), part("q", "b"))' > "$TMPDIR/range.mini"; moondsp "$TMPDIR/range.mini" | grep '^q ' > "$TMPDIR/row"; moondsp "$TMPDIR/range.mini" --cycles 8..12 | tee "$TMPDIR/range" | grep '^q ' | cmp - "$TMPDIR/row"; sed -n '/^Cycles/,/^   1/p' "$TMPDIR/range"
Cycles 8..12 last 2.0 s, and sound as they do in the whole score. All before them was played too, for what still sounds in them.
The sound peaks at -12.4 dB and never clips.
Its loudness is -26.0 LUFS, with a true peak of -12.2 dBTP. It is too short or too quiet for a range.

Part        Cycles  Level   Peak  Brightness  Notes/s
all played   8..12  -31.8  -12.4     9981 Hz      8.0
q  b         8..12  -31.8  -12.4     9981 Hz      8.0

Line  Layer  Level  Brightness  Notes/s  Room  Delay  Plays in
   1  hat    -32.7    11362 Hz      8.0  0.50      -  q
```

```mooncram
$ moondsp "$TMPDIR/range.mini" --cycles 17/2..10 -o "$TMPDIR/range.wav" -o "$TMPDIR/range.jsonl" >/dev/null 2>&1; python3 -c 'import sys, wave; print(wave.open(sys.argv[1]).getparams()[:4])' "$TMPDIR/range.wav"; wc -l < "$TMPDIR/range.jsonl"; grep -o '"seq":0,"sample":0' "$TMPDIR/range.jsonl"
(2, 2, 48000, 36000)
6
"seq":0,"sample":0
```

```mooncram
$ moondsp "$TMPDIR/range.mini" --cycles 8..13 2>&1 >/dev/null
error: the song has only 12 cycles
[1]
```

```mooncram
$ for range in 8 8..4 1.5..3; do moondsp missing.mini --cycles "$range" 2>&1; done
error: invalid value '8' for '--cycles': expected where to start and where to end, as in 0..8
error: invalid value '8..4' for '--cycles': expected where to start and where to end, as in 0..8
error: invalid value '1.5..3' for '--cycles': expected where to start and where to end, as in 0..8
[1]
```

```mooncram
$ moondsp missing.mini --cycles 0..4 --loop -o "$TMPDIR/none.wav" 2>&1
error: --loop writes what the score repeats, and --cycles what you choose: leave one out
[1]
```

## What changed

`--compare` takes an older version of the score. The report of the new version stays as
it is, and what the change did to the sound follows it.

```mooncram
$ sed 's/part("p5/part("p4b", "seed"), &/; s/^let mbira = .*/let mbira = note("[B4 F#5] E5 [C#5 B4] E5").s("mbira_b4 mbira_fs5").gain(0.45).pan(-0.3).room(0.25);/; s/chop.gain(0.12)/chop.gain(0.24)/' examples/kalimba-garden.mini > "$TMPDIR/new.mini"; moondsp "$TMPDIR/new.mini" > "$TMPDIR/alone"; moondsp "$TMPDIR/new.mini" --compare examples/kalimba-garden.mini > "$TMPDIR/both"; head -n "$(wc -l < "$TMPDIR/alone")" "$TMPDIR/both" | cmp - "$TMPDIR/alone"; sed -n '/^Compared with/,$p' "$TMPDIR/both"
Compared with the old version:

New part p4b (seed) at 28..32, -41.8 dB with kal, low.
Now 4 cycles later: p5, p6.
The whole song: 0.3 dB quieter (-37.6 dB, was -37.3); peak -15.1 dB.
0.2 dB quieter in p2; 0.1 dB quieter in p3, p5.
The same, sample for sample: p1.

mbira (line 4, edited): 0.2 dB louder in every part; 4 dB below the mix there; E5 instead of F#5 at 3/4; pan -0.3, was from -0.5 to 0.5; darker, 4209 Hz, was 4459 Hz.
chop (line 9): 6.0 dB louder in p5; 29 dB below the mix there.

As before, sample for sample: rewind (line 10).
As before, sample for sample, as far as that can be compared: kal (line 3), low (line 5), keys (line 6), bassline (line 7), sparkle (line 8), beat (line 11).

Layers are compared before effects, room, delay and master, and places of notes are fractions of a cycle.
```

The old version can come from standard input, as from `git show`. The samples beside the
new one are used for both.

```mooncram
$ sed 's/release(2)/release(1)/' "$TMPDIR/range.mini" | moondsp "$TMPDIR/range.mini" --cycles 0..8 --compare - | sed -n '/^Compared with/,$p'
Compared with the old version:

All played: 2.4 dB louder (-32.8 dB, was -35.2); peak -23.4 dB, was -24.4; apart from the level, what differs is 8 dB below it.
2.4 dB louder in p.

(rest): 2.4 dB louder in p; as loud as the mix there; apart from the level, what differs is 8 dB below it.

Layers are compared before effects, room, delay and master, and places of notes are fractions of a cycle.
What differs is the new sound without the old one, at the level where they are most alike.
```

```mooncram
$ moondsp - --compare - < "$TMPDIR/range.mini" 2>&1
error: the score and --compare cannot both be standard input: give one a file
[1]
```

A song and a pattern have nothing to compare.

```mooncram
$ echo 's("bd*4")' | moondsp "$TMPDIR/range.mini" --compare - 2>&1 | tail -n 1
error: a song cannot be compared with a pattern: one has parts and the other repeats
```

An old version that is refused stops the run before anything is played.

```mooncram
$ echo 's("bod")' | moondsp "$TMPDIR/range.mini" --compare - | head -n 1
-:1:4: unknown sound name 'bod'
```

```mooncram
$ cp "$TMPDIR/range.mini" "$TMPDIR/old.wav"; moondsp "$TMPDIR/range.mini" --compare "$TMPDIR/old.wav" -o "$TMPDIR/old.wav" 2>&1 | sed "s|$TMPDIR|TMP|g"
error: -o must differ from the input file: 'TMP/old.wav'
```

### How loud

A 16-bit file cannot hold a sound above 0 dB, so none is written. The report
says which parts are too loud, and the error how to go on.

```mooncram
$ echo 'song(bpm(480), section("a", 1, s("bd").gain(9)), section("b", 1, s("hh")), part("p", "a"), part("q", "b"))' > "$TMPDIR/hot.mini"; echo keep > "$TMPDIR/hot.wav"; moondsp "$TMPDIR/hot.mini" -o "$TMPDIR/hot.wav" -o "$TMPDIR/hot.jsonl" 2>&1 | grep -vE '^(It can| |$)' 
A song of 2 cycles at 480 bpm.
Warning at 1:40: gain 9 is above unity (1) and may clip
Played once, it lasts 1.0 s.
Warning: the sound goes 6.1 dB above full scale in p, in 2544 samples. Lower the gains.
The sound peaks at 6.1 dB.
Its loudness is -6.3 LUFS, with a true peak of 6.1 dBTP. It is too short or too quiet for a range.
Part        Cycles  Level   Peak  Brightness  Notes/s
whole song    0..2  -11.4    6.1     1465 Hz      2.0
p  a          0..1   -8.4    6.1      123 Hz      2.0
q  b          1..2  -38.7  -13.1    11469 Hz      2.0
Line  Layer   Level  Brightness  Notes/s  Room  Delay  Plays in
Levels are average (RMS) dB, where 0 is full scale.
Loudness is of all that was played, before --normalize, by ITU-R BS.1770 and EBU Tech 3342.
Layers are measured only while their parts play, before room, delay and master.
A layer includes any lets it uses, so layers can overlap.
(rest) is what sounds outside every let.
error: the WAV would go 6.1 dB above full scale, so nothing is written: lower the gains, or add --normalize -1
```

```mooncram
$ cat "$TMPDIR/hot.wav"; test ! -e "$TMPDIR/hot.jsonl"
keep
```

Its notes can be written, and so can the sound with `--normalize`. That scales
the WAV to a peak, and leaves the report as it is.

```mooncram
$ moondsp "$TMPDIR/hot.mini" -o "$TMPDIR/hot.jsonl" 2>/dev/null >"$TMPDIR/hot-report"; wc -l < "$TMPDIR/hot.jsonl"
2
```

```mooncram
$ moondsp "$TMPDIR/hot.mini" --normalize -6 -o "$TMPDIR/hot.wav" 2>/dev/null | cmp - "$TMPDIR/hot-report"
```

```mooncram
$ python3 -c 'import array, sys, wave; f = wave.open(sys.argv[1]); print(max(map(abs, array.array("h", f.readframes(f.getnframes())))))' "$TMPDIR/hot.wav"
16423
```

```mooncram
$ echo 'silence()' | moondsp - --normalize=-1 -o "$TMPDIR/hot.wav" 2>&1 >/dev/null
error: there is no sound to normalize
[1]
```

```mooncram
$ for db in 1 -90.5 loud; do moondsp missing.mini --normalize "$db" -o "$TMPDIR/hot.wav" 2>&1; done
error: invalid value '1' for '--normalize': expected a number of dB from -90 to 0
error: invalid value '-90.5' for '--normalize': expected a number of dB from -90 to 0
error: invalid value 'loud' for '--normalize': expected a number of dB from -90 to 0
[1]
```

```mooncram
$ moondsp missing.mini --normalize -1 -o notes.jsonl 2>&1
error: --normalize scales a WAV: add -o with a .wav file
[1]
```

### What may be replaced

A second run replaces both files. A run that fails before that leaves them as
they are.

```mooncram
$ moondsp "$score" -o "$wav" -o "$notes" >/dev/null 2>&1 && wc -l < "$notes" && cp "$notes" "$TMPDIR/kept.jsonl"
6
```

```mooncram
$ moondsp tests/cram/fixtures/mistake.mini -o "$notes" -o "$wav" >/dev/null; echo "$?" && cmp "$notes" "$TMPDIR/kept.jsonl" && cmp "$wav" "$TMPDIR/both.wav"
2
```

```mooncram
$ moondsp "$score" -o "$wav" -o "$notes" 2>/dev/null >/dev/full; echo "$?" && cmp "$notes" "$TMPDIR/kept.jsonl"
1
```

```mooncram
$ echo 's("bd*256")' | (trap '' XFSZ; ulimit -f 1; main.exe - -o "$TMPDIR/mix.wav" -o "$notes") 2>&1 >/dev/null | sed "s|$TMPDIR|TMP|"
error: cannot write 'TMP/mix.wav': File too large
```

```mooncram
$ cmp "$notes" "$TMPDIR/kept.jsonl" && cmp "$wav" "$TMPDIR/both.wav" && test -z "$(find "$TMPDIR" -name ".moondsp-*")"
```

Nothing that is read is ever replaced, and neither is a link or a directory.

```mooncram
$ cp "$score" "$TMPDIR/input.wav" && shown moondsp "$TMPDIR/input.wav" -o "$TMPDIR/input.wav"; cmp "$score" "$TMPDIR/input.wav"
error: -o must differ from the input file: 'TMP/input.wav'
```

```mooncram
$ ln -s "$TMPDIR/input.wav" "$TMPDIR/link.wav" && shown moondsp "$score" -o "$TMPDIR/link.wav"
error: -o cannot be a symbolic link: 'TMP/link.wav'
[1]
```

```mooncram
$ ln -s missing.jsonl "$TMPDIR/broken.jsonl" && shown moondsp "$score" -o "$TMPDIR/broken.jsonl"; test ! -e "$TMPDIR/missing.jsonl"
error: -o cannot be a symbolic link: 'TMP/broken.jsonl'
```

```mooncram
$ mkdir "$TMPDIR/folder.wav" && shown moondsp "$score" -o "$TMPDIR/folder.wav"
error: -o requires a writable regular file: 'TMP/folder.wav'
[1]
```

```mooncram
$ shown moondsp "$score" -o "$wav" -o "$TMPDIR/./mix.wav"
error: -o names one file twice: 'TMP/./mix.wav'
[1]
```

```mooncram
$ moondsp "$score" -o missing/song.wav 2>&1
error: cannot write 'missing/song.wav': No such file or directory
[1]
```

```mooncram
$ moondsp "$score" -o song.mp3 2>&1
error: -o 'song.mp3' must end in .wav (the sound) or .jsonl (its notes)
[1]
```

## Samples of your own

A `samples.json` beside the score names them, and the files are relative to it.
It is looked for in the current directory when the score is standard input.

```mooncram
$ mkdir "$TMPDIR/own" && cd "$TMPDIR/own" && cp "$TESTDIR/../../web/live/public/samples/vcsl/piano_c4.flac" voice.flac
```

```mooncram
$ echo '{"samples":[{"name":"breath","file":"voice.flac","root":"A4"},{"name":"air","file":"gone.flac","root":"C2"}]}' > samples.json && echo 's("breath")' > song.mini
```

```mooncram
$ moondsp song.mini -o notes.jsonl 2>&1 >/dev/null; cat notes.jsonl
samples: samples.json
song.mini -> notes.jsonl
{"seq":0,"sample":0,"seconds":0,"kind":"play","sound":"breath","pitch":69,"note":"A4","part":null,"layers":[],"playback":{"duration_samples":96000,"duration_seconds":2,"gain":1,"pan":0,"slice":{"start":0,"end":1,"rate":1}}}
```

```mooncram
$ (cd / && shown main.exe "$TMPDIR/own/song.mini" | tail -n 1); echo 's("breath piano_c4")' | moondsp - 2>&1 | head -n 2
  breath  recorded at A4  10 s, loud from 0 to 0.12 (1.2 s), peak -4.0 dB
samples: samples.json
A pattern at 120 bpm that repeats every cycle.
```

An older version of the score uses the same samples, wherever it is.

```mooncram
$ echo 's("breath").gain(0.5)' | moondsp song.mini --compare - 2>/dev/null | sed -n '/^Compared with/,$p'
Compared with the old version:

The whole pattern: 6.0 dB louder (-37.0 dB, was -43.0); peak -19.4 dB, was -25.4.

s("breath") (line 1, edited, was s("breath").gain(0.5)): 6.0 dB louder; as loud as the mix.

Layers are compared before effects, room, delay and master, and places of notes are fractions of a cycle.
```

The help lists them after the standard sounds.

```mooncram
$ moondsp | tail -n 4
The part from .. to is what .begin and .end take. Played backwards, a note starts at .end:
set it one note's length after the start of that part, and no later than its end.
  breath  recorded at A4  10 s, loud from 0 to 0.12 (1.2 s), peak -4.0 dB
  air     recorded at C2  cannot read sample 'air' ('gone.flac'): No such file or directory
```

A recording that is not there fails only a score that plays it.

```mooncram
$ echo 's("air")' | moondsp - 2>&1 >/dev/null
samples: samples.json
error: cannot read sample 'air' ('gone.flac'): No such file or directory
[1]
```

No listed file can be replaced, whether the score plays it or not.

```mooncram
$ cp voice.flac voice.wav && echo '{"samples":[{"name":"breath","file":"voice.flac","root":"A4"},{"name":"other","file":"voice.wav","root":"A4"}]}' > samples.json && moondsp song.mini -o voice.wav 2>&1 >/dev/null; cmp voice.wav voice.flac
samples: samples.json
error: -o must differ from the input file: 'voice.wav'
```

Your sample comes before a standard one with its name, and a name can be used once.

```mooncram
$ sample() { echo "{\"name\":\"$1\",\"file\":\"voice.flac\",\"root\":\"A4\"}"; }
```

```mooncram
$ echo "{\"samples\":[$(sample crash)]}" > samples.json; echo 's("crash")' | moondsp - -o own.wav >/dev/null 2>&1; echo "{\"samples\":[$(sample one)]}" > samples.json; echo 's("one")' | moondsp - -o one.wav >/dev/null 2>&1; echo 's("crash")' | moondsp - -o standard.wav >/dev/null 2>&1; cmp own.wav one.wav && ! cmp -s own.wav standard.wav
```

```mooncram
$ echo "{\"samples\":[$(sample breath),$(sample breath)]}" > samples.json; moondsp song.mini 2>&1
samples: samples.json
error: samples.json: duplicate sound name 'breath'
[1]
```

```mooncram
$ echo "{\"samples\":[$(sample breath)]}" > samples.json; echo 'sound breath() { output decay(1); } s("breath")' | moondsp - 2>&1
samples: samples.json
-:1:7: duplicate sound name 'breath'
[2]
```

```mooncram
$ echo 's("breaht")' | moondsp - 2>/dev/null | sed -n "1p;3p"
-:1:4: unknown sound name 'breaht'; did you mean 'breath'?
  From samples.json: breath
```

What is wrong with the samples is said with their file.

```mooncram
$ echo '{"samples":[{"name":"rain","file":"x.wav","root":"not-a-note"}]}' > samples.json; moondsp song.mini 2>&1; moondsp 2>&1 | tail -n 1
samples: samples.json
error: samples.json: sample 'rain' needs a root note such as A4
error: samples.json: sample 'rain' needs a root note such as A4
```

```mooncram
$ printf '{"samples":[{"name":"rain","file":"x\377.wav","root":"A4"}]}' > samples.json; moondsp song.mini 2>&1
error: samples.json: sample manifest must be UTF-8
[1]
```

```mooncram
$ python3 -c 'open("samples.json", "w").write("{\"samples\":[]}".ljust(1048577))'; moondsp song.mini 2>&1
error: 'samples.json' exceeds the 1 MiB file limit
[1]
```

```mooncram
$ rm samples.json && mkdir samples.json && moondsp song.mini 2>&1; rmdir samples.json
error: 'samples.json' needs a regular file
```

```mooncram
$ echo "{\"samples\":[$(sample breath)]}" > samples.json; echo 'not a recording' > voice.flac; moondsp song.mini 2>&1 >/dev/null
samples: samples.json
error: cannot use sample 'breath': expected WAV or FLAC
[1]
```

```mooncram
$ python3 -c 'open("voice.flac", "wb").truncate(32*1024*1024+1)'; moondsp song.mini 2>&1 >/dev/null
samples: samples.json
error: sample 'breath' ('voice.flac') exceeds the 32 MiB file limit
[1]
```

```mooncram
$ cd "$TESTDIR/../.."
```

A score can define its own instruments, too.

```mooncram
$ moondsp examples/instruments/five.mini | grep -E 'repeats|^Played'
A pattern at 96 bpm that repeats every cycle.
Played once, it lasts 4.0 s, including 1.5 s of ringing.
```

One can also stand after a phrase. The score rings out with it, and a layer is measured
before it.

```mooncram
$ printf 'sound echo(signal, time) {\n  output signal + 0.6 * self.ago(time);\n}\nbpm(120); $: note("c4 ~ ~ ~").s("marimba").echo(3)\n$: s("hh*4")\n' | moondsp - | grep -E 'lasts|measured'
Played once, it lasts 45.0 s, including 43.0 s of ringing.
Layers are measured before the sounds after a phrase, room, delay and master.
```

```mooncram
$ moondsp examples/instruments/echoes.mini | grep lasts
Played once, it lasts 20.3 s, including 0.3 s of ringing.
```

## Errors

An unknown option is named, not read as the score file. `-` still reads
standard input, and `--` lets a file name start with a hyphen.

```mooncram
$ moondsp --normalise 1 song.mini 2>&1 | head -n 3
error: unexpected argument '--normalise' found

  tip: a similar argument exists: '--normalize'
```

```mooncram
$ moondsp --bogus 2>&1 | head -n 1
error: unexpected argument '--bogus' found
```

```mooncram
$ cp examples/kalimba-garden.mini "$TMPDIR/-x.mini" && (cd "$TMPDIR" && main.exe -- -x.mini) | head -n 40 | sed -n 1p
A song of 40 cycles at 84 bpm.
```

```mooncram
$ moondsp one.mini two.mini 2>&1 | head -n 1; moondsp one.mini two.mini 2>/dev/null
error: unexpected value 'two.mini' for '<score>' found; no more were expected
[1]
```

A file error names the path and the reason.

```mooncram
$ moondsp missing.mini 2>&1 >/dev/null
error: cannot read 'missing.mini': No such file or directory
[1]
```

```mooncram
$ moondsp tests 2>&1
error: cannot read 'tests': Is a directory
[1]
```

```mooncram
$ moondsp web/live/public/samples/vcsl/piano_c4.flac 2>&1
error: cannot read 'web/live/public/samples/vcsl/piano_c4.flac': not UTF-8 text
[1]
```

```mooncram
$ printf '\377' | moondsp - 2>&1
error: cannot read standard input: not UTF-8 text
[1]
```

```mooncram
$ moondsp missing.mini 2>/dev/null
[1]
```

A control character in a path shows as an escape, in reports and in errors.

```mooncram
$ odd="$(printf 'a\033[31m\nb.mini')" && echo 's("bd")' > "$TMPDIR/$odd" && (cd "$TMPDIR" && main.exe "$odd" -o "$odd.wav" 2>&1 >/dev/null; main.exe "no-$odd" 2>&1)
a\u{1b}[31m\nb.mini -> a\u{1b}[31m\nb.mini.wav
error: cannot read 'no-a\u{1b}[31m\nb.mini': No such file or directory
[1]
```

A report that cannot be written fails before any file is.

```mooncram
$ rm -f "$TMPDIR/late.wav"; moondsp "$score" -o "$TMPDIR/late.wav" 2>&1 >/dev/full; code=$?; test ! -e "$TMPDIR/late.wav" && echo "$code"
error: cannot write the report: No space left on device
1
```

```mooncram
$ moondsp tests/cram/fixtures/mistake.mini 2>&1 >/dev/full
error: cannot write the report: No space left on device
[1]
```
