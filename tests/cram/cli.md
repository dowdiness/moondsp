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
  check   Report whether the live editor and a player accept a score.
  render  Render at 48000 Hz and report levels. By default, stop at --cycles or the end of the song.
  help    Print help for the subcommand(s).

Options:
  -h, --help     Show help information.
  -V, --version  Show version information.
```

```mooncram
$ moondsp check --help
Usage: moondsp check [options] <file>

Report whether the live editor and a player accept a score.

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

```mooncram
$ moondsp check one "$(printf 'two\nforged:1:1: warning: hi')" 2>&1 | head -n 1
error: unexpected value 'two\nforged:1:1: warning: hi' for '<file>' found; no more were expected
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
error: cannot write the report: No space left on device; already written: 'kept.wav', 'kept.jsonl'
```

```mooncram
$ head -c 4 "$TMPDIR/kept.wav" && echo && wc -l < "$TMPDIR/kept.jsonl"
RIFF
2
```

A reader that stops early, such as `head`, needs no message.

```mooncram
$ python3 -c 'import os,subprocess as s; r,w=os.pipe(); os.close(r); p=s.run(["main.exe","check","examples/kalimba-garden.mini"],stdout=w,stderr=s.PIPE); print(p.returncode, p.stderr)'
1 b''
```

```mooncram
$ (cd "$TMPDIR" && python3 -c 'import os,subprocess as s; r,w=os.pipe(); os.close(r); p=s.run(["main.exe","render","--cycles","1","--out","pipe.wav","-"],input=b"silence()",stdout=w,stderr=s.PIPE); print(p.returncode, p.stderr.decode(), end="")')
1 error: cannot write the report: Broken pipe; already written: 'pipe.wav'
```

The second output can fail after the first is written.

```mooncram
$ (cd "$TMPDIR" && python3 -c 'import os,subprocess as s; r,w=os.pipe(); p=s.Popen(["main.exe","render","--cycles","1","--out","first.wav","--events","second.jsonl","-"],stdin=s.PIPE,stderr=s.PIPE); import glob,time; p.stdin.write(b"silence()"); p.stdin.close(); [time.sleep(.001) for _ in iter(lambda: bool(glob.glob(".moondsp-*")), True)]; open("second.jsonl","x").write("preserve"); p.wait(); print(p.returncode, p.stderr.read().decode().split(":")[-1].strip())' && cat second.jsonl && echo && ls -A | grep -c '^\.moondsp-')
1 'first.wav'
preserve
0
[1]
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
$ moondsp render --cycles 1 --tail 0 "$TMPDIR/loud.mini" | grep warning: | diff - "$TMPDIR/checked" && sed "s|$TMPDIR/||" "$TMPDIR/checked"
loud.mini:1:9: warning: gain 1.5 is above unity (1) and may clip
```

```mooncram
$ moondsp render --cycles 1 --tail 0 --format json "$TMPDIR/loud.mini" | grep -o '"warnings":.*'
"warnings":[{"at":8,"line":1,"column":9,"message":"gain 1.5 is above unity (1) and may clip"}]}
```

Stop at the requested length by default. Choose one ending to record
extra time, even when the extra time is zero.

```mooncram
$ moondsp render --help | grep -E '^  (--tail|--play-on|ending)'
  --tail <tail>                Let notes, room and delay ring for 0 to 3600 extra seconds without starting new notes.
  --play-on <play-on>          Keep playing the score for 0 to 3600 extra seconds, including new notes.
  ending [exclusive]  --tail <tail>, --play-on <play-on>
```

```mooncram
$ moondsp render --tail 0 --play-on 0 missing-score.mini >"$TMPDIR/conflict" 2>&1
[1]
```

```mooncram
$ head -n 1 "$TMPDIR/conflict"
error: group conflict ending
```

```mooncram
$ echo 's("bd sd")' | moondsp render --cycles 1 --tail 0 -
-: pattern, 120 bpm, 2.00 s
        from       to    peak     RMS  clipped  silence  bright  notes/s
all     0.00     2.00   -12.7   -31.7        0     0.00    1746      1.0
```

```mooncram
$ moondsp render --tail 0.5 tests/cram/fixtures/two-layers.mini
tests/cram/fixtures/two-layers.mini: song, 120 bpm, 4.50 s
           from       to    peak     RMS  clipped  silence  bright  notes/s
all        0.00     4.50   -14.3   -35.1        0     0.00    1205      1.3
p1#1 a     0.00     2.00   -18.7   -37.7        0     0.00    1746      1.0
p2#1 b     2.00     4.00   -14.3   -32.7        0     0.00    1086      2.0
```

```mooncram
$ moondsp render --tail 0.5 --layers tests/cram/fixtures/two-layers.mini
tests/cram/fixtures/two-layers.mini: song, 120 bpm, 4.50 s
                 from       to    peak     RMS  clipped  silence  bright  notes/s
all              0.00     4.50   -14.3   -35.1        0     0.00    1205      1.3
p1#1 a           0.00     2.00   -18.7   -37.7        0     0.00    1746      1.0
p2#1 b           2.00     4.00   -14.3   -32.7        0     0.00    1086      2.0

RMS by layer  bright  notes/s     all    p1#1    p2#1
kick            1746      1.0   -38.2   -37.7   -37.7
keys             922      1.0   -38.1       -   -34.5
```

