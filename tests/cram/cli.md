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

```mooncram
$ moondsp --help
Usage: moondsp <command>

Check and render Mini scores without a browser.

Commands:
  check   Report whether a player accepts a score.
  render  Render at 48000 Hz and report levels. Plays a song once, or one pass of a loop, and lets it ring until silent.
  help    Print help for the subcommand(s).

Options:
  -h, --help     Show help information.
  -V, --version  Show version information.
```

```mooncram
$ moondsp check --help
Usage: moondsp check [options] <file>

Report whether a player accepts a score.

Arguments:
  file  Score file, or - for standard input.

Options:
  -h, --help                   Show help information.
  --format <format>            Report format: text or json. [default: text]
  --sample-rate <sample-rate>  Sample rate of the player, in Hz. [default: 48000]
  --block-size <block-size>    Frames the player renders per block. [default: 128]
  --sample-bank <sample-bank>  Add a JSON sample manifest (repeatable); files are relative to the manifest.
```

```mooncram
$ moondsp --version
moondsp 0.6.0
```

## Accepted scores

```mooncram
$ moondsp check examples/kalimba-garden.mini
examples/kalimba-garden.mini: ok (song, 84 bpm)
```

```mooncram
$ for score in examples/*.mini; do moondsp check "$score" > /dev/null || echo "refused: $score"; done
```

```mooncram
$ moondsp check --format json examples/kalimba-garden.mini
{"schema":1,"command":"check","path":"examples/kalimba-garden.mini","accepted":true,"format":{"sample_rate":48000,"block_size":128},"kind":"song","bpm":84,"warnings":[]}
```

```mooncram
$ echo 's("bd sd")' | moondsp check -
-: ok (pattern, 120 bpm)
```

```mooncram
$ echo 's("bd ~ sd ~").gain(1.5)' | moondsp check -
-: ok (pattern, 120 bpm)
-:1:16: warning: gain 1.5 is above unity (1) and may clip
```

```mooncram
$ echo 'note("D5 F5 A5 G5").s("piano_c4").pan(2)' | moondsp check --format json -
{"schema":1,"command":"check","path":"-","accepted":true,"format":{"sample_rate":48000,"block_size":128},"kind":"pattern","bpm":120,"warnings":[{"at":34,"line":1,"column":35,"message":"pan 2 is past the right edge (1); voices reject pan outside -1 to 1"}]}
```

## Refused scores

```mooncram
$ echo 'note("csaw.range(0,1)")' | moondsp check -
-:1:8: The saw signal is inside the pattern quotes. Move it outside, for example: note("C4").lpf(saw.range(500, 3200))
[2]
```

```mooncram
$ echo 'note("cosine.range(0,1)")' | moondsp check -
-:1:7: The cosine signal is inside the pattern quotes. Move it outside, for example: note("C4").lpf(cosine.range(500, 3200))
[2]
```

```mooncram
$ echo 's("bd").gain("sine")' | moondsp check -
-:1:15: Remove the quotes around 'sine' to use it as a control signal.
[2]
```

```mooncram
$ echo 's("bd").gain(" sine.range(0,1).slow(2) ")' | moondsp check -
-:1:16: Remove the quotes around 'sine.range(0,1).slow(2)' to use it as a control signal.
[2]
```

```mooncram
$ echo 's("bd").gain("sine.range(0,1) 0.5")' | moondsp check -
-:1:15: expected number
[2]
```

```mooncram
$ echo 'note("C4").gain(sine.ragne(0,1))' | moondsp check -
-:1:22: unknown signal method 'ragne'; did you mean '.range'?
[2]
```

```mooncram
$ echo 'song(section("a",1,s("bd")),part("p","a")).repaet()' | moondsp check -
-:1:44: unknown song method 'repaet'; did you mean '.repeat'?
[2]
```

```mooncram
$ echo 'song(section("a",1,s("bd")),part("p","a")).wobble()' | moondsp check -
-:1:44: unknown song method 'wobble'
[2]
```

```mooncram
$ echo 'note("C4").gian(0.5)' | moondsp check -
-:1:12: unknown method 'gian'; did you mean '.gain'?
[2]
```

```mooncram
$ echo 'note("C4").pf(500)' | moondsp check -
-:1:12: unknown method 'pf'
[2]
```

