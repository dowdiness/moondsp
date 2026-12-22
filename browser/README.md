# Browser host boundary

`browser` is the low-level MoonBit-to-AudioWorklet boundary. Its MoonBit facade
exposes operations and reviewed value types; its JS/wasm-gc exports use primitive
representations for one instance. Browser transport state stays outside the
reusable DSP, graph, engine, and scheduler packages.

Most applications should not call these exports directly. Use
[`web/graph-engine.js`](../web/graph-engine.js) for graph lifecycle from
JavaScript, or use the dedicated scheduler worklet protocol for live pattern
and song playback.

## Architecture context

In moondsp's layered design, `browser` acts as the low-level WASM/Wasm-GC and
AudioWorklet transport adapter:

```text
[ Web Page / UI / Web Audio API ] (AudioContext, AudioWorkletNode)
   ↓ MessagePort / Typed JS API
[ @moondsp/browser / web/graph-engine.js ] (JS lifecycle wrapper)
   ↓ primitive C/WASM export ABI
[ browser ] ← (flat exports: graph_host_*, player_*, sample_*)
   ↓ MoonBit memory & engine objects
[ engine ] / [ scheduler ]
   ↓
[ voice ] / [ graph ]
   ↓
[ dsp ]
```

- **Upstream consumers**: `web/graph-engine.js`, `web/graph-processor.js`,
  `web/live/`, and the `@moondsp/browser` package.
- **Downstream dependencies**: Delegates graph compilation and mounting to
  [`engine/`](../engine/) (`PatchEngine`); delegates pattern/song playback to
  [`player/`](../player/) (ADR-0029) through its adapter
  `browser/internal/playback_host`, and `player` drives
  [`scheduler/`](../scheduler/); uses
  [`dsp/`](../dsp/) and [`graph/`](../graph/) for demo and probe templates.

## API quick reference

| ABI family | Key exports | Purpose |
|---|---|---|
| **Graph Host (Lifecycle)** | `graph_host_init`, `graph_host_mount`, `graph_host_command`, `graph_host_close` | Initialize engine (128-frame quantum), mount JSON graph description, transport play/pause/unmount, close engine |
| **Graph Host (Input & Controls)** | `graph_host_clear_input`, `graph_host_push_char`, `graph_host_begin_update`, `graph_host_push_update`, `graph_host_update` | Push graph JSON or atomically apply a bounded numeric update batch |
| **Graph Host (Render & Errors)** | `graph_host_process`, `graph_host_sample`, `graph_host_error_length`, `graph_host_error_char`, `graph_host_error_code`, `graph_host_error_node_index` | Render 128-sample block, retrieve output samples, read primitive error fields |
| **Scheduler Playback** | `player_init`, `player_connect_scores`, `player_pools`, `player_key_mask`, `player_pool_voices`, `player_decide`, `player_base`, `player_grant`, `player_stop_run`, `player_play`, `player_pause`, `player_process`, `player_left_sample`, `player_right_sample` | Shared score publication, block-boundary decisions, frozen Pause and stereo rendering |
| **Scheduler Status** | `player_state`, `player_mode`, `player_bpm`, `player_sample_position`, `player_cycle_position`, `player_rejected_count` | Read transport state, accepted source mode/tempo, render position, and dropped notes without exposing route internals |
| **Playback Diagnostics** | `player_error_length`, `player_error_char` | Diagnostic messages for playback host inspection |

## Public surfaces

The package has two reviewed surfaces:

1. [`pkg.generated.mbti`](pkg.generated.mbti) is the MoonBit source facade.
2. [`moon.pkg`](moon.pkg) lists the JavaScript and wasm-gc exports available to
   an AudioWorklet.

Both are pinned by [`browser_abi.baseline`](browser_abi.baseline). Run
`scripts/check-browser-abi.sh` when reviewing changes. Update the baseline only
for an intentional compatibility change.

The facade exposes operations and stable semantic value types, not mutable
browser-specific route types, pools, scheduler handles, or host state objects.
`PlaybackMode` is defined in the facade and projected exhaustively from internal
values; consumers need no internal package imports. `browser/internal/` symbols
remain private even when public for package wiring. The package is built as a
`foreign_library`, not an executable with a dummy main, so MoonBit applications
can depend on it directly.

Scheduler status serves the live editor and protocol/debug consumers. Musical
position is zero-based absolute cycles from the runtime clock, not a bar number,
wall-clock timer, or estimate of audible output. Pausing freezes it; tempo
changes preserve it. An Ended run retains its terminal position even when a new
score is accepted for the next Play. `player_mode()` returns the public
`PlaybackMode::{None, Pattern, Song}` enum to MoonBit callers, including repeating
songs in Song. Its constant-enum JS/wasm-gc representation remains `0`/`1`/`2`.
The Worklet adapter translates these to `none`/`pattern`/`song` and numeric
transport states to `Empty`/`Ready`/`Playing`/`Paused`/`Ended`/`Fault` before
publishing status or receipts. UI clients validate strings, not ABI codes.

