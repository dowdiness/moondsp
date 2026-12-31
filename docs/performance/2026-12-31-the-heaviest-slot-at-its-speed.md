# The heaviest slot at its speed

What a refusal names as heavy is chosen at the width at which a sequence is read there (#800). `PatternExpr::cost_shares` runs
when a score is over a limit, and once for the report of the command. It does not run to accept a score in the editor.

The width comes from the cost of the transform itself, so `fast`, `scramble`, `ply`, `slice` and the others need no rule each.

`score/cost_shares_benchmark_wbtest.mbt`, wasm-gc, release build, one run of each on a shared machine:

| ms | before | after |
|---|---:|---:|
| one pair at 41 speeds, 40 levels deep | 0.14 | 0.63 |
| one pair at up to 2^24 speeds, 24 levels deep | 0.06 | 0.31 |
| a sequence of 2000 | 1.3 | 1.9 |
| a sequence of 2000 at up to 2^24 speeds | 1.7 | 6.4 |
| 64 at once at speeds far apart, 40 levels deep | 3.0 | 2.8 |
| 512 named sequences at once, at up to 2^24 speeds | 17 | 16 |
| 512 at once in each of 512 slots, at up to 2^24 speeds | 17 | 86 |

Widths are told apart by half an octave, within 24 octaves of one cycle, and only over a part in which a slot is chosen.
Without the last two the last row took 1300 ms.

How often the named slot was not the heaviest by itself, in 3000 random trees of sequences and chords with `fast`, `slow`,
`scramble`, `ply`, `iter`, `rev`, `slice`, a shift and a rhythm anywhere in them:

| | before | after |
|---|---:|---:|
| events | 14%, up to 24 times lighter | 0.4%, up to 1.6 times |
| work | 6.1%, up to 8.3 times | 2.6%, up to 5.8 times |

What is left has two causes. The notes that the ends of a query cut are counted once at every width. And work also grows with
the notes that a part returns, which one width for both does not tell.