```mooncram
$ echo 'note("[C4 [D4 E4]")' | moondsp check -
-:1:7: This '[' starts a group. Add ']' after its last step.
[2]
```

```mooncram
$ for modifier in '*' '/' '@'; do echo "s(\"bd${modifier} sd\")" | moondsp check -; done
-:1:6: Write the repeat count after '*'. Use *2 to play the step twice.
-:1:6: Write the slowdown factor after '/'. Use /2 to play the step at half speed.
-:1:6: Write the relative duration after '@'. Use @2 for twice the length of an unweighted step.
[2]
```

```mooncram
$ echo 'note("~ C#4Bb3D5")' | moondsp check -
-:1:12: Separate these notes with spaces: C#4 Bb3 D5
[2]
```

```mooncram
$ moondsp check tests/cram/fixtures/mistake.mini
tests/cram/fixtures/mistake.mini:2:33: The saw signal is inside the pattern quotes. Move it outside, for example: note("C4").lpf(saw.range(500, 3200))
[2]
```

```mooncram
$ moondsp check --format json tests/cram/fixtures/mistake.mini
{"schema":1,"command":"check","path":"tests/cram/fixtures/mistake.mini","accepted":false,"format":{"sample_rate":48000,"block_size":128},"stage":"draft","problem":{"kind":"mistake","at":42,"line":2,"column":33,"message":"The saw signal is inside the pattern quotes. Move it outside, for example: note(\"C4\").lpf(saw.range(500, 3200))"}}
[2]
```

```mooncram
$ moondsp check tests/cram/fixtures/over-limit.mini
tests/cram/fixtures/over-limit.mini: section "a" exceeds events per block (466 / 256, 1.8x) in cycles 0..4
[2]
```

```mooncram
$ moondsp check --format json tests/cram/fixtures/over-limit.mini
{"schema":1,"command":"check","path":"tests/cram/fixtures/over-limit.mini","accepted":false,"format":{"sample_rate":48000,"block_size":128},"stage":"draft","problem":{"kind":"over-limit","limit":"budget-exceeded","budget":"events-per-block","used":465.0666666666667,"maximum":256,"window":{"start":"0","end":"4"},"heaviest":[{"kind":"section","section":"a","used":465.0666666666667}],"message":"section \"a\" exceeds events per block (466 / 256, 1.8x) in cycles 0..4"}}
[2]
```

## Errors

An unknown option is named, not read as the score file. `-` still reads
standard input, and `--` lets a file name start with a hyphen.

```mooncram
$ moondsp render --frmat json song.mini 2>&1 | head -n 3
error: unexpected argument '--frmat' found

  tip: a similar argument exists: '--format'
```

```mooncram
$ moondsp check --bogus 2>&1 | head -n 1
error: unexpected argument '--bogus' found
```

```mooncram
$ cp examples/kalimba-garden.mini "$TMPDIR/-x.mini" && (cd "$TMPDIR" && main.exe check -- -x.mini)
-x.mini: ok (song, 84 bpm)
```

A file error names the path and the reason.

```mooncram
$ moondsp check missing.mini 2>&1 >/dev/null
error: cannot read 'missing.mini': No such file or directory
[1]
```

```mooncram
$ moondsp check tests 2>&1
error: cannot read 'tests': Is a directory
[1]
```

```mooncram
$ moondsp check web/live/public/samples/vcsl/piano_c4.flac 2>&1
error: cannot read 'web/live/public/samples/vcsl/piano_c4.flac': not UTF-8 text
[1]
```

```mooncram
$ printf '\377' | moondsp check - 2>&1
error: cannot read standard input: not UTF-8 text
[1]
```

```mooncram
$ moondsp check --sample-bank missing.json examples/kalimba-garden.mini 2>&1
error: cannot read sample manifest 'missing.json': No such file or directory
[1]
```

```mooncram
$ moondsp render --out missing/song.wav examples/kalimba-garden.mini 2>&1
error: cannot write 'missing/song.wav': No such file or directory
[1]
```

A control character in a path shows as an escape, in reports and in errors.