The editor distinguishes submission, acceptance and audible dispatch. A rest
or a note that started before the edit produces no new attack.
See the [status contract](../docs/browser-api-contract.md#scheduler-status-and-introspection)
for wire fields and consumer requirements.

## Application graph API

`web/graph-engine.js` wraps the primitive graph-host ABI with promises, typed
lifecycle objects, and browser resource ownership.

```js
import { PatchEngine, Patch } from "./graph-engine.js";

const context = new AudioContext();
await context.suspend();

const engine = await PatchEngine({ context });
const sound = await engine.mount(Patch({}, p => ({
  output: p.gain(p.oscillator("triangle", 220), 0.1),
})));

engine.connect(context.destination);
await context.resume(); // Perform from a user gesture.
await sound.play();

// Later:
await sound.pause();
await sound.unmount();
await engine.close();
await context.close(); // The application, not the engine, owns the context.
```

Creation and mounting require a suspended `AudioContext` or
`OfflineAudioContext`. Mount all graphs before the first successful `play`.
Playback permanently closes mount admission for that engine.

`mount` accepts only opaque values created by this module's `Patch` function,
not raw descriptions or cloned patches. The private browser description is
deliberately narrow:

- 1–64 nodes;
- `oscillator` with `sine`, `saw`, `square`, or `triangle` and a finite
  frequency (or parameter reference);
- `adsr` with `attack`, `decay`, `release` in seconds and a `sustain` level (or parameter references);
- `biquad` with `input`, `mode` (`lowpass`, `highpass`, `bandpass`), `cutoff`, `q` (or parameter references);
- `mul` with `input0` and `input1`;
- `gain` with an input index and finite linear gain (or parameter reference);
- one terminal `output` node with an input index;
- optional `params` mapping declaring up to 256 named parameters with finite initial values, referenced by nodes via `{ "param": "name" }`.
- optional `gates` mapping declaring up to 64 names of reachable ADSR nodes.

This description is positional: node inputs and gate targets are array indices.
MoonBit decodes it, naming node `i` `"n{i}"`, and compiles it with the same
graph analyzer and compiler as `PatchEngine::mount`; error node indices are
positions in the description. JavaScript does not contain a second graph compiler or DSP
implementation. Use `Patch(params, build)` to create this description
with opaque node references rather than numeric input indices; see the
[application example](../packages/browser/README.md#updating-sound-prefer-named-parameters).

### Live parameter updates

Once mounted, JavaScript applications use named updates:
`sound.update({ params: { cutoff: 1200, volume: 0.2 }, gates: [{ target: "amp", action: "on" }] })`.
Parameters reach all referencing nodes and ordered gate actions apply in one
transaction. Invalid names or values reject the whole update with `INVALID_CONTROL`.
Mounting returns binding IDs to the adapter; updates send numeric pairs into
fixed-capacity storage, without JSON decoding or name lookup in the Worklet.
There is no raw-control JSON ABI or JavaScript `applyControls` method.
Native MoonBit callers stage controls by slot in a `ControlBatch` and apply
them with `MountedPatch::apply`.

See the [browser API contract](../docs/browser-api-contract.md) for lifecycle,
error precedence, cancellation, TypeScript declarations, and deployment.

## Primitive graph-host ABI

AudioWorklet glue uses these exports:

| Phase | Exports |
|---|---|
| Initialize | `graph_host_init` |
| Transfer JSON | `graph_host_clear_input`, `graph_host_push_char` |
| Mount and read bindings | `graph_host_mount`, `graph_host_bindings_length`, `graph_host_bindings_char` |
| Control | `graph_host_command`, `graph_host_begin_update`, `graph_host_push_update`, `graph_host_update` |
| Render | `graph_host_process`, `graph_host_sample` |
| Diagnose | `graph_host_error_length`, `graph_host_error_char`, `graph_host_error_code`, `graph_host_error_node_index` |
| Close | `graph_host_close` |

`graph_host_push_char` accepts Unicode scalar values, not UTF-16 code units.
`graph_host_command` uses `0` for play, `1` for pause, and `2` for unmount. A
returned handle of `0` means mounting failed. The JavaScript wrapper owns these
integer transport details; native MoonBit callers should use typed
`MountedPatch` handles from `engine` instead.

```moonbit
///|
test "primitive graph host mounts and renders" {
  assert_true(@browser.graph_host_init(48000.0))
  @browser.graph_host_clear_input()
  let description = "{\"nodes\":[{\"type\":\"oscillator\",\"waveform\":\"sine\",\"frequency\":375},{\"type\":\"gain\",\"input\":0,\"gain\":0.1},{\"type\":\"output\",\"input\":1}]}"
  for i in 0..<description.length() {
    @browser.graph_host_push_char(description[i].to_int())
  }

  let handle = @browser.graph_host_mount()
  assert_true(handle > 0)
  assert_true(@browser.graph_host_command(handle, 0))
  assert_true(@browser.graph_host_process(128))
  assert_true((@browser.graph_host_sample(32) - 0.1).abs() < 0.000001)

  assert_true(@browser.graph_host_command(handle, 2))
  @browser.graph_host_close()
}
```

The graph host accepts only 128-frame render quanta. It returns structured JSON
errors through its error-character functions; `web/graph-engine.js` maps them
to `PatchEngineError` values.

## Scheduler playback ABI

The worklet consumes sealed programs. It has no source or score-text buffer.

1. Initialize the sample store and graph for the actual rate and block size.
2. Bind the [reader](../web/score-reader.wat) with `connectScores` from
   [score-arena.js](../web/score-arena.js). Send the initialized memory to one compiler.
3. In that worker call `connect_publisher(new Int32Array(memory.buffer))`
   once on the matching authoring build. Submit `(id, run, restart, wire,
   catalog)` to the returned function. Retry `waiting` only in the same run.
   `published` means the worklet will decide; otherwise parse the diagnostic
   JSON. The next submission picks up the decision and retains the previous
   comparison base on refusal. No caller settles the score separately.
4. In the worklet call `boundary` before `player_process`, then read
   stereo samples. Play and Pause remain independent commands.

The editor worker owns the Draft across audio graphs. Its schema-2 wire carries
text and exact witnesses, including the version. Only the compiler sees it.
Text without history gets fresh origins. The compiler never retries malformed
witnesses as plain text. An accepted update owns future starts immediately;
sounding voices and carried starts retain their old clocks and origins.
Ended retains its tails and position until Play or an accepted Restart.

Source is limited to 8192 UTF-16 code units; the complete wire envelope is limited
to 2097152. The receiver validates integer IDs, UTF-16 ranges, complete atom and
binding coverage, and resolved targets before the existing workload admission.
Rejection preserves accepted source, clocks, voices, and carried starts.
Automatic editor updates allow one in-flight request plus the latest unsent
input. Manual Update/Restart discard older unsent automatic work without waiting
for that request.

The private decision codes are 1 accepted, 2 restart required, 3 expired,
4 repeat too short, 5 end out of range, 6 evaluation limit, and 7 fault.
An expired run has already retired its requests. A fault ends the session. The
worklet's `player-receipt` names the result as `outcome`: `accepted`,
`rejected`, or `restart-required`, with the diagnostic `message` on refusals.
`player_state` reports 0 Empty, 1 Ready, 2 Playing, 3 Paused, 4 Ended, or 5 Fault.
`player_rejected_count` counts notes that could not sound during the
current performance. Pause, the end of a song and selecting the next
score keep the count. Starting a new performance or stopping resets it.

Author `bpm(90);` in source; omission means 120 BPM, with four beats per
cycle. Patterns repeat, arrangements are finite unless suffixed with
`.repeat()`. Repetition preserves release and effect tails. Restart clears
them only after the new source has been accepted.
Submit tempo changes with the score. `player_set_gain` controls output gain independently.

## Demo and proof harnesses

Fixed compiled-graph proof harnesses (`init_compiled_*`, `queue_compiled_*`,
`init_demo`, `tick`, `tick_source`, `reset_phase`, `get_browser_*`) live in
`browser_test/` (`moonbit_dsp_test.wasm`) so the production `browser/` WASM
artifact exports only the Graph Host and Scheduler Playback APIs.

## Threading and call order

Each WASM instance is single-threaded. Module-level state persists across host
calls and has no synchronization.

- Initialize before audio starts; initialization allocates graph state and
  buffers.
- Call `process_*` only from the AudioWorklet render callback.
- Deliver queue and control changes between render callbacks through
  `AudioWorkletNode.port` messages.
- Read samples only after a successful process call and before the next one.
- Never initialize, mutate, or render the same export family concurrently.

Reinitializing a family replaces its state and must not overlap rendering.
Successful render paths use preallocated buffers; browser resource creation,
message promises, and cancellation remain JavaScript responsibilities.

## Build and deployment

Build the browser package as wasm-gc:

```sh
NEW_MOON_MOD=0 moon build browser --target wasm-gc --release
```

Deploy the matching WASM, JavaScript module, and processor together. A stale
processor/export pair is an ABI mismatch. Serve worklet assets over HTTPS or
localhost and allow their fetch and execution in the deployment CSP.

For reusable APIs, start with [`engine/`](../engine/),
[`scheduler/`](../scheduler/), or the [root facade](../README.md), not this ABI
package.
