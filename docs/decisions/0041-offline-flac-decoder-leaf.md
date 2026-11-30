# ADR-0041: FLAC decoding belongs to an offline leaf, `codec/flac`, with no new dependency

- **Status:** Accepted 2026-11-30
- **Date:** 2026-11-30
- **Source:** [PR #287](https://github.com/dowdiness/moondsp/pull/287) by
  e780671166-netizen (commit `2db8138`), which ports
  [Xcsa-ee/moonflac](https://github.com/Xcsa-ee/moonflac) (Apache-2.0) at
  `151a1ac`; extraction in
  [Amp thread T-01a22a3f](https://ampcode.com/threads/T-01a22a3f-174c-759f-900c-876ce31efc4f)
- **Refines:** [ADR-0036](0036-offline-wav-codec-leaf.md), whose Decision 4
  left FLAC and whether it brings in `moonbitlang/x` to a later ADR
- **Related:** [ADR-0001](0001-layered-package-architecture.md) (layered
  package architecture), [ADR-0026](0026-sample-playback.md) (recorded
  samples; the built-in bank is FLAC)

## Context

The sample bank ships as FLAC, and offline rendering and sample loading
outside the browser will read it. PR #287 ports moonflac into `codec/flac`:
a whole-file decoder, a block-by-block stream with SEEKTABLE seek, an
incremental feeder, readers for every metadata block type, and a check of
the decoded samples against the MD5 in STREAMINFO. That check is its only
use of `moonbitlang/x`, which would be the repository's first dependency
outside `moonbitlang/core`, `moonbitlang/quickcheck`, and `dowdiness/incr`.
The port had no tests, and moonflac fixed bugs in the ported files after the
commit #287 took.

## Decision

1. **`codec/flac` is a leaf with the shape of `codec/wav`.** It depends only
   on `moonbitlang/core` (and on `moonbitlang/quickcheck` in its tests) and
   imports no moondsp package. Its public surface is one `decode` that reads
   a whole file into a `FlacFile`, which callers read but cannot build or
   change, and a `FlacError` they can match but not construct. `FlacFile`
   has the getters `WaveFile` has, with `bits_per_sample` in place of
   `source_format`, since bit depth is the only way FLAC's storage differs
   between files. There is no shared trait yet: the consumer that first
   needs one defines it there and implements it for both types.

2. **It is for offline use only**, as ADR-0036 Decision 2 says for
   `codec/wav`. `scripts/check-architecture-boundaries.sh` rejects a
   production import of it from the audio-path packages in the same way.

3. **decode does not check the MD5.** The CRC-8 and CRC-16 already reject
   any damaged byte in a frame. What only the MD5 adds is catching intact
   frames that are out of place, and each frame's coded number shows that
   without a hash: frames must keep the first frame's blocking strategy,
   and each one's number must be its index or the count of samples before
   it. Bugs in the decoder itself, the MD5's other catch, are for the tests.
   So `moonbitlang/x` is not a dependency.

4. **The package's contract rests on these principles**, with the exact
   rules in the properties of `codec/flac/flac_spec_test.mbt` and the prose
   in [`docs/audio-codec.md`](../audio-codec.md):
   - **Every stream RFC 9639 allows decodes,** at every bit depth from 4 to
     32, with every channel assignment, subframe type, and residual coding.
   - **Samples are the stream's integers at full scale ±1.** Each integer
     sample of `b` bits is divided by 2^(b - 1), which a Double holds
     exactly, so decoding stays lossless.
   - **What the stream states is checked, not trusted:** every frame's CRCs
     and coded number, the total sample count when STREAMINFO gives one, and
     that every frame and every sample fit STREAMINFO's sample rate, channel
     count, and bit depth.
   - **Damage is an error, never missing or altered samples.** Frames follow
     each other with nothing between them; decode does not skip ahead to
     the next sync code.
   - **Failures are values.** Every defect is a `FlacError`; nothing panics.

5. **Out of scope:** encoding, streaming and seek, and reading metadata
   blocks other than STREAMINFO (tags, pictures, cue sheets). Each can be
   added later without changing `decode`.

## Consequences

- ADR-0001's dependency rules hold, and `moon.mod` gains no dependency.
- Of the fixes moonflac made after `151a1ac`, the ones in the decoder are
  in: the STREAMINFO sample-rate limit of 1048575 Hz and the toolchain
  deprecations. The SEEKTABLE fix left with seek.
- Files from reference encoders are checked on every CI target without the
  encoders: `codec/flac/encoder_crosscheck_test.mbt` embeds files that
  libFLAC's `flac` and ffmpeg wrote, including an excerpt of a sample-bank
  recording, and `scripts/gen_flac_fixtures` regenerates it, as
  `scripts/gen_wav_fixtures` does for WAV.
- A file whose MD5 does not match its samples decodes. Callers that need
  that check, such as an archive verifier, compute the MD5 themselves.
- Each ported file keeps moonflac's source, copyright holder, license, and
  commit, and says the file was modified.

## Rejected alternatives

- **Checking the MD5 with `moonbitlang/x/crypto`,** admitted for
  `codec/flac` only. It adds an experimental dependency for a check whose
  remaining catch the frame numbers give.
- **Writing MD5 in the package** (about 100 lines). Code to maintain for the
  same small catch.
- **Keeping streaming, seek, and the metadata readers.** No planned use
  needs them; they were about 880 lines without tests, and the seek had a
  bug that moonflac fixed later.
- **Depending on moonflac from mooncakes.** It brings its wasm exports and
  the `moonbitlang/x` dependency, and its public surface cannot be
  narrowed.
- **A trait shared by `WaveFile` and `FlacFile` now,** in a new package
  both import. It would change `codec/wav` and fix the trait's shape before
  any consumer needs it.
