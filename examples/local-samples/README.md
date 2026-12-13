# Glass Lung

Ten bars of electronica at 112 BPM. A two-bar melody repeats over a built-in
mbira, a ducked bass and a broken beat. Compare the upright piano (A) with a
synthetic voice (B), then hear the same voice cut up and reversed (C).

Run from this directory with Python 3, FFmpeg and `moondsp` on your PATH:

```sh
python3 generate.py
sed 's/lead\.begin.*;/lead;/' song.mini > B.mini
sed 's/"breath"/"upright_a4"/' B.mini > A.mini

moondsp render --out A.wav A.mini
moondsp render --sample-bank samples.json --out B.wav B.mini
moondsp render --sample-bank samples.json --out C.wav song.mini
```

The generator overwrites `voice.flac` beside `samples.json` with one second
of mono 48 kHz audio: A4 harmonics, light vibrato and seeded noise. The bank
names that file `breath`. Both lead samples have the same root, and all three
renders use the same gain, room and delay. The commands derive A and B from
[song.mini](song.mini) so edits to the hook carry through to all three.

Listen from **8.57 s** (`glass`): C jumps between quarter-second windows on
each beat. At **12.86 s** (`inhale`) the drums drop out and each note plays
backwards from 400 ms into the sample, skipping its quiet tail. At **17.14 s**
the forward hook returns. B plays forward throughout.
