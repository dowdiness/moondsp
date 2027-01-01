# ADR-0071: A loop file is a pass of a score that already plays

Accepted 2026-12-29 · first recorded in ADR-0057

**In short:** `--loop` lets the score play on until it has settled, and writes the next pass.
It does not add the end of a sound to the beginning of the file.

## Background

A loop file was cut from the beginning of a score. It started with the silence before the
first note and lost what still rang at its end, so the join could be heard.

Adding that ring to the beginning looks right, and is not. Ducking and the compressor at the
end work on the whole mix, so the sum differs from what is heard when the score plays on. On six
scores:

| | Error below the peak |
|---|---:|
| Ring added to the beginning | 10 to 82 dB |
| Pass after settling | 75 to 147 dB |

## Decision

- The score plays through its changes that happen once.
- It then plays as many passes as its ring lasts, and at least one.
- The next pass is written.

## Rejected

| Option | Why not |
|---|---|
| Add the ring to the beginning | See the table above |
| Settle only as long as there is a ring | A silent bass drum has none, and still ducks what follows |
| Change the tempo to fit whole samples | The join was not better |

## Impact

- Only a score that repeats has a loop.
- Two passes of a score can differ slightly. The file is one of them.
- The score is played a second time.
- With a ring of over a minute, settling stops after a minute, and the command warns that the
  join may not be exact.

## Open

- Unconfirmed: which six scores were measured, and against what. The numbers are known only from
  the removed ADR-0057.
- Unconfirmed: how the joins sound. No listening is recorded.
