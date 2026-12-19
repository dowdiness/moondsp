# Per-strike vs shared plate resonators with six Mini hits

This [#649](https://github.com/dowdiness/moondsp/issues/649) study extends the
[#394 dry plate replay](2026-12-18-dsp-plate-replay.md) with the six metal
modes from [rattle-B.mmm](../../experiments/mimium/modal/rattle-B.mmm),
full A/B audio (`dry + 0.20 * metal`) under one common output gain, spacing
sweeps, the original weak–strong–weak reference, and a characterization of
the persistent post-voice `body~` processor in `VoicePool` / `VoicePatch`.
The reusable modal primitive remains owned by `#575`; only the interaction
model lives in the test harnesses.

## Water Skipping at 48 kHz (120,000 frames, impulse 0.33)

The six zero-based sample positions come from `plate.mini` at 96 BPM:
`0 13062 22041 27756 31837 34286`. Spacing scales each position with nearest
rounding (positive halves up). Plate pairs `(c, s)` are scaled once by
`hypot(c, s)^(1/L - 1)`; the six metal modes are unchanged.

- **A (per-strike)**: each hit excites its own plate and contact detector
  (`d[n-1] <= 0.20 && d[n] > 0.20`); contact impulses sum into the linear
  metal model.
- **B (shared)**: excitations sum into one plate before a single contact
  detector feeds the same linear metal model.

| Take | L | Spacing | A contacts | B contacts | Max dry `\|B − A\|` | Closest margin to 0.20 (frame) | Dry B RMS | Wet metal RMS (`0.20 × metal`) | Wet / dry RMS |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| `l1_s100` (control) | 1 | 1.00 | 0 | 0 | 6.523e−16 | 5.327e−2 (`34529`) | 0.027833 | 0.000000 | 0.0% |
| `l4_s100` | 4 | 1.00 | 0 | 8 | 1.416e−15 | 2.052e−6 (`30042`) | 0.053010 | 0.019772 | 37.3% |
| `l4_s095` | 4 | 0.95 | 0 | 4 | 1.804e−15 | 1.571e−5 (`27435`) | 0.044767 | 0.011938 | 26.7% |
| `l4_s090` | 4 | 0.90 | 0 | 27 | 1.915e−15 | 3.141e−7 (`37837`) | 0.070088 | 0.031923 | 45.6% |

All four dry signals agree within `< 2e−15` (well below `#649`'s `5e−14`
linearity bound). Removing the detector makes A and B equivalent; on the
`l1_s100` zero-contact control, `max |out_b − out_a| = 6.523e−16`.

- `l4_s100` B contacts (8): `22696 27972 28448 28998 30043 30621 31653 34301`
- `l4_s095` B contacts (4): `26409 27435 30280 32694`
- `l4_s090` B contacts (27): `11800` followed by 26 crossings across `28776..37822`

## Original weak–strong–weak trial (`rattle-B.mmm`)

Tested separately with `0.26` at `5760`, `1.0` at `40800`, and `0.26` at
`77760` (`L=1`, 120,000 frames, 48 kHz), comparing dry plate (`A` in
`rattle-A.mmm`) against `dry + 0.20 * metal(edge)` (`B` in `rattle-B.mmm`):

| Frame window | Gesture | Max `\|B − A\|` (MoonBit Double) | `experiments/mimium/modal/README.md` | Rising edges |
|---|---|---:|---:|---:|
| `[0, 40800)` | First weak hit | 0.00000000 | 0 | 0 |
| `[40800, 77760)` | Strong hit | 0.17090816 | 0.17090816 | 9 |
| `[77760, 120000)` | Last weak hit over ringing metal | 0.00399296 | 0.00399296 | 0 |

The 9 contacts occur at `40814 41022 41390 41854 41969 42036 42426 43015 43473`
(wet / dry RMS = 34.4%). No new contact fires during the third weak hit; the
`0.00399296` residual is strictly the ringing metal tail.

## Block partitions, Float error and threshold distance

Every take in [dsp/plate_rattle_test.mbt](../../dsp/plate_rattle_test.mbt)
replays bitwise identically across block schedules `[64]`, `[128]`,
`[31, 512, 79, 1, 131]`, and a split placed directly on the first crossing
`[first_edge, 0, 1, 1, 128]` (including an empty block and two single-frame
blocks) within each precision mode.

Comparing `AllFloat`, `FloatIO` (ADR-0042: Float I/O with Double recurrence
and coefficients), and `RoundedCS` (Double recurrence with Float-rounded `c, s`)
against Double `Reference`:

| Take | Precision | B contacts | Max dry `\|B − Ref\|` | Min margin (frame) | Edge diffs vs Double |
|---|---|---:|---:|---:|---|
| `l4_s100` | `FloatIO` | 8 | 1.687e−8 | 2.041e−6 (`30042`) | exact |
| `l4_s100` | `AllFloat` / `RoundedCS` | 8 | 2.090e−5 / 2.044e−5 | 5.826e−6 / 5.156e−6 (`30042`) | `30043 -> 30042` |
| `l4_s095` | `FloatIO` / `AllFloat` / `RoundedCS` | 4 | 1.534e−8 / 2.147e−5 / 2.158e−5 | 1.571e−5..2.553e−5 (`27435`) | exact |
| `l4_s090` | `FloatIO` / `AllFloat` / `RoundedCS` | 27 | 2.696e−8 / 2.064e−5 / 2.123e−5 | 3.129e−7..9.194e−6 (`37837`) | exact |
| `wsw` | `FloatIO` / `AllFloat` / `RoundedCS` | 9 | 1.480e−8 / 7.863e−6 / 7.562e−6 | 1.551e−4..1.562e−4 (`42002`) | exact |

Keeping the modal rotation pair `(c, s)` and recurrence in Double (`FloatIO`)
stays ~100× below the tightest observed margin (`3.141e−7` at `l4_s090` frame
`37837`) and matches every edge across all five takes. Narrowing `(c, s)` to
Float (`RoundedCS` / `AllFloat`) introduces `~2.1e−5` dry drift, which crosses
`l4_s100`'s `2.052e−6` margin at frame `30042`.

## Shared tail semantics and `VoicePatch::instrument(..., body~)` evaluation

Verified in [voice/shared_body_tail_test.mbt](../../voice/shared_body_tail_test.mbt)
and [render/plate_shared_body_test.mbt](../../render/plate_shared_body_test.mbt)
using a feedback-delay resonator in `body~` vs inside `voice~`:

| Operation | Per-voice resonator (`voice~`) | Shared post-sum body (`body~`) |
|---|---|---|
| Mute one voice (`VoicePool::silence_voice`) | Tail drops to exact `0.0` immediately | Voice stops exciting; shared body keeps ringing |
| Voice steal (`max_voices = 1` + quiet 2nd hit) | Stolen voice resets; prior tail is lost | Ringing tail persists across the steal |
| Live pickup change (`body.live` / `set_body`) | Requires targeting active voice slots | Alters the already-ringing tail immediately without retriggering |
| `note_off_all()` / `set_patch(...)` | Releases gates / swaps future voice patch | Preserves shared body state and tail |
| Explicit reset (`VoicePool::silence_all()`) | Resets all voices to `0.0` | Explicitly calls `body.reset()`, zeroing the shared tail |

**Architectural conclusion**: `VoicePatch::instrument(voices~, voice~, body~)`
already provides the persistent post-voice-sum processor required for a shared
resonator body, with live pickup/damping controls (`body.live`) and explicit
reset via `silence_all()`. No additional public instrument abstraction is
needed; once `#575` supplies the reusable modal bank (and a threshold/edge
primitive) inside `graph`, `rattle-B` can be expressed directly in `body~`.

## Listening and musical trade-offs (separate from event counts)

All exported WAV takes share one common output gain (`1.931217`, 0.90 headroom
on the global peak `0.466027` in `l4_s090` B) with no per-take normalization:

- **Event counts are not loudness**: `l4_s090` has 3.4× as many contacts as
  `l4_s100` (27 vs 8), yet its wet metal RMS is only 1.61× higher (`0.0319` vs
  `0.0198`) because tightly packed contacts overlap in phase inside the linear
  metal modes, producing a continuous metallic buzz rather than 27 distinct
  clicks.
- **Timing changes interference, not just density**: tightening spacing from
  `1.00` to `0.95` cuts contacts in half (8 -> 4, wet/dry RMS 37.3% -> 26.7%)
  because the later strikes arrive partially out of phase with the three plate
  modes, whereas `0.90` aligns constructively (27 contacts, wet/dry RMS 45.6%).
- **When shared response is musically useful**: acoustic/physical percussion
  where phrasing, roll speed, and earlier hits should organically excite a
  sympathetic rattle or sympathetic string resonance — and where moving a
  pickup or damper live should shape the whole ringing body.
- **When independent per-strike voices are preferable**: tight rhythmic mixes,
  step-sequenced drums, or polyphonic parts where every identical hit in a
  score must sound repeatable regardless of what rang out a beat earlier, and
  where muting or stealing a lane should cleanly remove its energy.

## Reproduce

```sh
for t in native js wasm-gc; do
  NEW_MOON_MOD=0 moon test dsp/plate_rattle_test.mbt --target "$t" --release
done
moon test voice/shared_body_tail_test.mbt --target native
moon test render/plate_shared_body_test.mbt --target native
python3 scripts/render-plate-study.py
```

`scripts/render-plate-study.py` prints the ignored output directory under
`.codex-runtime/plate-rattle.*` containing common-gain A/B and dry WAVs,
`.f32le` dumps, `*-onsets.csv`, `*-contacts.csv`, `summary.csv`, and
`precision.csv`.
