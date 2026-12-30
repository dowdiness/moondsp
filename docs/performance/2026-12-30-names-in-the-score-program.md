# Types and one function for each operation in the score program

What it cost to give the score program types for its numbers and one function for each operation
([the names](../plans/2026-12-30-names-in-the-score-program.md)), on WSL2 with 8 cores. No limit was set
beforehand. The question was whether playing a score gets slower or allocates.

[The bench](../../internal/score_program/exercise/query_benchmark_test.mbt) reads one second of a playing score
in blocks of 128 frames, follows three controls of one note for a second, and compiles eight layers.
Both sides ran in turn on pinned cores. Each number is the shortest time, in µs, of sixteen runs on Wasm-GC (release,
Node 26) and of three on Native.

| | Wasm-GC, before | after | | Native, before | after | |
|---|---:|---:|---:|---:|---:|---:|
| Steps | 234 | 226 | −3% | 199 | 194 | −3% |
| Weighted steps, Euclid | 303 | 281 | −8% | 253 | 242 | −4% |
| Time operations | 783 | 777 | −1% | 658 | 629 | −4% |
| Eight layers with patterns of controls | 1407 | 1416 | +1% | 1240 | 1120 | −10% |
| Following three controls | 271 | 267 | −1% | 247 | 271 | +9% |
| Compiling eight layers | 2919 | 3078 | +5% | 1810 | 1800 | −1% |

- "Before" is `1d5d8ce5` with the bench added. Other work ran on the machine, so all times are longer than on a
  quiet one. Against `e35a639a`, on a quieter one, the differences were the same to 1 to 5 points.
- Reading a score is not slower. Following three controls on Native is, by about 20 µs in a second of music.
- `scripts/score_admission/check-kernel.sh` counts no allocation in 1000 changes of score with their queries, on
  Wasm-GC and Native. `scripts/check-render-allocations.sh` counts as many constructions as before in every
  probe.
- `scripts/score_admission/check-work.mjs` measures the same visits, notes and reads as before in 85 blocks, and all
  stay within what was counted when the score was compiled.
- The words of 64 compiled scores, and each note, position, visit and control of about 9 seconds of them, are the same as
  before. So are the WAV files and note logs of 20 scores.

## Beside it

Compiling eight layers took 944 µs at `927df166` and 1723 µs at `e35a639a` on Wasm-GC, in the same harness. So
it comes from #835 and not from the names. Why was not looked at.
