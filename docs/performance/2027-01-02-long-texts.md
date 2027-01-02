# Long texts, 2027-01-02

What a text of up to 65,536 characters costs to read, after the limit of 8,192
was raised (#874). Measured on `3f9703fa` with the change, on WSL2.

## One letter in the editor

`moon bench --target js mini/draft_edit_benchmark.mbt`, the build that the web
editor has, and the same with `wasm-gc`: one number of a song is changed, and the
whole text is read and checked again. Every 1,400 characters are a section of
eight layers, none like another, with a comment on each. All of these songs pass
the checks of the editor, but only the first is small enough to be compiled and
played: a song that plays and has a longer text has more comments or sounds.

| Characters | JS, before | JS | wasm-gc, before | wasm-gc |
|---:|---:|---:|---:|---:|
| 5,359 | 29.3 ms | 6.1 ms | 13.3 ms | 3.4 ms |
| 11,812 | 60.5 ms | 11.4 ms | 27.8 ms | 6.5 ms |
| 23,898 | 127.6 ms | 24.3 ms | 59.0 ms | 14.1 ms |
| 49,244 | 295.7 ms | 55.9 ms | 139.5 ms | 33.8 ms |

"Before" is `64849b68`. Two things took most of it. The line of every step of a
pattern was found by counting from the start of the text, so the time grew with
the square of the length; there is now one table of lines for a text. And every
method was looked up again for each sound that there is, to see whether the sound
has an input with that name.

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

The same kinds of text in the JS build, for one letter at about 65,000
characters: `(a+a)+(a+a)+…` is the slowest, 0.7 s, then a `let` after each `let`,
0.2 to 0.4 s. All others take 0.3 s or less. A name of a name of a name … is
refused when 512 are inside each other. It was not refused before, and JavaScript
gave up at about 1,500 with "Maximum call stack size exceeded".

In the web editor, a text of more than 30,000 characters plays and is changed
while it plays, in Chromium and Firefox (`web/live/tests/written-sounds.spec.ts`).
Most of that text is comments. Not measured: how long the editor takes to draw.