```mooncram
$ odd="$(printf 'a\033[31m\nb.mini')" && echo 's("bd")' > "$TMPDIR/$odd" && (cd "$TMPDIR" && main.exe check "$odd" && main.exe render --cycles 1 "$odd" | head -n 1 && main.exe check "no-$odd" 2>&1)
a\u{1b}[31m\nb.mini: ok (pattern, 120 bpm)
a\u{1b}[31m\nb.mini: pattern, 120 bpm, 2.00 s
error: cannot read 'no-a\u{1b}[31m\nb.mini': No such file or directory
[1]
```

A report that cannot be written fails, and names the files already written.

```mooncram
$ moondsp check examples/kalimba-garden.mini 2>&1 >/dev/full
error: cannot write the report: No space left on device
[1]
```

```mooncram
$ moondsp check tests/cram/fixtures/mistake.mini 2>&1 >/dev/full
error: cannot write the report: No space left on device
[1]
```

```mooncram
$ moondsp render --cycles 1 --out "$TMPDIR/kept.wav" --events "$TMPDIR/kept.jsonl" tests/cram/fixtures/two-layers.mini 2>"$TMPDIR/lost" >/dev/full
[1]
```

```mooncram
$ sed "s|$TMPDIR/||g" "$TMPDIR/lost"
error: cannot write the report: No space left on device; already written: 'kept.jsonl', 'kept.wav'
```

```mooncram
$ head -c 4 "$TMPDIR/kept.wav" && echo && wc -l < "$TMPDIR/kept.jsonl"
RIFF
2
```

```mooncram
$ moondsp check missing.mini 2>/dev/null
[1]
```

```mooncram
$ moondsp check --format xml examples/kalimba-garden.mini 2>&1
error: invalid value 'xml' for '--format': expected text or json
[1]
```

```mooncram
$ moondsp check --block-size 0 examples/kalimba-garden.mini 2>&1
error: the player cannot run 0-frame blocks at 48000 Hz
[1]
```

```mooncram
$ moondsp chek examples/kalimba-garden.mini 2>&1 | head -n 1
error: unexpected value 'chek' found; no more were expected
```

```mooncram
$ moondsp chek examples/kalimba-garden.mini 2>/dev/null
[1]
```

## Render

A render repeats the warnings that `check` gives for the score.

```mooncram
$ echo 's("bd").gain(1.5)' > "$TMPDIR/loud.mini" && moondsp check "$TMPDIR/loud.mini" | grep warning: > "$TMPDIR/checked"
```

```mooncram
$ moondsp render --cycles 1 "$TMPDIR/loud.mini" | grep warning: | diff - "$TMPDIR/checked" && sed "s|$TMPDIR/||" "$TMPDIR/checked"
loud.mini:1:9: warning: gain 1.5 is above unity (1) and may clip
```

```mooncram
$ moondsp render --cycles 1 --format json "$TMPDIR/loud.mini" | grep -o '"warnings":.*'
"warnings":[{"at":8,"line":1,"column":9,"message":"gain 1.5 is above unity (1) and may clip"}]}
```

Without a length, a song plays once and a loop plays one pass. Then the sound
rings until it is silent, for at most a minute, and no new note starts. The
second line of the report says what was chosen.

```mooncram
$ moondsp render examples/iter-and-ply.mini | sed -n 2p
one pass of the loop, 4 cycles; rings 1.6 s
```

Changes that happen only once, such as a fade, come before the pass. They take
whole passes, so the last one starts where the loop does.

```mooncram
$ echo 'bpm(480); s("hh").slow(3).fadeIn(4)' | moondsp render - | sed -n 2p
6 cycles of one-shot changes, then one pass of the loop, 3 cycles; rings 0.0 s
```

When no repeat is found, or one pass with what comes before it is more than 8
cycles and three minutes, the render plays 8 cycles.

```mooncram
$ echo 's("hh*8").degradeBy(0.5)' | moondsp render - | sed -n 2p
the first 8 cycles: no repeat was found; rings 0.0 s
```

```mooncram
$ echo 'stack(s("bd").slow(33), s("hh").slow(35))' | moondsp render - | sed -n 2p
the first 8 cycles: one full pass takes 1155 cycles; rings 0.0 s
```

A sound that would ring longer than a minute is cut there.

```mooncram
$ echo 'delay(4, 4, 0.95, 0); s("bd").delay(1)' | moondsp render - | sed -n 2p
one pass of the loop, 1 cycle; rings 58.1 s, not over after 60 s
```

