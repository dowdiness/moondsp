# ADR-0037: Playback reports typed observations to its host, which keeps what it needs

- **Status:** Accepted
- **Date:** 2026-11-30
- **Resolves:** the last open item of [ADR-0030](0030-players-accept-scores.md)
  ("`onsets()` and `signals()` still return the scheduler's ring types")
- **Related:** issue #295, [ADR-0029](0029-platform-free-player.md),
  [ADR-0018](0018-playback-visualization-origin-truth.md)

## Context

`Player::onsets()` and `signals()` returned the scheduler's `OnsetBuffer` and
`SignalBuffer`. Both were rings of flat `Double` rows shaped for the
AudioWorklet's JavaScript reader: a missing frame was serial 0 with start -1,
a drum hit's pitch was NaN, binding paths were written as serial triples up to
32 links, ids a JavaScript number cannot hold exactly were dropped while
recording, and the capacity was the browser's shared ring capacity, 256. The
scheduler also kept a table of at most 64 followed signals, so dense patches
lost signal values. These rings were the only reason the player's interface
imported the scheduler, and an offline renderer got the browser's wire format.

## Decision

1. **The scheduler reports what happens, to functions its host gives.**
   `observe_onsets(((Int64, EventWithOrigin[ScoreEvent]) -> Unit)?)` reports
   each tracked onset with the sample it sounds at.
   `observe_signals(((Int64, SourceAtomId, Double, Double) -> Unit)?)` reports,
   at each block start, what every sounding voice reads from each authored
   signal it follows: the block's first sample, the signal's source atom, the
   material time and the value. `None` stops. The observers run on the render
   path and must not allocate.
2. **The scheduler follows voices by voice slot.** One entry per slot of every
   pool (`BoundVoicePool::max_voices`) holds the note's controls while its
   voice follows a signal, so the table never fills; the pool decides when a
   voice stops following.
3. **The player keeps nothing.** `Player::observe_onsets` / `observe_signals`
   pass the observers to the scheduler. The player's interface names no
   scheduler type: the observers are plain function types over `pattern` and
   `identity` values.
4. **The browser host keeps what the AudioWorklet reads.** Its recorders encode
   each report into preallocated rows as it arrives, keep the newest 256 of
   each kind, merge chord tones that read one signal at one material time in a
   block into one row, and count overwritten or unencodable observations as
   dropped. The host imports `pattern` and `identity` to read what it
   encodes. The browser ABI, the row layout and the JavaScript readers are
   unchanged.

## Consequences

- An observer gets typed values: the dispatched event with its origin, frame,
  start and sound, and the signal's source atom. Each host chooses its own
  storage: the browser its wire rows, an offline renderer whatever it needs.
- Recording allocates nothing: the slot table and the wire rows are
  preallocated, and the observers are created when observation is turned on.
  The render-path allocation audits are unchanged.
- No followed signal is lost to a table limit. A value whose ids exceed 2^53
  is dropped at encoding, once per block, where it used to be dropped once
  when the voice started following it; such ids do not occur in practice.
- The scheduler reads a followed signal once per voice; merging chord tones is
  the browser's concern.

## Rejected alternatives

- **Typed rings in the scheduler, wrapped by the player.** Keeps the ring
  policy in the scheduler and adds a forwarding layer.
- **Typed rings in the player, encoded by the host when it counts.** Keeps a
  second copy of every observation and makes encoding depend on the reader
  counting before it reads fields.
- **Observer traits.** With the slot table there is one method per kind, and
  a trait would only add impl boilerplate and a scheduler type in the
  player's interface.
- **Reading the value the voice just applied instead of reading the signal
  again.** Needs per-follower state or a callback inside the voice pool's hot
  loop, for every user, to save work only while observing.

## Amendment (2026-12-28): Unboxed `(epoch, serial)` in `observe_signals`

`observe_onsets` subsequently moved from `EventWithOrigin[ScoreEvent]` to a
reusable `Onset` struct exposing unboxed `epoch() -> Int64` and `atom() -> Int64`.
`observe_signals` still required a 2-field `SourceAtomId` struct, which on WasmGC
forces either a `struct.new` per observed signal in `refresh_bindings` (violating
the zero-allocation render-path audit) or pre-allocated GC-traced `NoteRow.signals`
/ `NoteRow.param_signals` arrays populated on every onset even when observation is
disabled.

To eliminate both wasted onset allocations and per-row signal arrays while keeping
`refresh_bindings` strictly zero-allocation, `observe_signals` now reports unboxed
`(sample : Int64, epoch : Int64, serial : Int64, material : Double, value : Double)`
resolved on demand via `@read.signal_serial`, matching `Onset`'s unboxed identity
representation and removing the production `identity` dependency from `scheduler`,
`player`, and `browser`.
