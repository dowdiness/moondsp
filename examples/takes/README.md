# Takes of a hand-written instrument

Change one thing in an instrument, hear both takes, and see at which frame they part.

```bash
mkdir -p takes
moon run --target native examples/takes -- takes "$(moon version)"
```

```text
steady: the steady take
push-290993: differs from the steady take from frame 290994 on, by 0.42187996581196785 at most
push-290994: differs from the steady take from frame 290995 on, by 0.4218483492732048 at most
hurry: differs from the steady take from frame 2 on, by 0.6318933069705963 at most
```

Each take is 16 seconds from a new instrument. It gives two files:

- a WAV file of the samples as they are, in one channel of 32-bit float, with no fade and no change of gain;
- a JSON file with the toolchain, the sample rate, the initial values, every operation and every later cell at its
  first frame, and the clock and the level once in 480 frames.

## What an instrument supplies

[`cell.mbt`](cell.mbt) is the whole instrument: its state, `operate` for what a player does, and `tick` for one sample.
[`take.mbt`](take.mbt) plays it in blocks, cuts a block at each operation and compares two takes. It names `Cell`. For
another instrument, put its `operate` and `tick` there, and say in `Take::render` what a hit is.

This is one instrument, so nothing of it is shared yet: which parts a second one needs would show what to share.

`moon test --target native examples/takes` replays a take in blocks of 1, 64, 128, 480 and uneven lengths, and with and
without the trace. All samples are the same, also between native and Wasm. Only the level in
the trace differs there, in its last digit.
