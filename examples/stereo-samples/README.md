# Countercurrent

Fourteen bars of electronica at 120 BPM (28 seconds). From the repository root,
run with Python 3, FFmpeg and a native CLI supporting stereo sample import:

```sh
python3 examples/stereo-samples/render.py /path/to/moondsp countercurrent
```

The script writes or replaces files in `countercurrent/`, including a two-second
48 kHz stereo FLAC. Each take has its own folder, with a copy of the
[score](song.mini) and the `samples.json` it finds beside it.
The source is synthesized from scratch: a low wooden pluck on the left and a
higher glassy melody on the right, sometimes answering a sixteenth note later.

Compare `A-matched.wav`, `B-matched.wav` and `C-matched.wav` on headphones:

- **A** imports the channel mean (`"channels": "mono"`) and plays it centered.
- **B** changes only the import to `"channels": "preserve"`. Listen for the
  alternating attacks in the first four seconds, before the rhythm section enters.
- **C** keeps both channels and automates only the sample's pan from −0.8 to
  +0.8 and back over two bars. The bass, drums and mbira stay centered.

At **8 s** the eight quarter-second slices play backwards in a new order.
At **12 s** the beat drops out and the slices play at half speed under the
mbira. At **16 s** both speeds play together. The slow line fades alone at **24 s**.

`levels.json` measures the untouched renders (`A.wav`, `B.wav`, `C.wav`).
Peak and RMS use linear full-scale units; RMS averages power across both channels.
Mid and side are `(L+R)/2` and `(L−R)/2`; correlation is the normalized L/R dot
product. `mono_change_db` compares mid RMS to stereo RMS. `mono_error_vs_A`
is the RMS difference between each fold-down and A's fold-down: a near-null
for B means the parts recombine even if some stereo power disappears in mono.
The moving pan in C can change that balance. Each 16-bit listening copy uses
one constant `listening_gain` to match whole-song RMS across takes while
keeping all peaks at or below 0.9 before rounding.