The JSON report gives the choice as `length`. `choice` is `requested`,
`whole-song`, `one-pass`, `no-repeat` or `long-pass`. `cut_ringing` tells
whether the sound was cut before it was over.

```mooncram
$ echo 'bpm(480); s("hh").slow(3).fadeIn(4)' | moondsp render --format json - | grep -oE '"(length|cut_ringing)":(\{[^}]*\}|[a-z]+)'
"length":{"cycles":9,"lead_in":6,"pass":3,"choice":"one-pass"}
"cut_ringing":false
```

`--cycles` stops after exactly that many cycles, as a loop file needs.

```mooncram
$ echo 's("bd sd")' | moondsp render --cycles 1 -
-: pattern, 120 bpm, 2.00 s
exactly 1 cycle
        from       to    peak     RMS  clipped  silence  bright  notes/s
all     0.00     2.00   -12.7   -31.7        0     0.00    1746      1.0
```

```mooncram
$ moondsp render tests/cram/fixtures/two-layers.mini
tests/cram/fixtures/two-layers.mini: song, 120 bpm, 4.84 s
the whole song, 2 cycles; rings 0.8 s
           from       to    peak     RMS  clipped  silence  bright  notes/s
all        0.00     4.84   -14.3   -35.4        0     0.00    1205      1.2
p1#1 a     0.00     2.00   -18.7   -37.7        0     0.00    1746      1.0
p2#1 b     2.00     4.00   -14.3   -32.7        0     0.00    1086      2.0
```

```mooncram
$ moondsp render --layers tests/cram/fixtures/two-layers.mini
tests/cram/fixtures/two-layers.mini: song, 120 bpm, 4.84 s
the whole song, 2 cycles; rings 0.8 s
                       from       to    peak     RMS  clipped  silence  bright  notes/s
all                    0.00     4.84   -14.3   -35.4        0     0.00    1205      1.2
p1#1 a                 0.00     2.00   -18.7   -37.7        0     0.00    1746      1.0
p2#1 b                 2.00     4.00   -14.3   -32.7        0     0.00    1086      2.0

RMS before the mix  bright  notes/s  room  delay     all    p1#1    p2#1
kick                  1780      1.0  0.00   0.00   -37.7   -37.7   -37.7
keys                   932      1.0  0.30   0.00   -37.6       -   -34.6
Layer levels include gain, pan and ducking, but not room, delay or master.
```

With `--layers`, unused `let`s are omitted. Each layer adds up the notes that
pass through that `let` as the mix plays them, after gain, pan, ducking and
voice stealing. `(rest)` holds the notes outside every `let`. Reverb, delay and
master belong to no layer. `room` and `delay` show how much the layer sends,
weighted by the energy of its notes, or `-` when it makes no sound.
The level table measures each part's first time window, including overlaps and
decay from earlier notes.
It shows only the first repetition of a repeating song. The `all` row
covers the whole render, including the decay after the score stops. The
layers' `all` column stops with the score. Text table labels use `part_id#repetition`, with the display name
alongside it when different. JSON `sections` rows and song warnings share
the canonical `part_id` and one-based `repetition` fields.
Silence warnings instead follow the notes that a part starts, for as long as
they sound. A layer used in a part warns if none of those notes exceeds
-75 dBFS there. Only parts with a nonempty frame range completely inside the
played score are diagnosed. Indirect references and all-rest layers count as
used. A standalone pattern is judged as one part. When only the first 8 cycles
of a longer pass are played, its layers are not judged. When no repeat was
found, a layer that has not started a note by then is not judged.

A successful JSON render report always includes `warnings`, empty when there
are none. The score's own warnings come first, as `check` reports them.
A silence warning has `kind: "silent-layer"` and `layer`; in a song it
also has `part`, canonical `part_id`, `section`, one-based `repetition`, and
`from`/`to` in seconds.

```mooncram
$ echo 'let muted = s("bd").gain(0); let unused = silence(); song(bpm(480), section("a", 1, muted), part("p", "a"))' | moondsp render --layers - | sed -n '/^warning:/p'
warning: layer 'muted' is silent in part 'p' (section 'a', repeat 1, 0.000 s)
```

