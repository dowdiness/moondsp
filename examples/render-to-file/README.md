# render-to-file

Renders a [Mini](../../docs/mini-notation.md) score offline with the
browser's standard sounds and sample bank, at the browser's initial Loop Gain
of 0.3, and writes it as a 48 kHz stereo 16-bit WAV file. It builds for the
native target only, and runs from the repository root, where it reads the
bank's recordings.

```sh
# A two-cycle song, to its end and one second of tails, into out.wav
NEW_MOON_MOD=0 moon run examples/render-to-file --target native

# Your own score, output file and length in milliseconds
NEW_MOON_MOD=0 moon run examples/render-to-file --target native -- 'note("60 [64 67]")' loop.wav 1500

# The bank's samples: generated ping and burst, and recordings
NEW_MOON_MOD=0 moon run examples/render-to-file --target native -- 'note("C4 E4 G4").s("piano_c4")' piano.wav 2000

# Check it
ffprobe out.wav
```

Without a length, a song renders to its end and one more second; a pattern
plays forever, so it needs a length. The first command prints
`wrote out.wav: 960044 bytes`, and ffprobe reports `pcm_s16le`, 48000 Hz,
2 channels, 5 s: two cycles at the default 120 BPM, then the tail.

- `@render.render` plays the score on a `Player` with `@sounds.standard()`
  and `@wav.encode` writes the samples.
- `@sounds.load_generated` installs `ping` and `burst`. The example prepares
  and registers each recording in `web/live/public/samples/vcsl/` separately
  with the same offline decoder as the CLI.
- `io.c`, built as a native stub, reads and writes the files. It takes the
  path as UTF-8, which Windows' `fopen` does not read, so non-ASCII paths
  fail there.
