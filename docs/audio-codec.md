# Audio codec: WAV (`codec/wav`)

`codec/wav` gives moondsp a pure MoonBit WAV reader and writer, with no FFI; it builds for js / wasm-gc / native.

| Package | Responsibility | Dependencies |
|---|---|---|
| `codec/wav` | RIFF/WAVE decoding and encoding | core only |

## WAV (`codec/wav`)

`decode` reads RIFF (little-endian) and RIFX (big-endian) files in PCM u8/i16/i24/i32 and IEEE
float32/64, including WAVE_FORMAT_EXTENSIBLE, and skips unknown chunks. `encode` writes RIFF, with
EXTENSIBLE for more than 2 channels.

```moonbit
// Decode: interleaved finite Double samples (PCM in [-1, 1))
let file : WaveFile = @wav.decode(bytes)
file.sample_rate() // Int
file.channels()    // Int
file.samples()     // ReadOnlyArray[Double] (interleaved by channel)
file.source_format() // WavSampleFormat

// Encode: six sample formats; more than 2 channels writes EXTENSIBLE; an odd data chunk is zero-padded
let bytes : Bytes = @wav.encode(format=PcmI16, sample_rate=48000, channels=2, samples~)
```

Samples are finite reals with nominal full scale ±1. PCM rounds to the nearest step, ties to
even (as ffmpeg does), and clamps; float formats do not clamp. Both directions raise `WavError`
for anything a WAV file could not describe exactly, so every decoded file can be encoded again.

## Support matrix

| Capability | js | wasm-gc | native | Notes |
|---|---|---|---|---|
| WAV decode/encode | ✅ | ✅ | ✅ | Pure MoonBit, no FFI |

## Tests

The contract of `codec/wav` is defined by the QuickCheck properties in
[`codec/wav/wav_spec_test.mbt`](../codec/wav/wav_spec_test.mbt), each a named rule listed at the
top of that file. Expected values come from the format itself, not from the code under test, and the
generators favor full scale, half steps, values past ±1, non-finite input, and header
fields at their limits. `wav_test.mbt` keeps hand-built examples, and
`ffmpeg_crosscheck_test.mbt` decodes three small files that ffmpeg wrote (24-bit
EXTENSIBLE, float32 with a fact chunk, and 16-bit with LIST metadata), embedded as hex, and checks that they
return exactly the samples ffmpeg was given. Regenerate it with ffmpeg on PATH:

```sh
NEW_MOON_MOD=0 moon run scripts/gen_wav_fixtures --target native
```

## License and sources

- New code in this directory follows the repository LICENSE (Apache-2.0)
- The WAV codec design follows the module of the same name in [yabaobao070510/moonvoice](https://github.com/yabaobao070510/moonvoice)
  (Apache-2.0); the code is an independent implementation
- AI tool use: the codec code was generated with AI assistance; its correctness is backed by the tests above and
  the external ffmpeg cross-check