```mooncram
$ moondsp render --cycles 1 --format json --out "$TMPDIR/bd.wav" tests/cram/fixtures/two-layers.mini > /dev/null && head -c 4 "$TMPDIR/bd.wav" && echo
RIFF
```

`--normalize <dBFS>` requires `--out`. It scales both channels and the tail
by one gain to set the exported WAV's sample peak. The report's stats and
warnings still describe the original render. The JSON `normalization` object
reports `target_dbfs`, `gain_db`, and the written `peak_dbfs` after a
successful normalized export. A silent render cannot be normalized, and
the command fails without writing or replacing the destination.

```mooncram
$ echo 'bpm(480); s("bd")' | moondsp render --cycles 1 --out "$TMPDIR/peak.wav" --normalize -1 - | sed -n '/^WAV peak normalization:/s/ (.*//p'
WAV peak normalization: -1.00 dBFS
```

```mooncram
$ printf 'preserve' >"$TMPDIR/silent.wav" && echo 'bpm(480); silence()' | moondsp render --cycles 1 --out "$TMPDIR/silent.wav" --normalize=-1 --format json - >"$TMPDIR/silent-report" 2>"$TMPDIR/silent-error"
[1]
```

```mooncram
$ test ! -s "$TMPDIR/silent-report" && cat "$TMPDIR/silent-error" && cat "$TMPDIR/silent.wav" && echo
error: cannot normalize a render without a finite nonzero sample peak
preserve
```

```mooncram
$ moondsp render --normalize=-1 missing-score.mini >"$TMPDIR/missing-out.log" 2>&1
[1]
```

```mooncram
$ grep -qi 'requir.*out' "$TMPDIR/missing-out.log" && echo 'requires --out'
requires --out
```

```mooncram
$ printf 'preserve' >"$TMPDIR/rejected.wav" && moondsp render --normalize=1 --out "$TMPDIR/rejected.wav" missing-score.mini 2>&1
error: invalid value '1' for '--normalize': expected a finite dBFS target at most 0 with a nonzero Float32 peak
[1]
```

```mooncram
$ cat "$TMPDIR/rejected.wav" && echo
preserve
```

```mooncram
$ moondsp render --normalize=-10000 --out "$TMPDIR/rejected.wav" missing-score.mini 2>&1
error: invalid value '-10000' for '--normalize': expected a finite dBFS target at most 0 with a nonzero Float32 peak
[1]
```

```mooncram
$ mkdir "$TMPDIR/unwritable.wav" && echo 'bpm(480); s("bd")' | moondsp render --cycles 1 --normalize=-1 --out "$TMPDIR/unwritable.wav" --format json - >"$TMPDIR/rejected-report" 2>/dev/null
[1]
```

```mooncram
$ test ! -s "$TMPDIR/rejected-report"
```

```mooncram
$ moondsp render tests/cram/fixtures/mistake.mini
tests/cram/fixtures/mistake.mini:2:33: The saw signal is inside the pattern quotes. Move it outside, for example: note("C4").lpf(saw.range(500, 3200))
[2]
```

```mooncram
$ shown moondsp render --samples "$TMPDIR" tests/cram/fixtures/two-layers.mini
error: missing sample 'piano_c2': no file 'TMP/piano_c2.flac'
[1]
```

```mooncram
$ cp -r web/live/public/samples/vcsl "$TMPDIR/bank" && moondsp render --samples "$TMPDIR/bank" --cycles 1 tests/cram/fixtures/two-layers.mini | head -n 1
tests/cram/fixtures/two-layers.mini: song, 120 bpm, 2.00 s
```

## Local sample manifests

Checking validates metadata, without requiring the recordings. Names are
additive, including when multiple manifests are given.

```mooncram
$ localbank="$TMPDIR/local.json"; extra="$TMPDIR/extra.json"
```

```mooncram
$ echo '{"samples":[{"name":"breath","file":"voice.flac","root":"A4"},{"name":"air","file":"bank/piano_c2.flac","root":"C2"}]}' > "$localbank"
```

```mooncram
$ echo '{"samples":[{"name":"pluck2","file":"bank/piano_c6.flac","root":"C6"}]}' > "$extra"
```

