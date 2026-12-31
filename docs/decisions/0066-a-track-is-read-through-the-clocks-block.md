# ADR-0066: A track is read through the clock's block

- **Status:** Accepted
- **Date:** 2026-12-31
- **Related:** issue #882, issue #440, issue #444, issue #666

## Context

Several tracks can share one clock. One caller advanced the clock with `Clock::begin_block(frames)`, and each track then had to
call `Track::begin_block()`, once, after it. Nothing in the types held that order.

Measured at 48 kHz and 120 BPM with a step every 6,000 samples and blocks of 6001, 100, 5900 and 6000 frames: a track opened before
the clock in each callback got nothing in the first block, then every step one block late. The step at offset 6000 arrived in the
100-frame block. Every status was `Ready`.

It was found in an embedded instrument whose drum part owns the clock and whose bass reads a track of its own on it. The bass carried
`guard track.begin_block() is Ready else { panic() }` for states it could not reach: a track never returned `ClockExhausted`.

Four shapes were built and measured before this one was chosen.

## Decision

1. **`Clock::next_block(frames)` returns the `Block` it opened, and a track is read with it**: `track.next(block)`,
   `track.next_hit(block)`. Without a block there is nothing to call. A part that owns a clock hands the block to its followers.
2. **A `Block` is a number**, not an object of the clock. A block kept from an earlier callback has no steps.
3. **A step arrives in its own block or not at all.** Steps left unread when the clock moves on are dropped. Nothing is refused,
   and nothing is played late. This takes back the refusal of #440.
4. **There is no status.** `None` means that the clock opened no block: it is stopped, or it is running and at its limit.
5. **A track opens a block at its first read of it**, and takes edits, cue and timing then.
6. **Both reads return the track's one reused view.** `NextStep`, the value to keep, is gone.
7. **There is no `Sequencer`.** It held one clock and one track so that a block could be opened on both in one call. A track now
   needs no such call, and what was left only passed calls on to the clock.

## Alternatives considered

- **A refusal from `Track::begin_block` when the clock has not moved.** From the second block on the clock has always moved, to the
  block before. It catches the first block only.
- **One block object per clock, and a clock that refuses while a track has unread steps.** A block kept once stays valid for ever
  and brings the fault back. One part that stops reading stops every part, and a track that was dropped can never be read to its end.
- **A block with an explicit end.** An owner that ends the last block at the top of its next render brings the fault back, and
  a forgotten end stops time.
- **`Track::open(block)` and reads without the block.** A forgotten `open` is a silent part.
- **A status beside the block.** An enumeration that holds a block is built for each block on WasmGC. Two calls to see one result
  let a caller skip the second.

## Consequences

- A caller that keeps the block of each callback and reads with it at the top of the next one, a block it did not read before, still
  gets its steps one block late. MoonBit has no value that can be used only once.
- A block of another clock is read if both clocks happen to be at the same number.
- A reader that stops early loses the rest of that block and is not told.
- Between `next_block` and a track's first read, its playhead has the new position and the old pattern.
- An instrument that owns a clock shows `@transport.Block` in what its render returns.
