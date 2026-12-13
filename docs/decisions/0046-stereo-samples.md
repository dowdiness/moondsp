# ADR-0046: Preserve recording layout by default

2026-12-13 · [#599](https://github.com/dowdiness/moondsp/issues/599). Amends
[0026 §7](0026-sample-playback.md) and [0045](0045-project-samples.md).

At `1eac3524` both codecs return interleaved values. `prepare_recording`
averages them before resampling. The CLI renders the opposite-polarity
impulse as digital silence. `Recording`, store offsets and interpolation
assume mono. Graph sample and envelope gain produce one lane, VoicePool
requires mono and reads only `left`. Sends and master already take stereo.

## One block owns a recording

Combine interleaving with the existing single arena. Each entry has one
layout, frame count and root. The block allocator counts Float scalars,
including reservations, staging and retired blocks. One second at 48 kHz
costs 192,000 bytes mono or 384,000 stereo. Interleaving puts the four
values for fractional reads together and matches the decoders and scalar
transfer order. Planar within one block has the same cost and fragmentation
but two streams of reads; separate planes would also need rollback across
two allocations. No cache speedup is assumed. One contiguous block can fail
despite enough total space, especially on small hosts. Never retry in mono.
`reserve` and `begin` take a layout and a frame count. `register` uses the
same transaction as chunked loads. `append` takes only a scalar. The store's
preallocated transaction owns the write cursor and refuses incomplete commits. Pin layout with the
block so replacement cannot change the stride under a release tail.

The arena keeps occupied block IDs in address order. Free space is the gap
between adjacent intervals or at either end. A scan compacts the ID list,
never the PCM. An interrupted first load keeps its reservation; commit shrinks
it to the actual scalar count. This replaces explicit free-block merging in
ADR-0026. The store rejects non-finite roots before acquiring a block.

`FrameCount` and `ScalarCount` are distinct single-field tuple structs.
The store checks limits at construction and checks frame multiplication
before allocation. A block owns its offset, length, layout and root. Slots
and voices share its prebuilt `Bound(BlockId)` handle. A reservation has no
published waveform. `Unbound` starts a new lookup; `Silent(layout)` does not,
even if a recording arrives later. Silence retains width for processing tails
without retaining the block. Each player owns its mutable rate cache.
Copying player state copies cache values, never a reference to the cache.
When the next position leaves the recording, the player releases its block
even if it filled the output exactly. A slice can still widen at the next
block boundary if the position remains inside the recording.

Public recordings snapshot caller-owned PCM. Offline decoding instead returns
fresh PCM to the host. The CLI registers it directly, and Live converts it to
a transferable typed array. Both reject oversized output before resampling.
Live keeps selections in the project and receipts and installed identities
in the session. Closing a port discards that session, not the selections.

## One source sets the clock

Two players duplicate rate, rounding, state transfer and lifetime decisions.
Use one player, separate interpolation from timing and read both lanes at
the same fractional frame before advancing once. Cuts and loop durations
stay in frames. This leaves one timeline for future attack analysis (#598),
slice patterns (#604) or individual grain reads (#601). No extra events or
routes for stems (#595).

`sample_player` returns one `StereoSignal`. Call `.mixdown()` for a mono
graph. A parallel mono builder could silently discard the right lane.
`SamplePlayer::fill` writes directly into an existing stereo buffer;
returning a frame value per step allocated on Wasm GC.
Resolving width from the current file at compile time fails for an empty
slot or a later mono-to-stereo replacement. Reserve two lanes, propagate
the rendered width forward through the graph and share one ADSR. A biquad
copies mono history on the first stereo block and keeps separate histories
until reset so its tail survives a subsequent mono input. A stereo-capable
delay keeps both histories warm from the beginning. History and current
input width are separate because a mono input can still have a stereo tail.
The mixer uses
the rendered width without inspecting nodes or comparing sample values.
Mono uses equal-power gains (about 0.707 each at
center). Stereo uses linear balance (unity each at center, attenuate only
the opposite side to zero at the extremes). Moving both channels would
introduce crossfeed; summing before pan would cancel the test impulse.

`channels: "mono"` explicitly requests the arithmetic mean. Omission and
`"preserve"` keep the file layout. Existing projects that require the old
sound must specify `"mono"`. Live stores this policy separately from the
decoded channel count: a mono file can be replaced with a stereo file.
Factory files and CLI replacements keep their source layout too. Reserve
the decoded frame count times the file's channel count, including for FLAC.
The project owns the worker's interleaved Float32Array. A port receives a
copy, so transferring ownership never detaches the original. Only audition
creates a planar AudioBuffer. The worklet spends at most 16,384 **scalars** per quantum regardless
of layout. Only a successful receipt replaces the previous loaded recording.
