# Sounds with inputs and levels

What [ADR-0056](../decisions/0056-sounds-are-written-as-mini-is.md) costs a player. `moon bench`
on wasm-gc and WSL2, blocks of 128 at 48 kHz, from the `moon` runner, not from a
browser. One held note, with the whole player around it. Each number is the best mean
of three runs, in which the two versions took turns.

| | before (`c5139207`) | after |
|---|---:|---:|
| `bass`, not changed | 25.2 ± 0.4 µs | 25.1 ± 0.5 µs |
| `organ` | 31.0 ± 0.5 µs | 32.1 ± 0.6 µs |
| `epiano` | 28.4 ± 0.4 µs | 29.8 ± 0.3 µs |
| `brass` | 27.5 ± 0.4 µs | 28.0 ± 1.4 µs |
| `flute` | 31.9 ± 0.4 µs | 31.6 ± 0.6 µs |
| `acid` | 26.5 ± 0.3 µs | 27.0 ± 0.1 µs |
| `strings` | 28.5 ± 0.5 µs | 28.9 ± 0.3 µs |
| `marimba`, without a level | 19.5 ± 0.7 µs | 18.9 ± 0.2 µs |
| Five notes on `strings`, with drums | 63.3 ± 0.4 µs | 67.0 ± 0.5 µs |
| Read the built-in sounds, once | 0.33 ms | 0.41 ms |
| Make a player, once | 10.7 ms | 11.4 ms |
| `browser.wasm`, release | 395717 bytes | 416106 bytes |

A block lasts 2,667 µs. A note with a level takes up to 1.4 µs more, and five of them
with drums 3.7 µs, 0.14% of a block.
