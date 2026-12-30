# Types and one function for each operation in the score program

What it cost to give the score program types for its numbers and one function for each operation
([the names](../plans/2026-12-30-names-in-the-score-program.md)), on WSL2 with 8 cores. No limit was set
beforehand. The question was whether playing a score gets slower or allocates.

[The bench](../../internal/score_program/exercise/query_benchmark_test.mbt) reads one second of a playing score
in blocks of 128 frames, follows three controls of one note for a second, and compiles eight layers.
Both sides ran in turn on pinned cores. Each number is the shortest time, in µs, of eight runs on Wasm-GC (release,
Node 26) and of three on Native.

| | Wasm-GC, before | after | | Native, before | after | |
|---|---:|---:|---:|---:|---:|---:|
| Steps | 197 | 187 | −5% | 166 | 164 | −1% |
| Weighted steps, Euclid | 252 | 238 | −5% | 217 | 201 | −7% |
| Time operations | 658 | 659 | 0% | 551 | 535 | −3% |
| Eight layers with patterns of controls | 1234 | 1198 | −3% | 1090 | 962 | −12% |
| Following three controls | 234 | 232 | −1% | 211 | 231 | +9% |
| Compiling eight layers | 1723 | 1761 | +2% | 1030 | 990 | −4% |

- "Before" is `e35a639a` on Wasm-GC, and `927df166`, which is older, on Native.
- Playing a score is not slower. Following three controls on Native is, by 20 µs in a second of music.
  A second run of Wasm-GC against `927df166` gave +5% for it.
- `scripts/score_admission/check-kernel.sh` counts no allocation in 1000 changes of score with their queries, on
  Wasm-GC and Native.
- `scripts/score_admission/check-work.mjs` measures the same visits, notes and reads as before in 85 blocks, and all
  stay within what was counted when the score was compiled.
- The words of 64 compiled scores, and each note, position, visit and control of about 9 seconds of them, are the same as
  before. So are the WAV files and note logs of 20 scores.

## Beside it

Compiling eight layers took 944 µs at `927df166` and 1723 µs at `e35a639a` on Wasm-GC, in the same harness. So
it comes from #835 and not from the names. Why was not looked at.
