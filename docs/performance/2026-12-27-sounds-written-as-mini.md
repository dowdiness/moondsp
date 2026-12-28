# Sounds written as Mini is

What [ADR-0056](../decisions/0056-sounds-are-written-as-mini-is.md) costs a player. `moon bench`
on wasm-gc and WSL2, blocks of 128 at 48 kHz, from the `moon` runner, not from a
browser. One held note, with the whole player around it. Each number is the best mean
of three runs, in which the two versions took turns.

| | before (`c5139207`) | after |
|---|---:|---:|
| `bass`, not changed | 26.5 ± 1.1 µs | 26.4 ± 0.6 µs |
| `organ` | 33.8 ± 0.4 µs | 33.3 ± 0.5 µs |
| `epiano` | 30.2 ± 0.6 µs | 30.9 ± 0.3 µs |
| `brass` | 29.6 ± 0.4 µs | 29.9 ± 0.4 µs |
| `flute` | 34.2 ± 0.6 µs | 34.2 ± 0.4 µs |
| `acid` | 28.0 ± 0.4 µs | 28.8 ± 0.3 µs |
| `strings` | 30.9 ± 0.1 µs | 31.6 ± 0.4 µs |
| `marimba`, without an envelope | 20.4 ± 0.2 µs | 20.1 ± 0.3 µs |
| Five notes on `strings`, with drums | 67.0 ± 0.6 µs | 68.7 ± 0.5 µs |
| Read the built-in sounds, once | 0.35 ms | 0.42 ms |
| Make a player, once | 11.1 ms | 11.6 ms |
| `browser.wasm`, release | 395717 bytes | 415769 bytes |

A block lasts 2,667 µs. A note with an envelope takes up to 0.8 µs more, and five of
them with drums 1.7 µs, 0.06% of a block.
