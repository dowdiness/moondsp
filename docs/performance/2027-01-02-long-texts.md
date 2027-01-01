# Long texts, 2027-01-02

What a text of up to 65,536 characters costs to read, after the limit of 8,192
was raised (#874). Measured on `3f9703fa` with the change, on WSL2.

## One letter in the editor

`moon bench --target wasm-gc mini/draft_edit_benchmark.mbt`: one number of a
song is changed, and the whole text is read and checked again. Every 1,400
characters are a section of eight layers, none like another, with a comment on
each. All of these songs can be played.

| Characters | Time for a change |
|---:|---:|
| 5,359 | 15.5 ms |
| 11,812 | 30.1 ms |
| 23,898 | 66.0 ms |
| 49,244 | 156.4 ms |

The time grows with the music in a text, a little faster than its length.
Comments and spaces cost almost nothing (below). A song as dense as the last one
will be felt while typing; no text could be that long before.

## Texts made to be slow

The native release command line, from start to end, at about 8,000, 32,000 and
65,000 characters. What is refused says why; the limits behind it are unchanged.

| Text | 8,000 | 32,000 | 65,000 |
|---|---:|---:|---:|
| a comment, or spaces, and one sample (played) | 73 ms | 74 ms | 74 ms |
| `let` after `let`, one of them played | 119 ms | 258 ms | 473 ms |
| one pattern of `bd bd bd …` (compiled size) | 42 ms | 125 ms | 244 ms |
| `s("bd") + s("bd") + …` (notes at once) | 29 ms | 137 ms | 434 ms |
| `stack(…)` of different phrases (notes at once) | 62 ms | 243 ms | 604 ms |
| sections (parts) | 18 ms | 27 ms | 40 ms |
| brackets, or a chain of methods (nesting) | 16 ms | 17 ms | 17 ms |
| a sound with a long sum (steps of sounds) | 726 ms, played | 9 ms | 12 ms |

In the web editor, a text of more than 30,000 characters plays and is changed while it plays, in Chromium and Firefox
(`web/live/tests/written-sounds.spec.ts`). Most of that text is comments. Not measured: how long the editor takes to draw.
