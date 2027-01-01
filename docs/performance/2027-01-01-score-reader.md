# `ScoreReader` in place of `ScoreVM`, 2027-01-01

What it costs to read a score without a player, before (`9501c5d1`) and after
the change for #892. Native release build on WSL2, one program after the other,
each case repeated for a second. The middle of two runs, in µs for one call,
which makes the reader and reads once.

| Case | `ScoreVM` | `ScoreReader` |
|---|---:|---:|
| `project_notation`, `bd ~ sd [hh hh] bd*2 ~ sd?` | 85 | 50 |
| `project_notation`, 32 steps | 165 | 157 |
| `project_notation`, 255 steps | 1005 | 1281 |
| `project_notation`, 16 turns of 12 notes | 849 | 1088 |
| `capture_pattern`, 8 cycles of `examples/iter-and-ply.mini` | 1295 | 1421 |
| `Pattern::events` of a phrase of five notes | 47 | 11 |

`ScoreVM` was made to read one program many times without allocating. Every
caller outside the tests reads once. The player does not use either.