```mooncram
$ echo 's("piano_c4 breath air pluck2")' | moondsp check --sample-bank "$localbank" --sample-bank "$extra" -
-: ok (pattern, 120 bpm)
```

A score can define its own instruments, also beside local samples.

```mooncram
$ moondsp render examples/instruments/five.mini | head -n 2
examples/instruments/five.mini: pattern, 96 bpm, 3.99 s
one pass of the loop, 1 cycle; rings 1.5 s
```

```mooncram
$ echo 'instrument it { output sine(note.pitch) * decay(1s); } s("it breath")' | moondsp check --sample-bank "$localbank" -
-: ok (pattern, 120 bpm)
```

```mooncram
$ printf 'instrument it {\n  output sine(note.pich) * decay(1s);\n}\ns("it")\n' | moondsp check -
-:2:20: a note has 'pitch' and 'held', found 'pich'
[2]
```

```mooncram
$ printf 'instrument it {\n  output decay(1s);\n}\ns("it ti")\n' | moondsp render -
-:4:7: unknown sound name 'ti'
[2]
```

```mooncram
$ echo 'instrument breath { output decay(1s); } s("breath")' | moondsp check --sample-bank "$localbank" - 2>&1 | sed "s|$localbank|local.json|"
error: local.json: duplicate sound name 'breath'
```

An unknown name lists the sounds it could mean, local ones included.

```mooncram
$ echo 's("breaht")' | moondsp check --sample-bank "$localbank" -
-:1:4: unknown sound name 'breaht'; did you mean 'breath'?
[2]
```

```mooncram
$ moondsp check --sample-bank "$localbank" --sample-bank "$localbank" tests/cram/fixtures/two-layers.mini 2>&1 | sed "s|$localbank|local.json|"
error: local.json: duplicate sound name 'breath'
```

```mooncram
$ sed 's/A4/not-a-note/' "$localbank" > "$extra" && moondsp check --sample-bank "$extra" tests/cram/fixtures/two-layers.mini 2>&1 | sed "s|$extra|extra.json|"
error: extra.json: sample 'breath' needs a root note such as A4
```

```mooncram
$ printf '{"samples":[{"name":"rain","file":"x\377.wav","root":"A4"}]}' > "$extra" && moondsp check --sample-bank "$extra" tests/cram/fixtures/two-layers.mini 2>&1 | sed "s|$extra|extra.json|"
error: extra.json: sample manifest must be UTF-8
```

```mooncram
$ echo '{"samples":[{"name":"rain","file":"x.wav","root":"\u00a0A4"}]}' > "$extra" && moondsp check --sample-bank "$extra" tests/cram/fixtures/two-layers.mini 2>&1 | sed "s|$extra|extra.json|"
error: extra.json: sample 'rain' needs a root note such as A4
```

```mooncram
$ python3 -c 'import sys; open(sys.argv[1], "w").write("{\"samples\":[]}".ljust(1048577))' "$extra"
```

```mooncram
$ moondsp check --sample-bank "$extra" tests/cram/fixtures/two-layers.mini 2>&1 | sed "s|$extra|extra.json|"
error: sample manifest 'extra.json' exceeds the 1 MiB file limit
```

```mooncram
$ moondsp render --sample-bank "$TMPDIR/bank" tests/cram/fixtures/two-layers.mini 2>&1 | sed "s|$TMPDIR/bank|bank|g"
error: sample manifest 'bank' needs a regular file
```

```mooncram
$ echo 's("breath")' | shown moondsp render --sample-bank "$localbank" --cycles 1 -
error: missing sample 'breath': no file 'TMP/voice.flac'
[1]
```

```mooncram
$ echo 'not a recording' > "$TMPDIR/voice.flac"
```

```mooncram
$ echo 's("breath")' | moondsp render --sample-bank "$localbank" --cycles 1 - 2>&1
error: cannot use sample 'breath': expected WAV or FLAC
[1]
```

```mooncram
$ python3 -c 'import sys; open(sys.argv[1], "wb").truncate(32*1024*1024+1)' "$TMPDIR/voice.flac"
```

```mooncram
$ echo 's("breath")' | shown moondsp render --sample-bank "$localbank" --cycles 1 -
error: sample 'breath' ('TMP/voice.flac') exceeds the 32 MiB file limit
[1]
```

