# Eighteen built-in instruments written in the notation

What the instruments of [ADR-0054](../decisions/0054-built-in-instruments-are-written-in-the-notation.md)
cost a player that has them. `moon bench` on wasm-gc and WSL2, blocks of 128 at
48 kHz, from the `moon` runner, not from a browser.

| | 10 instruments (`6b3906af`) | 28 instruments |
|---|---:|---:|
| Read the sounds, once | 0.06 ms | 0.47 ms |
| Make a player, once | 1.60 ms | 4.84 ms |
| One block of `s("bd*4 hh*8")` with a chord on `pad` | 44.9 µs | 47.6 µs |
| `browser.wasm`, release | 350,298 bytes | 389,872 bytes |

A block lasts 2,667 µs. An instrument that no note plays costs a block about
0.15 µs. The 40 KB are mostly the reader of the notation.