With `--layers`, unused `let`s are omitted. Each named solo plays only events that pass through that
`let`, at their original times and with their original controls. `(rest)`
plays events outside every `let`. The volume table measures what is audible in
each part's first time window, including overlaps and decay from earlier notes.
It shows only the first repetition of a repeating song. The `all` row and
column cover the whole render, including any extra decay after the score
stops. Text table labels use `part_id#repetition`, with the display name
alongside it when different. JSON `sections` rows and song warnings share
the canonical `part_id` and one-based `repetition` fields.
Silence warnings instead measure the named layer in a single playback of a
part, isolated from other parts and repetitions. A referenced layer warns if
none of that part's samples exceeds 1/32768 of full scale. Only parts with a
nonempty frame range completely inside the played score are diagnosed. Indirect
references and all-rest layers count as used. For a standalone pattern, the
warning measures the solo up to the last frame where a note can start.

A successful JSON render report always includes `warnings`, empty when there
are none. The score's own warnings come first, as `check` reports them.
A silence warning has `kind: "silent-layer"` and `layer`; in a song it
also has `part`, canonical `part_id`, `section`, one-based `repetition`, and
`from`/`to` in seconds.

```mooncram
$ echo 'let muted = s("bd").gain(0); let unused = silence(); song(bpm(480), section("a", 1, muted), part("p", "a"))' | moondsp render --layers --tail 0 - | sed -n '/^warning:/p'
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
$ echo 'bpm(480); s("bd")' | moondsp render --cycles 1 --tail 0 --out "$TMPDIR/peak.wav" --normalize -1 - | sed -n '/^WAV peak normalization:/s/ (.*//p'
WAV peak normalization: -1.00 dBFS
```

```mooncram
$ printf 'preserve' >"$TMPDIR/silent.wav" && echo 'bpm(480); silence()' | moondsp render --cycles 1 --tail 0 --out "$TMPDIR/silent.wav" --normalize=-1 --format json - >"$TMPDIR/silent-report" 2>"$TMPDIR/silent-error"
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
$ mkdir "$TMPDIR/unwritable.wav" && echo 'bpm(480); s("bd")' | moondsp render --cycles 1 --tail 0 --normalize=-1 --out "$TMPDIR/unwritable.wav" --format json - >"$TMPDIR/rejected-report" 2>/dev/null
[1]
```

```mooncram
$ test ! -s "$TMPDIR/rejected-report"
```

```mooncram
$ echo 's("bd sd")' | moondsp render - 2>&1
error: the score does not end: pass --cycles
[1]
```

```mooncram
$ moondsp render tests/cram/fixtures/mistake.mini
tests/cram/fixtures/mistake.mini:2:33: The saw signal is inside the pattern quotes. Move it outside, for example: note("C4").lpf(saw.range(500, 3200))
[2]
```

```mooncram
$ moondsp render --tail=-1 tests/cram/fixtures/two-layers.mini 2>&1
error: invalid value '-1' for '--tail': expected seconds from 0 to 3600
[1]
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

An unknown name lists the sounds it could mean, local ones included.

```mooncram
$ echo 's("breaht")' | moondsp check --sample-bank "$localbank" -
-:1:4: unknown drum or sample name 'breaht'; did you mean 'breath'?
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
$ echo 's("breath")' | moondsp render --sample-bank "$localbank" --cycles 1 --tail 0 --events "$TMPDIR/local.jsonl" --out "$TMPDIR/local.wav" --normalize -6 - > /dev/null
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
$ mix() { moondsp render "$score" --cycles 3 --tail 0 --format json --out "$wav" "$@"; }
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
$ moondsp render "$score" --cycles 1 --tail 0 --out "$wav" --events "$events" >/dev/null && test "$(wc -c < "$wav")" -lt "$(wc -c < "$TMPDIR/plain.wav")" && wc -l < "$events"
5
```

```mooncram
$ mix --events "$events" >/dev/null && cmp "$wav" "$TMPDIR/plain.wav" && python3 tests/cram/check-onsets.py "$events" "$TMPDIR/report"
```

```mooncram
$ mix --events "$TMPDIR/solo" --layers --normalize=-1 >/dev/null && cmp "$events" "$TMPDIR/solo"
```

```mooncram
$ moondsp render "$score" --cycles 3 --tail 0.1 --events "$TMPDIR/tail" >/dev/null && cmp "$events" "$TMPDIR/tail"
```

```mooncram
$ echo 'bpm(480); s("bd*256")' | moondsp render - --cycles 2 --tail 0 --events "$events" --format json > "$TMPDIR/report"
```

```mooncram
$ python3 tests/cram/check-onsets.py "$events" "$TMPDIR/report" dense
```

```mooncram
$ echo 'silence()' | moondsp render - --cycles 1 --tail 0 --events "$events" >/dev/null && test -f "$events" && test ! -s "$events"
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
$ moondsp render "$score" --cycles 1 --tail 0 --out "$events.tmp" --events "$events" >/dev/null && head -c 4 "$events.tmp" && echo && wc -l < "$events"
RIFF
5
```

```mooncram
$ echo preserve > "$events" && echo 's("bd*256")' | (trap '' XFSZ; ulimit -f 1; moondsp render - --cycles 2 --tail 0 --events "$events") >"$TMPDIR/failed" 2>"$TMPDIR/io-error"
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
