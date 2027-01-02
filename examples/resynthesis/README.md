# Play a score's chords on an instrument of your own

`moondsp` plays the piano of [tide.mini](tide.mini), and [layer.py](layer.py) puts a soft, detuned layer under it. The
script reads which notes were played, so when a chord or its spacing changes in the score, the layer follows.

It needs Python 3.9 or later and nothing else. From the root of the repository:

```sh
moon run cli/main --target native --release -- examples/resynthesis/tide.mini -o tide.jsonl -o tide.wav &&
  python3 examples/resynthesis/layer.py tide.jsonl tide.wav layer.wav mix.wav
```

`tide.wav` is the piano, `layer.wav` the layer alone, and `mix.wav` both. All three are equally long.

## Try this

- Change `C13` in `tide.mini`, or `"drop2"` to another spacing, and run the command again.
- Add `--stagger-ms 23` at its end: the notes of a chord then come in one after the other, the lowest first.
  Notes of the same pitch keep the order in which they were played.
- [between.mini](between.mini) has a rest, a repeated pitch and notes between the bar lines.

## What the script uses

The `.jsonl` file has a line for each note ([all its fields](../../docs/audio-codec.md#sync-visuals-to-a-sound)). The
script takes two: `sample`, which counts stereo frames from the start of the `.wav` of the same run, and `pitch`, a MIDI
number that can have a fraction. Each line sounds, and a drum has the pitch 60: for a score with drums, choose the lines
by their `sound`. Lines with the same `sample` are one chord. How long the sound is comes from the `.wav`.

It does not use `playback.duration_samples`. That is how long the piano's note is held, and the layer has an envelope of its
own: it rises for 0.5 s and falls by 60 dB in 4 s. Nor does it look for the root of a chord: the lowest note of a
voicing need not be it.

## Check it

```sh
python3 examples/resynthesis/test_layer.py
```

`MOONDSP` names another build of the command. It renders both scores, a changed chord, and two voicings with the same lowest and highest note.
