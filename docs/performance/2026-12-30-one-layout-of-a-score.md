# One layout of a score, and one walk along a route

What it cost to write a score as records and to go along a route in one place
([the design](../plans/2026-12-30-one-layout-of-a-score.md)), on WSL2 with 8 cores. The question was whether playing
a score gets slower or allocates, and what the records cost when a score is compiled.

[The bench](../../internal/score_program/exercise/query_benchmark_test.mbt) reads one second of a playing score
in blocks of 128 frames, follows three controls of one note for a second, and compiles eight layers.
Both sides ran in turn on pinned cores. Each number is the shortest time in µs, of ten runs on Wasm-GC (release,
Node 26) and of two on Native.

| | Wasm-GC, before | after | | Native, before | after | |
|---|---:|---:|---:|---:|---:|---:|
| Steps | 150 | 148 | −2% | 131 | 132 | +1% |
| Weighted steps, Euclid | 192 | 197 | +2% | 169 | 167 | −1% |
| Time operations | 526 | 524 | 0% | 440 | 422 | −4% |
| Eight layers with patterns of controls | 967 | 945 | −2% | 793 | 778 | −2% |
| Sides of sides | 703 | 690 | −2% | 570 | 562 | −1% |
| Following three controls | 189 | 194 | +3% | 184 | 173 | −6% |
| Compiling eight layers | 1265 | 1217 | −4% | 1190 | 1250 | +5% |

- "Before" is `4857a8ca`.
- Reading a score is not slower.
- Compiling is about 5% slower on Native, 60 µs for eight layers. On Wasm-GC it depends on how far V8 has
  optimized the code: in five other pairs of runs it was 4 to 11% slower, and here it was not.
- `scripts/score_admission/check-kernel.sh` counts no allocation in 1000 changes of score with their queries, on
  Wasm-GC and Native.
- `scripts/score_admission/check-work.mjs` measures the same visits, notes and reads as before in 85 blocks.
- Each note, position, visit and control of about 9 seconds of 70 compiled scores, and what each was measured to
  need, are the same as before.
