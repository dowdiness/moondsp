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
| Compiling eight layers | 909 | 961 | +6% | 1190 | 1250 | +5% |

- "Before" is `4857a8ca`.
- Reading a score is not slower.
- Compiling is about 5% slower, some 50 µs for eight layers. Each record is a value and then an array of its
  words, which is the likely cause. It was not looked for.
- On Wasm-GC that row has the shortest of five other pairs of runs, in which each pair was 4 to 11% slower. In the ten runs
  of the rest of the table it was 4% faster, and in four runs before that 49% slower. That did not come back, and
  its cause is not known. V8 optimizes the code while it is measured. With only its first compiler, where that does not
  happen, it was 5 to 12% slower.
- `scripts/score_admission/check-kernel.sh` counts no allocation in 1000 changes of score with their queries, on
  Wasm-GC and Native.
- `scripts/score_admission/check-work.mjs` measures the same visits, notes and reads as before in 85 blocks.
- Each note, position, visit and control of about 9 seconds of 70 compiled scores, and what each was measured to
  need, are the same as before.