```mooncram
$ cp "$TMPDIR/bank/piano_c4.flac" "$TMPDIR/voice.flac"
```

```mooncram
$ echo 's("breath")' | moondsp render --sample-bank "$localbank" --cycles 1 --events "$TMPDIR/local.jsonl" --out "$TMPDIR/local.wav" --normalize -6 - > /dev/null
```

```mooncram
$ cat "$TMPDIR/local.jsonl"
{"seq":0,"sample":0,"seconds":0,"kind":"play","sound":"breath","pitch":69,"note":"A4","part":null,"layers":[],"playback":{"duration_samples":96000,"duration_seconds":2,"gain":1,"pan":0,"slice":{"start":0,"end":1,"rate":1}}}
```

```mooncram
$ echo 's("breath")' | MOONDSP_SAMPLES="$TMPDIR" shown moondsp render --sample-bank "$localbank" --cycles 1 -
error: missing sample 'piano_c2': no file 'TMP/piano_c2.flac'
[1]
```

```mooncram
$ echo 's("breath")' | shown moondsp render --sample-bank "$localbank" --cycles 1 --out "$TMPDIR/voice.flac" -
error: --out must differ from the input file: 'TMP/voice.flac'
[1]
```

```mooncram
$ echo 's("breath")' | shown moondsp render --sample-bank "$localbank" --cycles 1 --events "$localbank" -
error: --events must differ from the input file: 'TMP/local.json'
[1]
```

A sample comes before a built-in sound with its name, also with `--samples`.

```mooncram
$ manifest() { echo "{\"samples\":[{\"name\":\"$1\",\"file\":\"voice.flac\",\"root\":\"A4\"},{\"name\":\"$2\",\"file\":\"voice.flac\",\"root\":\"A4\"}]}"; }
```

```mooncram
$ manifest one two > "$localbank"; echo 's("one two")' | moondsp render --samples "$TMPDIR/bank" --sample-bank "$localbank" --out "$TMPDIR/other-names.wav" - > /dev/null
```

```mooncram
$ manifest crash piano_c6 > "$localbank"; echo 's("crash piano_c6")' | moondsp render --samples "$TMPDIR/bank" --sample-bank "$localbank" --out "$TMPDIR/own.wav" - > /dev/null
```

```mooncram
$ echo 's("crash piano_c6")' | moondsp render --samples "$TMPDIR/bank" --out "$TMPDIR/built-in.wav" - > /dev/null
```

```mooncram
$ cmp "$TMPDIR/own.wav" "$TMPDIR/other-names.wav" && ! cmp -s "$TMPDIR/own.wav" "$TMPDIR/built-in.wav" && echo own
own
```

## Playback onsets

At 480 bpm a cycle lasts 24,000 frames. Three cycles play A, B, A.
The muted kick, the chord and a separate unison note all dispatch together.

```mooncram
$ score=tests/cram/fixtures/onsets.mini; events="$TMPDIR/events.jsonl"; wav="$TMPDIR/mix.wav"
```

Both outputs must protect every recording loaded from the external bank.

```mooncram
$ ln -s "$TMPDIR/bank/piano_c4.flac" "$TMPDIR/alias.wav" && shown moondsp render "$score" --cycles 1 --samples "$TMPDIR/bank" --out "$TMPDIR/alias.wav"
error: --out cannot be a symbolic link: 'TMP/alias.wav'
[1]
```

```mooncram
$ shown moondsp render "$score" --cycles 1 --samples "$TMPDIR/bank" --events "$TMPDIR/bank/piano_c2.flac"
error: --events must differ from the input file: 'TMP/bank/piano_c2.flac'
[1]
```

```mooncram
$ diff -r web/live/public/samples/vcsl "$TMPDIR/bank"
```

```mooncram
$ mix() { moondsp render "$score" --cycles 3 --format json --out "$wav" "$@"; }
```

```mooncram
$ mix > "$TMPDIR/plain" && cp "$wav" "$TMPDIR/plain.wav"
```

```mooncram
$ mix --events "$events" > "$TMPDIR/report" && cmp "$wav" "$TMPDIR/plain.wav" && cmp "$TMPDIR/report" "$TMPDIR/plain"
```

```mooncram
$ python3 tests/cram/check-onsets.py "$events" "$TMPDIR/report"
```

