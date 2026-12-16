# Editing, compilation and score adoption under load

The worklet accepted 3,000 scores at each rate. In a separate overload run,
6,000 submissions produced only 120 acceptances. The other 5,880 requests
were superseded before compilation. No publication or live receipt was left
unaccounted for. These are [Phase 6E](../../plans/002-browser-score-admission.md#6e-separate-sustained-edits-from-sustained-adoption)
results, not a real-time qualification.

## Reproduction

Linux orb, Playwright Chromium 159.0.8154.6, virtual audio, 128 frames.
Run from the repository root with the Playwright browser installed:

```sh
export MOONDSP_VIRTUAL_AUDIO=1
for mode in edits compile pressure adopt memory; do
  npm --prefix web/live run measure:playback -- chromium 48000 "$mode"
done
npm --prefix web/live run measure:playback -- chromium 44100 adopt
scripts/check-render-allocations.sh
scripts/check-native-render-allocations.py
node --experimental-wasm-custom-descriptors scripts/score_admission/measure.mjs
```

The [runner](../../web/live/scripts/playback/stress.mjs) saves bounded raw
histories and summaries in the printed directory. It starts a new browser for
each trial. Only `edits` uses the editor and its normal 200 ms debounce.
Other modes drive the actual audio session, compiler worker and worklet.
Except within a burst, each batch waits for delivery and release of the
compiler mailbox. A positive grant means the worklet has returned ownership.
The compiler may still hold the last acknowledgement until the next request.
There is no extra score or explicit collection to make the test finish.

## A decision is counted once, at the worklet

| Workload | Submissions | Superseded | Compiled | Compiler problems | Published | Accepted | Accepted during bank copy |
|---|---:|---:|---:|---:|---:|---:|---:|
| Editor, 48 kHz | 97 | 0 | 97 | 0 | 97 | 96 | 1 |
| Corpus, 48 kHz | 1,000 | 0 | 1,000 | 600 | 400 | 400 | 3 |
| Bursts, 48 kHz | 6,000 | 5,880 | 120 | 0 | 120 | 120 | 34 |
| Adoption, 44.1 kHz | 3,000 | 0 | 3,000 | 0 | 3,000 | 3,000 | 34 |
| Adoption, 48 kHz | 3,000 | 0 | 3,000 | 0 | 3,000 | 3,000 | 42 |

The editor applied all 3,000 timed CodeMirror transactions, plus the opening
score and two final checks. The timed sequence took 106.4 s with 16 ms waits
and a 320 ms pause every 30 edits. Maximum timer lateness was 154 ms.
Draft queue peaks were one change and 46 units, with one playback request
pending at most. The final invalid edit did not submit. The final song
returned `RestartRequired`. Both preserved the last accepted text and version.
The adoption count includes the opening restart. The editor trial overlapped
the allocation checks and is a behavioral test only.

The corpus repeats Light Orbit and [nine boundary inputs](../../scripts/score_admission/corpus.mjs)
100 times. Every result matched its expected class. The separate release
probe also checked all shipped examples (63 trials including boundaries).
The burst test submits 100 requests in one task, 60 times. Only the first
and last of each burst reach the compiler. In independent editor sessions,
64 queued changes and 1,048,576 charged units fit exactly. Exceeding either
closed the channel and required explicit resynchronization. Reloading and
playing a fresh score succeeded.

Each adoption cycle has two restarts and three replacements, including a
two-second release with a follower and a 73-layer restart near the evaluation
limit. This exercises tail retention across replacement, not two seconds of
uninterrupted decay between changes. The loader had queued data at entry to
128 and 138 callbacks respectively. Chromium reported 34 and 4 underrun
events. All nine histories had one frame discontinuity at block 1, before
the first decision. These counters neither locate
the cause nor certify continuous device playback.

## Fixed storage and observed memory are different quantities

Each graph reserved 12,910,592 bytes of shared memory including header and
page rounding. The separate [structural replay](../../scripts/score_admission/check-work.mjs)
observed peaks of seven distinct live images and 17,556 occupied bytes at
grant selection, not the maximum possible 130 images. No live slot was
granted. The instrumented and uninstrumented replays matched at both rates,
including a full sample chunk coincident with the 73-layer restart. Counted
Wasm made zero constructions before grant return. This excludes receipt
snapshots and ordinary rendering. Both allocation gates passed.

The 48 kHz memory diagnostic ran in control, active, active, control order.
After the initial score, each active window submitted 300 more scores and
ended on the initial pattern. Each control kept playing without updates.
Allow four seconds per window, then one second without submissions before
collecting the page heap. Repeat three times. Sample allocations at 8 KiB
intervals including collected objects. Match renderer RSS by the worklet
trace PID. These diagnostic runs cannot be used as timing runs.

| Trial | Sampled page KiB/s | Post-GC page heap change, bytes | Renderer RSS, KiB: initial → 1 → 2 → 3 |
|---|---:|---:|---|
| Control 1 | 243 | −1,824 | 245212 → 238624 → 240124 → 230896 |
| Active 1 | 282 | −44,356 | 243200 → 254284 → 258380 → 250212 |
| Active 2 | 315 | +44,516 | 242828 → 255668 → 259584 → 251180 |
| Control 2 | 265 | −1,216 | 243620 → 236616 → 228024 → 223952 |

Active RSS fell in the final window but ended 6.8–8.2 MiB above baseline.
The page heap did not consistently grow. Heap capacity varied between
7,147,520 and 7,671,808 bytes. Worker live heaps, worklet JS allocation
rate and the JIT contribution to RSS remain unknown. The page profiler
cannot attribute those bytes. Each trace showed one minor GC overlapping
the first empty callback and none overlapping later callbacks. This does
not establish absence of leaks or rule out pauses in longer sessions.

The [mailbox model](../../specs/score-arena/mailbox.qnt) exhausted 8,544
distinct states to depth 21 with four requests. Safety and eventual settlement
under weak fairness held. Negative controls detected dropped supersession,
duplicate decision and stale delivery. A witness reached settlement with
an uncollected acknowledgement. Generated histories for burst widths 1–64
also check terminal outcomes and reject corrupted decision IDs and commands.

## Phase 6F-3: one live image after each restart

The [structural replay](../../scripts/score_admission/check-work.mjs) counted
one live image of 760 bytes at each of 1,049 grant returns, with no live grant.
This is a property of this restart workload. Replacements can deliberately
keep older images alive for followers and carry. The shared reservation stays
12,910,592 bytes; touching a slot does not make its old content live.

```sh
MOONDSP_VIRTUAL_AUDIO=1 npm --prefix web/live run measure:playback -- chromium 48000 retention
scripts/check-render-allocations.sh
```

The [retention diagnostic](../../web/live/scripts/playback/retention.mjs)
uses a fresh Chromium process per condition on Linux, virtual output at 48 kHz
and 128 frames. After the opening restart, take a baseline and eight six-second
windows. Finish submissions within five seconds and keep playing until the
checkpoint. GC and sampling sit outside each window. A pilot missed its window
during concurrent checks; exclude it and run the diagnostic alone.

Each active fixed-size window visits all 131 slots in order and returns to
the opening score and slot. Check image size, accepted base, next grant and
receipt, then reconcile the complete four-agent history. The varied tour uses
[distinct pitches](../../scripts/score_admission/corpus.mjs) for 130 different
scores per window. The repeated tour republishes the opening score. The editor
dispatches a full CodeMirror change and explicitly restarts on the confirmed
draft, bypassing debounce. The direct session bypasses the editor. Each has
its own playing control without edits. The separate mixed trial repeats the
6E sequence of 300 updates and restarts per window, including the 73-layer
score. It returns to the same pattern, without fixing the slot or image size.

Collect each V8 isolate separately via CDP, then record `Runtime.getHeapUsage`.
Used heap includes runtime metadata and code, not just application data.
Read RSS and anonymous executable mappings from the sole renderer's Linux
`smaps`. Executable mappings are a proxy, not an exact JIT measurement. These
figures overlap: do not add them or subtract heap capacity from RSS. This
does not isolate the worklet heap, browser caches or allocator free lists.

### Most compiler heap growth came in the first window

Chromium 159.0.8154.6 accepted all 6,599 requests, including the seven
opening scores. Values below are changes in KiB, rounded independently.
Each pair shows baseline to window 1, then window 4 to window 8. The second
interval has **four times** as many submissions as the first.

| Route and input | Page used | Draft used | Compiler used | Executable RSS | Renderer RSS |
|---|---:|---:|---:|---:|---:|
| Direct control | +3 / 0 | 0 / 0 | 0 / 0 | −20 / +4 | −16,148 / +56 |
| Direct repeated | +16 / +6 | 0 / 0 | +867 / +15 | +664 / +56 | +2,728 / +316 |
| Direct varied | +55 / +6 | 0 / 0 | +873 / +15 | +712 / +56 | −7,708 / +652 |
| Editor control | +95 / +14 | +7 / +20 | 0 / 0 | +88 / +92 | −16,956 / +276 |
| Editor repeated | +906 / +16 | +665 / +32 | +845 / +15 | +2,068 / +40 | −3,520 / +144 |
| Editor varied | +1,156 / +1 | +661 / +32 | +847 / +15 | +1,952 / −112 | +6,736 / −1,016 |
| Direct mixed | +54 / +8 | 0 / 0 | +1,280 / +19 | +1,196 / −16 | −5,864 / +1,304 |

In the mixed trial the compiler's heap capacity grew 2,304 KiB overall,
while used heap grew 1,394 KiB. Capacity **fell** 256 KiB in the last four
windows. Renderer RSS ended 8,408 KiB below its initial value. The direct
control fell 15,780 KiB, leaving a relative difference of 7,372 KiB. Thus
the active/control gap persisted even when absolute RSS fell. This is a new
build with separate worker GCs and no tracing; it cannot attribute every
byte of the earlier 6E gap.

Two separate snapshot runs repeated the mixed sequence without timed windows.
After the opening score and 300, 1,200, 2,400, 4,800 and 7,200 more requests,
take `HeapProfiler.takeHeapSnapshot` on the compiler worker and sum `self_size`
by node type, then by name for native nodes. In both runs, from 300 onward,
`object` stayed at 1,553 nodes (57,112 bytes), `array` at 629 (91,684 bytes)
and `string` at 81,332 bytes. In the second run `code` grew from 902,708 to
2,141,604 bytes in the first 300 requests and reached 2,278,536 at 7,200.
Of 58,284 additional native bytes from 300 to 7,200, 55,760 belonged to V8's
`system / WeakArrayList`. This metadata still grew. The snapshots show no
accumulating score objects, not a bound on V8 memory. They do not measure
the timed process or the draft worker.

### Publication time did not rise with the number of different scores

Compare median requests in windows 2–4 and 6–8 within each trial. The worker
times `scores.publish` only. Request time runs from dispatch through receipt
and mailbox release; it includes scheduling and, for the editor, draft work.

| Route and input | Worker µs, early → late | Request ms, early → late |
|---|---:|---:|
| Direct repeated | 500 → 460 | 10.01 → 10.01 |
| Direct varied | 465 → 470 | 10.01 → 10.01 |
| Editor repeated | 515 → 525 | 20.20 → 21.78 |
| Editor varied | 535 → 490 | 21.39 → 22.59 |
| Direct mixed | 455 → 390 | 9.95 → 9.96 |

Both editor medians increased slightly. Individual windows fluctuated:
the repeated editor's last three medians were 27.00, 19.85 and 23.83 ms.
There was no corresponding sustained increase in direct requests or worker
service time. Keep editor responsiveness for 6F-4. One diagnostic trial per
condition cannot establish a latency distribution for release or exclude
slower growth in longer sessions.

### Phase 6F-4: later drafts did not consistently take longer (2026-12-16)

Eight fresh Chromium 159.0.8154.6 processes at 48 kHz with virtual output
each accepted one opening score and eight tours of 131 full replacements
and explicit restarts. Check the four logs, source and receipt ID for each
request. Use the [same tour](../../scripts/score_admission/corpus.mjs),
no debounce. Run repeated, varied, varied, repeated without pauses, then
again with six-second windows. For paced trials 1 and 3, collect the page,
draft and compiler isolates between windows using the [retention procedure](../../web/live/scripts/playback/retention.mjs).
Attach CDP in both paced conditions. Diagnostic tree SHA-256:
`ab19364f963c92f1a564ca28cb1a6d5898c9eb3aa271aeef145a00377fb77acb`.

Time `draft.edit` through posting the projection on the worker clock.
On the page, start before CodeMirror dispatch, sample when `whenCurrent`
resumes, and finish after receipt and mailbox release. Columns overlap.
Medians in ms for windows 2–4 → 6–8, 393 edits per interval:

| Input and pacing | Draft worker | Confirmed on page | Full request |
|---|---:|---:|---:|
| Repeated, continuous 1 | 0.50 → 0.37 | 5.39 → 5.27 | 19.51 → 18.59 |
| Varied, continuous 1 | 0.50 → 0.38 | 6.74 → 6.12 | 19.81 → 19.55 |
| Varied, continuous 2 | 0.50 → 0.37 | 6.85 → 6.33 | 19.85 → 19.55 |
| Repeated, continuous 2 | 0.51 → 0.37 | 5.65 → 4.99 | 19.36 → 17.64 |
| Repeated, paced + GC | 0.56 → 0.65 | 6.35 → 7.87 | 19.89 → 20.29 |
| Varied, paced | 0.48 → 0.37 | 6.84 → 6.14 | 19.85 → 19.70 |
| Varied, paced + GC | 0.68 → 0.61 | 11.94 → 9.46 | 21.89 → 20.14 |
| Repeated, paced | 0.52 → 0.38 | 6.45 → 5.77 | 19.89 → 19.55 |

Only the repeated forced-GC run slowed. Its highest window median to
confirmation was 10.19 ms in window 5, falling to 6.70 ms in window 8.
The varied forced-GC run moved the other way. This does not isolate a GC
effect or establish a bound beyond 1,048 edits. It supplies no evidence
for resetting a session or discarding edit history to control latency.
