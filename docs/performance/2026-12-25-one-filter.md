# One filter for steady and moving cutoffs

A graph played a steady cutoff through a `Double` biquad and a moving one
through the `Float` `Svf`. Now every filter is an `Svf` whose cutoff is read
every sample and prepared again only when it changes.

`moon bench`, a saw through 0, 1 or 8 low-pass filters with steady cutoffs,
blocks of 128 at 48 kHz, on WSL2, two runs of each build. The cost of one filter
for a block is (8 filters − 0 filters) / 8:

| Target | Biquad (`4806361c`) | Svf |
|---|---:|---:|
| wasm-gc | 0.90 µs | 1.28–1.5 µs |
| native | 0.87–0.90 µs | 1.26–1.37 µs |

A block lasts 2,667 µs, so a filter takes about 0.05% of it.

Against the cookbook formulas in `Double`, noise through 200 random filters
(10 Hz to 23,500 Hz, Q 0.3 to 12) differs by less than 5·10⁻⁵ in every mode.
An impulse at 1 Hz and Q 32 differs by 4·10⁻⁴ of its peak.

The cutoff is divided by the sample rate in `Double` every sample. Multiplying
by a sample period in `Float` instead, measured side by side on a slower run of
the same machine, is about 0.2 µs less per filter and block on native and no
different on wasm-gc. The division stays, so that a cutoff can only be made with
a `SampleRate`.
