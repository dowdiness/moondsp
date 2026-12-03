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
[ browser ] ← (flat exports: graph_host_*, scheduler_*, demo families)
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
  [`engine/`](../engine/) (`GraphEngine`); delegates pattern/song playback to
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
| **Scheduler Playback** | `init_scheduler_graph`, `clear_playback_input`, `push_playback_char`, `player_update_input`, `player_restart_input`, `player_play`, `player_pause`, `player_state`, `player_pending_count`, `player_skipped_count`, `player_rejected_count`, `process_scheduler_block`, `scheduler_left_sample`, `scheduler_right_sample` | Owning Player with unified source parsing, immediate acceptance, material-boundary updates, frozen Pause, and stereo rendering |
| **Scheduler Status** | `player_state`, `player_mode`, `scheduler_bpm`, `scheduler_sample_position`, `scheduler_cycle_position`, `player_pending_count`, `player_skipped_count`, `player_rejected_count` | Read transport state, accepted source mode/tempo, render position, musical-material transitions, and dropped notes without exposing route internals |
| **Diagnostics & Error Inspection** | `get_browser_last_error`, `get_browser_error_code`, `get_browser_error_length`, `get_browser_error_char`, `get_playback_error` | Numeric error codes (`BROWSER_ERROR_*`) and diagnostic messages for host inspection |
| **Compiled & Demo Probes** | `init_compiled_*`, `process_compiled_*`, `queue_compiled_*`, `init_exit_deliverable_graph`, `tick`, `tick_source`, `reset_phase` | Deterministic integration probes and fixed demo graph verification |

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

The editor displays Draft submission separately from acceptance and from
pending material transitions. One material routed to several outputs is counted
once. Retiring and newly entering material identities are separate transitions;
the status layer does not guess continuity from text or visual position.
See the [status contract](../docs/browser-api-contract.md#scheduler-status-and-introspection)
for wire fields and consumer requirements.

## Application graph API

`web/graph-engine.js` wraps the primitive graph-host ABI with promises, typed
lifecycle objects, and browser resource ownership.

```js
import { GraphEngine, Graph } from "./graph-engine.js";

const context = new AudioContext();
await context.suspend();

const engine = await GraphEngine({ context });
const sound = await engine.mount(Graph({}, g => ({
  output: g.gain(g.oscillator("triangle", 220), 0.1),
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

`mount` accepts only opaque values created by this module's `Graph` function,
not raw descriptions or cloned graphs. The private browser description is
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
graph analyzer and compiler as `GraphEngine::mount`; error node indices are
positions in the description. JavaScript does not contain a second graph compiler or DSP
implementation. Use `Graph(params, build)` to create this description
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
them with `MountedGraph::set_all`.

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
`MountedGraph` handles from `engine` instead.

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
to `GraphEngineError` values.

## Scheduler playback ABI

The Player accepts immutable `@mini.PlaybackInput` envelopes for Pattern and
arranged Song source. Raw source strings are no longer accepted by this ABI:

1. Call `init_sample_store(sample_rate)` once, before audio starts, then
   `init_scheduler_graph(sample_rate, block_size)`, which builds the player
   over that store and is refused without it.
2. Call `clear_playback_input`, then send the UTF-16 code units of
   `PlaybackInput::encode_wire()` with `push_playback_char`.
3. Call `player_update_input()` to accept Current song without rewinding, or
   `player_restart_input()` to validate and start the submitted input from zero.
4. Use `player_play()` to start/resume Current song and `player_pause()` to freeze it.
5. Call `process_scheduler_block`, then read left and right samples.

Owner acceptance is immediate, not tied to a render boundary. Changed materials
may remain Pending until their next entry. Invalid source leaves accepted music
unchanged. A paused render emits silence without advancing voices, effects, or
transport; the worklet remains active. Finite songs reach Ended and retain their
tails. Updating Ended changes the song that the next Play starts.

`web/live` keeps one main-thread `Draft` across AudioContext lifetimes. Every
CodeMirror transaction is applied in order, including same-text replacement;
`prepare()` freezes source and exact witnesses together. The scheduler preserves
those origins through pending material boundaries, but does not yet emit source
highlighting observations.

At the MessagePort boundary, Update/Restart use `{ type, id, input }`, where
`input` is the schema-2 JSON string `{ schema: 2, text, draft? }`. A caller
with a Draft sends its prepared input, whose `draft` carries the version and
source map. A caller without one sends `{ schema: 2, text }`, and the player
prepares it as a Draft with no history would, so its events still carry
origins, local to that text (ADR-0040). Whether the text is a pattern or a
song is read from the text. Play/Pause contain no input. A receipt names its
request ID; it does not repeat the input. Malformed witnesses are rejected,
never retried as plain text. The worklet passes the wire to the Wasm
unread; all validation happens there.

Source is limited to 8192 UTF-16 code units; the complete wire envelope is limited
to 2097152. The receiver validates integer IDs, UTF-16 ranges, complete atom and
binding coverage, and resolved targets before the existing workload admission.
Rejection preserves accepted source, clocks, voices, and pending material.
Automatic editor updates allow one in-flight request plus the latest unsent
input. Manual Update/Restart discard older unsent automatic work without waiting
for that request.

| Result | Meaning |
|---|---|
| `0` | Operation accepted |
| `1` | Invalid source, unavailable song, or unrepresentable request |
| `2` | Playing/Paused update arranged differently requires Restart (ADR-0033) |

Read errors through `get_playback_error` or its length/character pair. The
worklet's `player-receipt` names the result as `outcome`: `accepted`,
`rejected`, or `restart-required`, with the diagnostic `message` on refusals.
`player_state` reports 0 Empty, 1 Ready, 2 Playing, 3 Paused, 4 Ended, or 5 Fault.
`player_pending_count` and `player_skipped_count` distinguish waiting material
changes from finite additions that cannot enter during the current occurrence.
`player_rejected_count` counts notes dropped during this Play or Pause because
an onset value lies outside its domain; it is 0 in every other state.

Author `bpm(90);` in source; omission means 120 BPM, with four beats per
cycle. Patterns repeat, arrangements are finite unless suffixed with
`.repeat()`. Repetition preserves release and effect tails. Restart clears
them only after the new source has been accepted.
`set_scheduler_bpm` and `set_scheduler_gain` remain lower-level controls outside the Player command API.

## Demo and compiled export families

The remaining public functions are explicit AudioWorklet ABI families used by
repository demos and integration probes:

- `tick`, `tick_source`, and `reset_phase` for the original oscillator demo;
- `init_compiled_*`, `process_compiled_*`, and sample readers for compiled mono
  and stereo demonstrations;
- `queue_compiled_*` and `set_compiled_*` for hot-swap and topology-edit demos;
- `init_exit_deliverable_graph` and its controls for the integrated graph;
- `get_browser_*` for numeric error codes and text diagnostics.

These are fixed demo templates, not a general graph-authoring interface.

```moonbit
///|
test "demo oscillator reset is deterministic" {
  @browser.reset_phase()
  let first = @browser.tick(freq_hz=440.0, sample_rate=48000.0)
  let second = @browser.tick(freq_hz=440.0, sample_rate=48000.0)
  assert_true(first == 0.0)
  assert_true(second != first)

  @browser.reset_phase()
  @debug.assert_eq(@browser.tick(freq_hz=440.0, sample_rate=48000.0), first)
}
```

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
