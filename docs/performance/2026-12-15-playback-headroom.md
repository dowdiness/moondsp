# First use and live score changes in the browser

In [Phase 6C](../../plans/002-browser-score-admission.md#6c-measure-cold-and-sustained-headroom),
first sound after a rest exceeded one quantum in 8 of 60 trials without a
score change. In 18,000 later decision callbacks, seven exceeded a quantum
in elapsed time and none did in thread CPU time. Investigate the first
rendered note separately from accepting the score. These are whole callbacks
in headless Chromium, not measurements of adoption alone or device deadlines.

## A cold process per trial

Run from the repository root with Playwright browsers installed:

```sh
MOONDSP_VIRTUAL_AUDIO=1 npm --prefix web/live run measure:playback -- chromium 48000 pilot 570
MOONDSP_VIRTUAL_AUDIO=1 npm --prefix web/live run measure:playback -- chromium 44100 pilot 571
MOONDSP_VIRTUAL_AUDIO=1 npm --prefix web/live run measure:playback -- chromium 48000 diagnose 570
```

The [runner](../../web/live/scripts/playback/run.mjs) saves the shuffled
schedule, per-trial traces and logs, and a summary in the printed directory.
The [cases](../../web/live/scripts/playback/pilot.mjs) use the editor and
normal debounce. Wait 500 ms after observing Playing, perform at most one
action, then observe another second. Republish changes whitespace only.
The fan control starts 73 layers with followers; the refusal case edits this
to 74 and requires a live evaluation-limit refusal, not a compiler error.
Only recorded trials identify decisions. Release traces have no block labels.
Playwright's start-to-Playing interval includes automation and UI observation;
it does not identify the first output sample.

Linux orb, headless Chromium 159.0.8154.6 with `--disable-audio-output`,
128 frames, no preparation. Browser Wasm SHA-256:
`8a7f5c969bb6d2862249a045d47d70836796b002abc77e4eef6532123e522b08`.
One trial per combination of case, rate, release/recorded and trace on/off.

Repeat `pilot 571` with `firefox` and `webkit` at both rates, without the
Chromium flag. These 64 additional headless trials checked behavior only.
Firefox 159 and WebKit 27.2 each confirmed 13 acceptances and one live
refusal per rate in the recorded trials. Neither supplied callback traces
or underrun counters here. Some runs shared the orb with diagnostic work;
do not compare automation latencies across engines.

## Initial decisions and later decisions have different costs

Elapsed µs in recorded external traces. A dash means no second decision.

| Case | 44.1 kHz start | Later | 48 kHz start | Later |
|---|---:|---:|---:|---:|
| No edit | 6637 | – | 5228 | – |
| Republish | 8098 | 755 | 4900 | 416 |
| Replace | 8321 | 591 | 4558 | 447 |
| Restart | 4401 | 457 | 4125 | 322 |
| Add drums | 4184 | 786 | 3787 | 361 |
| Light Orbit | 4764 | 564 | 5053 | 454 |
| Fan, no edit | 10350 | – | 6654 | – |
| Fan, refusal | 7263 | 846 | 7412 | 1078 |

The first acceptance exceeded a quantum even in thread CPU time in every
case. Other post-start callbacks without decisions also exceeded a quantum:
27 of 5,311 at 44.1 kHz and 31 of 5,307 at 48 kHz. In the latter Light Orbit
run block 833 took 36,002 µs elapsed with only 219 µs reported thread CPU.
Elapsed stalls cannot all be attributed to DSP. Even the no-edit pattern
reported 11 and 4 cumulative underruns respectively in untraced release runs.
These counters include startup; they do not locate an audible interruption.

## A rest moves compilation into playback

Separate diagnostic traces count `wasm.CompileLazy`, `MinorGC` and `MajorGC`
intervals overlapping the same process, thread and callback. Never pool their
times with the pilot. Each of nine first graph callbacks overlapped 518 lazy
compilations and two minor GCs. The eight immediate-start cases overlapped
219–236 lazy compilations at first acceptance. With `note("~ 60")`, 105
overlapped acceptance at block 240 and 114 overlapped block 615, exactly
one second later at the scheduled first note. Adding drums overlapped seven
at the update and another seven 62 blocks later. Overlap does not quantify
the cost caused by compilation or prove that a sample reached the device.

## Repeat onsets and session transitions without V8 diagnostics

Use the same Chromium and Wasm as above. Run serially, without preparation:

```sh
export MOONDSP_VIRTUAL_AUDIO=1
for seed in 610 611 612 613 614 615; do
  for rate in 48000 44100; do
    npm --prefix web/live run measure:playback -- chromium "$rate" first-use "$seed" 5
  done
done
for rate in 48000 44100; do
  npm --prefix web/live run measure:playback -- chromium "$rate" sustained
done
```

Each round shuffles six fresh processes. All play MIDI 64 at 1 s and
1.5 s. Only `rest` omits the note at 0 s. The other cases start on the
default instrument and either repeat it or introduce one feature at 1 s.
The first note is part of the score, not a synthetic rehearsal. After
suspension, match actual onset frames from the existing ring to callback
ordinals, accounting for frame jumps and within-block offsets. Require the
piano load to complete before dispatch and the signal to produce observations.
Report medians, maxima and exceedances per condition, not tail claims from 30
starts. This measures dispatch, not the waveform after the UI gain ramp.

The [session workload](../../web/live/scripts/playback/sustained.mjs) fixes
ten new processes per rate. In each, skip 512 blocks from the initial restart,
measure the next 10,000 unedited callbacks, then issue 300 triplets: replace
one pitch, try to switch from pattern to song (RestartRequired), restart the
original pattern. Wait for each receipt. This drives the real compiler and
worklet directly through the page session. It does not measure typing, debounce
or overload. Keep every callback in the raw trace, including the excluded
startup interval and the gaps between decisions. Check p99 against 60% for
each class, p99.9 against 80% for steady playback only, using nearest ranks
per trial. Report threshold counts and variation across trials. These are
headroom diagnostics for this workload, not hardware release criteria.

## First sound is expensive even when no decision occurs

All 360 fresh processes matched the expected onset frames. Each cell below
shows median elapsed µs at 1 s / median at 1.5 s / maximum at 1 s, from 30
trials. The control played the default instrument at 0 s. The rest case had
no initial note; its first dispatch was a full second after acceptance.

| Case | 44.1 kHz | 48 kHz |
|---|---:|---:|
| Rest, first sound | 1976 / 346 / 3250 | 1981.5 / 394.5 / 12052 |
| Default tone again | 222 / 164 / 388 | 227.5 / 165 / 541 |
| Bass instrument | 234.5 / 161.5 / 425 | 210.5 / 172.5 / 516 |
| Recorded piano C4 | 424.5 / 172.5 / 1112 | 387 / 179.5 / 569 |
| Triangle pan follower | 552 / 189.5 / 1043 | 575 / 209 / 1161 |
| Room send | 424 / 177.5 / 946 | 381.5 / 181.5 / 622 |

After a rest, first sound took longer than the repeat in all 60 trials.
At 44.1 kHz it exceeded 60%, 80% and 100% of a quantum 29, 7 and 2 times;
at 48 kHz the counts were 30, 9 and 6. Six of these eight overruns exceeded
a quantum in thread CPU time too. The largest elapsed outlier (12,052 µs)
used only 2,167 µs of thread CPU. No repeat after a rest exceeded a quantum.

With an immediate opening note, **all 300 initial acceptance callbacks**
exceeded a quantum in both elapsed and thread CPU time. At 1 s none of those
300 target callbacks exceeded even 60%. One later room repeat did overrun
(4,045 µs elapsed, 223 µs CPU). These are different musical histories;
subtracting their medians would not isolate the cost of lazy compilation.

## Later decisions met the percentile targets but had elapsed outliers

The table reports min–max across ten trial percentiles in µs. Counts sum
across runs: 100,000 steady callbacks and 3,000 decisions **per row** for
each respective class. The final column counts elapsed times strictly above
60%, 80% and 100% of a quantum. Do not estimate p99.9 for changes.

| Rate | Window | p99 | p99.9 | Max | Exceedances |
|---|---|---:|---:|---:|---:|
| 44.1 kHz | Steady | 250–365 | 392–683 | 29789 | 9 / 5 / 3 |
| | Replace | 375–980 | – | 4045 | 2 / 2 / 1 |
| | RestartRequired | 311–669 | – | 3088 | 2 / 1 / 1 |
| | Restart | 561–1070 | – | 2021 | 3 / 0 / 0 |
| 48 kHz | Steady | 248–358 | 385–890 | 10004 | 8 / 8 / 6 |
| | Replace | 458–776 | – | 6127 | 5 / 2 / 1 |
| | RestartRequired | 378–691 | – | 12206 | 3 / 2 / 1 |
| | Restart | 604–1027 | – | 6878 | 5 / 4 / 3 |

Thread CPU ranged from 117 to 384 µs for the nine steady overruns and 194
to 1,978 µs for the seven decision overruns. Five of six steady overruns
at 48 kHz came from one trial. Do not treat these callbacks as independent
samples or infer a particular scheduler or GC cause from elapsed time alone.
Outside those windows there were 76 overruns before acceptance, 20 on initial
acceptance, six in the rest of the skipped prefix and five between decisions.

**No hardware profile qualified.** The virtual output has no device-level
evidence of continuity, startup latency or preservation of the opening note.
The repeated comparison covers the named pattern and transitions only. It
does not establish tails for the heavy fan, other formats or other browsers.
Do not change admission limits based on this run.

## A private first note reduces cold work but leaves graph startup exposed

For [Phase 6D](../../plans/002-browser-score-admission.md#6d-change-only-what-a-failing-case-justifies),
Live now plays one 48 kHz block in a fresh worker instance before creating
the worklet. The worker receives only the module. The recorded build times
the whole worker lifetime on the page, including launch and termination.
The worklet still initializes its own Player, sample store and arena.

The isolated 48 kHz comparison used the same binary with and without
warmup, three fresh processes per opening case. Immediate opening medians
fell from 5,277 to 2,090 µs, and first sound after a rest from 2,095 to
698 µs. Separate diagnostic traces counted 221 → 30 and 114 → 8 lazy
compilations respectively. These traces do not establish a timing bound.

The integrated run used Chromium 159.0.8154.6, virtual output and browser
Wasm SHA-256 `5fd14c7708fbd2a4ee8767c260ce25b4de6bce47f1666f9285924500a519413b`.
Repeat the six first-use cases three times per rate:

```sh
MOONDSP_VIRTUAL_AUDIO=1 npm --prefix web/live run measure:playback -- chromium 48000 first-use 570 3
MOONDSP_VIRTUAL_AUDIO=1 npm --prefix web/live run measure:playback -- chromium 44100 first-use 570 3
```

All 36 histories matched the expected onset frames. Values are medians
in ms; the last two columns show median / maximum for 15 immediate starts
and three delayed starts per rate. The first callback precedes acceptance.

| Rate | Worker | First callback | Immediate | After 1 s rest |
|---|---:|---:|---:|---:|
| 44.1 kHz | 27.635 | 9.001 | 1.347 / 9.987 | 0.457 / 0.492 |
| 48 kHz | 27.490 | 7.428 | 1.259 / 2.396 | 0.484 / 0.570 |

The one immediate overrun (44.1 kHz, signal case) used 2.727 ms of CPU
against a 2.902 ms quantum. No delayed opening exceeded a quantum. Across
these traces, 112 callbacks before acceptance exceeded one quantum, 37 also
in CPU time. Sixteen later callbacks exceeded it in elapsed time only.
The first empty callback remains a separate problem from playing a note.

One additional sustained session per rate used the same 512-block skip,
10,000 steady blocks and 300 triplets as above. None of 1,800 decisions
exceeded a quantum. One steady callback per rate did: 8.526 ms elapsed /
0.353 ms CPU at 44.1 kHz and 2.944 / 2.937 ms at 48 kHz. The latter needs
separate investigation; elapsed scheduling delay alone cannot explain it.
This smaller repeat does not replace the 6C trial counts or hardware tests.

## Binding at onset reduces setup work but not enough for the first callback

On 2026-12-15 the [D2 implementation](../../voice/voice.mbt) replaced each
compiled note row's per-key closures with one source. The comparison here
uses the warmed build above and release Wasm SHA-256
`c698ccd2961e4b4e72ff3d52397f556477e7a319354ad468c199d0bfb44ee166`.
Neither build shares compiled voice graphs or moves sample generation.

At both rates graph setup went from 46,853 to 41,605 Wasm GC constructions.
Module startup added two. Sample setup stayed at 344,326 / 374,746, and
connection plus observation setup at 276. Polling, rendering and reading
the first empty block after setup constructed nothing. The following 1,536
blocks per rate matched the old counts block for block, with identical PCM,
clocks, observations, arena contents, receipts and status. Counts are executed
construction instructions, not bytes or GC events.

Run `scripts/check-render-allocations.sh` for the local reference replay and
the [instrumented lifetime check](../../scripts/score_admission/check-work.mjs).
Across 110 windows it verified 15,093 physical source disconnections before
retirement or reuse. Reversing reset order in that build failed as expected.
The [Quint check](../../specs/score-arena/binding.qnt) exhausted 321,960
states and detected eight faults. The native allocation gate and all 17
CLAP allocation intervals passed. The latter produced byte-identical PCM
to the isolated control. No DAW or device measurements are implied.

Repeat the `first-use 570 3` commands above with virtual output. The same
Chromium version ran serially, separately from diagnostics. All 36 onset
histories matched. Elapsed µs, median / maximum, with overruns in parentheses:

| Rate | First empty (18) | Immediate (15) | After rest (3) |
|---|---:|---:|---:|
| 44.1 kHz | 7103.5 / 21331 (18) | 1522 / 6099 (2) | 641 / 865 (0) |
| 48 kHz | 6484 / 35517 (18) | 1387 / 4171 (1) | 651 / 1098 (0) |

All first empty callbacks exceeded a quantum in CPU time too (medians
4,900.5 / 4,911.5 µs). This callback builds the graph for the observed
block size before the page can submit a score. In separate 48 kHz diagnostic
traces all nine first callbacks overlapped 63 lazy compilations and one minor
GC. This does not apportion the time. Moving that work into the constructor
would still occupy the audio thread. Across the 36 traces, 137 callbacks
before acceptance exceeded a quantum, 37 also in CPU time. The three immediate
overruns used 1,617, 2,289 and 1,474 µs of CPU. Nine later callbacks exceeded
the elapsed budget only. None was the target or repeat at 1 s or 1.5 s.

One trial per rate of the same `sustained` workload (first trial only):

| Rate | Steady p99 / p99.9 µs | Replace p99 | RestartRequired p99 | Restart p99 |
|---|---:|---:|---:|---:|
| 44.1 kHz | 269 / 500 | 480 | 442 | 985 |
| 48 kHz | 244 / 363 | 591 | 774 | 767 |

No overrun in 20,000 steady blocks or 1,800 decisions. The earlier 48 kHz
CPU outlier did not recur; its cause remains unknown. Outside these windows
six callbacks before acceptance ran over, as did one non-decision callback
at 44.1 kHz (3,139 µs elapsed, 197 µs CPU). The short repeat cannot establish
tail stability or device continuity. Keep the original qualification criteria.

The behavioral `check` runs passed at both rates in Chromium, Firefox and
WebKit. One WebKit capture initially suspended with five publications but
only four decisions. Recorded behavioral checks now wait for each receipt
before continuing. The timed workloads do not use this wait.

## Phase 6F-4: correct decisions did not guarantee headroom

Run each command separately from the repository root. Keep the entire printed
directory. The [offline evaluator](../../web/live/scripts/playback/qualification.mjs)
checks the recorded build against the trial plan before reading each capture.

```sh
MOONDSP_VIRTUAL_AUDIO=1 npm --prefix web/live run measure:playback -- chromium 48000 sustained
MOONDSP_VIRTUAL_AUDIO=1 npm --prefix web/live run measure:playback -- chromium 48000 response
MOONDSP_VIRTUAL_AUDIO=1 npm --prefix web/live run measure:playback -- chromium 44100 response
node web/live/scripts/playback/qualification.mjs <directory>
```

Linux x64 orb, Chromium 159.0.8154.6, `--disable-audio-output`, 128 frames.
The measurements cover traced, recorded builds only. The release and recorded
worklets produced identical PCM, observations, receipts and final state in
the fixed [replay](../../web/live/scripts/playback/replay.mjs) at both rates,
including pause and resume during a sustained note. This checks behavior,
not equivalence of execution time. No physical output was captured.

| Campaign | Recorded tree SHA-256 |
|---|---|
| 48 kHz sustained | `af28f1023362897dd97c91f043c1a9cc0bf81fe0f111b7b30ef8d89fe5bc84f6` |
| 48 kHz response | `cd5751c38d1f9caf5870873deb0a3b22bfda0f7f3020dc92d3d6458811790ec3` |
| 44.1 kHz response | `dfb67653d9a7542b0896a743887ac345bda1422c3bb3ca67330b1aa65a213149` |

### Five of ten 48 kHz processes missed the steady p99.9 budget

All 9,010 decisions matched. The [fixed criteria](../../plans/002-browser-score-admission.md#6f-1-freeze-the-claims-before-measuring)
apply to each process separately. Worst per-process p99 in µs: steady 407,
Replace 1,523, RestartRequired 3,350 and Restart 3,996 against 1,600.
In trial 4 the three transitions had 3, 7 and 11 excesses respectively
(allowance 3). In trials 1, 2, 4, 5 and 9, steady playback without edits
exceeded 80% of a quantum 14, 15, 18, 11 and 11 times (allowance 10).
The worst steady p99.9 was 3,527 µs. Replace passed all ten trials.

Every callback over 2,666⅔ µs appears below, including those outside the
fixed windows. CPU time measures only the worklet thread.

| Callback | Elapsed overruns | Also over in CPU time | Maximum elapsed µs |
|---|---:|---:|---:|
| First empty | 10 | 10 | 33,184 |
| Other empty | 27 | 0 | 23,189 |
| Initial score | 3 | 2 | 9,058 |
| Following 511 callbacks | 2 | 0 | 3,161 |
| Steady | 72 | 1 | 35,071 |
| Between windows or decisions | 11 | 0 | 8,738 |
| Replace | 6 | 0 | 6,624 |
| RestartRequired | 6 | 0 | 21,587 |
| Restart | 7 | 0 | 8,906 |

Three streaks reached three callbacks, ending before start (trial 0),
during steady playback (1) and on Restart (4). After the first empty block,
CPU overruns occurred at trial/block 0/113, 0/2531 and 9/105. None was a
later score change. Each trial had one frame discontinuity at block 1
(896–1,408 frames). The virtual browser reported 94 underrun events in
total, without a callback mapping. Neither low thread CPU nor these counters
identify a cause or prove audible loss.

### Operation time and musical time have different endpoints

The [response workload](../../web/live/scripts/playback/response.mjs) starts
30 fresh processes per rate. It clicks Play, Pause and Resume, then changes
one character in `note("60").iter(3).ply(8)` and in Light Orbit, eight
times each. It alternates ABBA and BAAB across processes, where A replaces
the document and B replaces just the character. The intervening refusal
and explicit restart are checked separately. The page times CodeMirror
dispatch through receipt, not keypress or paint. Worker time covers score
publication on its own clock. Draft time includes dispatch. Do not sum
these columns.

At 48 kHz, p95 from Play to graph readiness was 213.630 ms, and to receipt
581.735 ms. Resume to receipt was 14.550 ms. Submission and a later Playing
status bounded p95 first render completion at 237.120–587.130 ms for Play
and 1.290–89.310 ms for Resume. Receipt alone cannot establish completion.
Only 28/30 external traces matched: trial 20 had one extra mark after the
snapshot, and in trial 28 a nested call ended 1 µs outside its parent.
No trace p95 was computed. The recorder now closes status marking at the
snapshot; the nesting rule remains strict.

48 kHz, ms. Each cell summarizes four observations per process by median,
then takes the median across processes. The last column instead bounds the
p95 of the 30 within-process median times to adoption.

| Input | Dispatch | Draft | Debounce | Worker | Receipt | Adoption p95 |
|---|---:|---:|---:|---:|---:|---:|
| Pattern, full | 5.2 | 9.9 | 204.0 | 1.5 | 226.5 | 224.9–233.3 |
| Pattern, single | 5.5 | 9.8 | 203.7 | 1.6 | 227.0 | 227.0–237.9 |
| Orbit, full | 41.0 | 75.1 | 203.4 | 14.9 | 302.3 | 294.1–315.3 |
| Orbit, single | 33.9 | 66.7 | 204.6 | 14.5 | 293.7 | 293.5–312.1 |

For Orbit, full replacement took longer to reach receipt in 23/30 processes.
The median paired difference was +9.48 ms, versus +10.86 ms to draft and
−0.006 ms in the compiler. For the pattern the receipt difference was
−0.78 ms (14/30 slower). These short runs do not explain long-session drift.
All 480 edits reached the intended version. The independent 24-slot onset
grid matched all 240 pattern intervals. In 29 the next edit arrived before
any onset; the other 211 waited 0–11,680 frames for their first onset.
This check covers scheduled notes, not the Orbit mix or physical output.
No product latency target was specified.

### The 44.1 kHz response run matched all 30 traces

After closing the recorder at suspension, the trace identified the first
completed render for Play and Resume in all 30 processes. Each duration
fell within its independently measured page interval. P95 in ms:

| Operation | Ready | Receipt | Page interval for render | Traced render |
|---|---:|---:|---:|---:|
| Play | 209.735 | 650.825 | 244.930–684.925 | 649.167 |
| Resume | n/a | 15.090 | 1.075–90.390 | 10.553 |

All 480 edits matched. Of 240 pattern versions, 29 owned no onset before
replacement. The other 211 matched the grid, with a maximum wait of 11,491
frames. Orbit receipt medians were 301.4 ms (full) and 290.9 ms (single).
Full replacement took longer in 21/30 processes, with a paired median
difference of +3.81 ms. These traces cannot fill gaps in the 48 kHz run.

### 44.1 kHz also missed steady headroom without edits (2026-12-16)

Run the `sustained` command above with `44100`. The recorded tree digest
matched the 48 kHz sustained build. All 9,010 decisions matched. In trial 5,
12 of 10,000 steady callbacks exceeded 80% of a quantum (limit 10); p99.9
was 3,187 µs against 2,322 µs. In trial 1, block 4,309, the trace placed
the end of author script execution 1 µs beyond its enclosing callback.
Keep that trial's decisions, exclude its timing and leave **all three
transition verdicts inconclusive**. Do not relax nesting or rerun only
the missing trial. The other nine trials had at most one excess over 60%
per 300 transitions of each kind and zero transition overruns.

Those nine traces had 69 overruns: nine first empty callbacks, 34 other
empty callbacks, two opening decisions, two more in the prefix, 20 steady
and two between windows or decisions. Only the first empty callbacks also
exceeded the CPU budget. The longest streak was three, before acceptance
in trials 0, 2 and 3. Across all ten sessions nine had one frame jump at
block 1; the browser counted 64 virtual underruns without attribution.

### Run queue delays coincided with all seven active overruns

In two separate 48 kHz diagnostics, replay the same sustained workload
on the recorded tree with V8 GC and Wasm lazy compilation events enabled.
Sample Linux `/proc/<tid>/schedstat` every 2 ms from Node, bracketing each
read with `process.hrtime.bigint()`. Match the renderer PID and worklet TID
to the trace. Use the last read ending before callback entry and the first
starting after return on the Linux monotonic clock. This covered all 13,827
and 13,770 callbacks. Repeat with the same intervals shifted by ±100 and
±200 ms as local controls. Diagnostics do not contribute to qualification.

Three steady callbacks, three decisions and one other callback after the
steady window ran over. All seven used 142–448 µs of thread CPU. None
overlapped a recorded worklet GC or lazy compilation. Runnable wait exceeded
1 ms in 7/7 surrounding intervals versus 1/28 controls. The largest steady
outlier took 20,407 µs elapsed and 142 µs CPU; 20,408 µs of runnable wait
accrued in the enclosing 29,063 µs interval. The samples include adjacent
work, so this supports scheduling delay without assigning an exact fraction
or explaining earlier runs. Both first empty callbacks, in contrast, used
over 5 ms CPU and overlapped 66 lazy compilations and two minor GCs each.

### A typical edit can hide a slow edit in the same session

The offline response report also ranks the **worst of four** adoption
intervals per method, material and process (`worstAdoptionP95Us`). Take
the maximum separately for each endpoint before ranking the 30 processes.
These are exploratory p95 bounds in ms, not a new gate on past runs.

| Rate | Pattern full | Pattern single | Orbit full | Orbit single |
|---|---:|---:|---:|---:|
| 44.1 kHz | 248.6–260.5 | 235.8–242.4 | 388.1–498.3 | 336.5–372.1 |
| 48 kHz | 255.6–264.1 | 238.2–247.4 | 342.7–359.2 | 311.8–352.6 |

At a proposed 250 ms edit budget, both Orbit cases already exceed the
budget before submission. The 200 ms debounce starts after draft
confirmation. Even a zero-cost compiler would not solve that delay.
At both rates two traced starts exceeded 500 ms. No traced resume exceeded
50 ms; the two missing 48 kHz traces prevent a positive conclusion there.