Re-rendering to the same pair replaces both outputs, without appending old events.

```mooncram
$ moondsp render "$score" --cycles 1 --out "$wav" --events "$events" >/dev/null && test "$(wc -c < "$wav")" -lt "$(wc -c < "$TMPDIR/plain.wav")" && wc -l < "$events"
5
```

```mooncram
$ mix --events "$events" >/dev/null && cmp "$wav" "$TMPDIR/plain.wav" && python3 tests/cram/check-onsets.py "$events" "$TMPDIR/report"
```

```mooncram
$ mix --events "$TMPDIR/solo" --layers --normalize=-1 >/dev/null && cmp "$events" "$TMPDIR/solo"
```

```mooncram
$ moondsp render "$score" --events "$TMPDIR/ring" >/dev/null && moondsp render "$score" --cycles 2 --events "$TMPDIR/pass" >/dev/null && cmp "$TMPDIR/ring" "$TMPDIR/pass"
```

```mooncram
$ echo 'bpm(480); s("bd*256")' | moondsp render - --cycles 2 --events "$events" --format json > "$TMPDIR/report"
```

```mooncram
$ python3 tests/cram/check-onsets.py "$events" "$TMPDIR/report" dense
```

```mooncram
$ echo 'silence()' | moondsp render - --cycles 1 --events "$events" >/dev/null && test -f "$events" && test ! -s "$events"
```

```mooncram
$ cp "$wav" "$TMPDIR/normalized.wav" && echo preserve > "$events"
```

```mooncram
$ moondsp render tests/cram/fixtures/mistake.mini --events "$events" >/dev/null
[2]
```

```mooncram
$ echo 'silence()' | moondsp render - --cycles 1 --out "$wav" --normalize=-1 --events "$events" >/dev/null 2>&1
[1]
```

```mooncram
$ moondsp render "$score" --cycles 1 --out "$events" --events "$TMPDIR/./events.jsonl" 2>&1
error: --out and --events must name different files
[1]
```

```mooncram
$ cp "$score" "$TMPDIR/input" && ln -s "$TMPDIR/input" "$TMPDIR/link"
```

```mooncram
$ shown moondsp render "$TMPDIR/input" --cycles 1 --events "$TMPDIR/link"
error: --events cannot be a symbolic link: 'TMP/link'
[1]
```

```mooncram
$ shown moondsp render "$TMPDIR/input" --cycles 1 --out "$TMPDIR/input" --events "$events"
error: --out must differ from the input file: 'TMP/input'
[1]
```

```mooncram
$ moondsp render "$score" --cycles 1 --out "$TMPDIR" --events "$events" >/dev/null 2>&1
[1]
```

```mooncram
$ moondsp render "$score" --cycles 1 --events "$TMPDIR" >"$TMPDIR/failed" 2>/dev/null
[1]
```

```mooncram
$ test ! -s "$TMPDIR/failed" && cmp "$score" "$TMPDIR/input" && cat "$events"
preserve
```

Do not replace a broken link with a new output file.

```mooncram
$ ln -s missing.jsonl "$TMPDIR/broken" && mix --events "$TMPDIR/broken" >/dev/null 2>&1
[1]
```

```mooncram
$ test -L "$TMPDIR/broken" && test ! -e "$TMPDIR/missing.jsonl" && cmp "$wav" "$TMPDIR/normalized.wav"
```

Output names do not reserve the corresponding `.tmp` names.

```mooncram
$ moondsp render "$score" --cycles 1 --out "$events.tmp" --events "$events" >/dev/null && head -c 4 "$events.tmp" && echo && wc -l < "$events"
RIFF
5
```

```mooncram
$ echo preserve > "$events" && echo 's("bd*256")' | (trap '' XFSZ; ulimit -f 1; moondsp render - --cycles 2 --events "$events") >"$TMPDIR/failed" 2>"$TMPDIR/io-error"
[1]
```

```mooncram
$ test ! -s "$TMPDIR/failed" && test -s "$TMPDIR/io-error" && cat "$events" && test -z "$(find "$TMPDIR" -name '.moondsp-*')"
preserve
```

```mooncram
$ sed "s|$TMPDIR/||" "$TMPDIR/io-error"
error: cannot write 'events.jsonl': File too large
```
