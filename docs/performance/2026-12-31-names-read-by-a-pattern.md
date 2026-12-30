# Names read by a pattern

2026-12-31. `mini/notation_syntax.mbt` reads a note name, a chord name and an identifier with one regular expression each (`s =~ re"…"`) in place of a loop over code units. This measures what reading costs after the change.

## Method

A temporary white-box benchmark in `mini` ran the old readers, copied from `2fe22554`, beside the new ones. One run reads 18 short words (`C4`, `F#m7b5/C#`, `hh_open2`, a 30-letter identifier, …) with each of the three readers: 54 reads. `moon bench --target <target>`, 10 samples, moon `0.1.20261218`, WSL2. The benchmark is not kept in the repository.

## Result

Mean time for the 54 reads, two runs each.

| View of the rest of the input | Native | Wasm-GC |
|---|---|---|
| Old loops (no view) | 0.89 µs, 0.89 µs | 0.92 µs, 1.03 µs |
| `unsafe_view` after a check that the position is not past the input (kept) | 1.09 µs, 1.10 µs | 1.02 µs, 1.03 µs |
| `unsafe_view`, position not checked | 1.03 µs, 1.04 µs | not measured |
| `get_view(start=…).unwrap_or("")` (rejected) | 1.90 µs, 1.92 µs | not measured |

- The kept form costs about 4 ns more a read on native (about 22%) and nothing measurable on Wasm-GC. Reading happens when a score is parsed, not while it plays.
- `String::get_view` gives exactly the old result at every position from the start of the input on, but on native it doubles the time of a read. It returns an `Option`, and that is the likely cost; this was not profiled.
- `s[pos:]` was not measured: it moves a start inside a surrogate pair to the next character, so the reader would report a wrong position there.

## Limits

One machine, short words, and the old loops varied by 10% between sessions. The numbers compare the forms; they are not a bound on parse time.
