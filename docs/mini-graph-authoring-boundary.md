# Mini pattern ↔ graph authoring boundary

This contract defines how MoonDsp's Mini pattern/control DSL composes with a
separate graph/topology DSL. It complements the external DSL lowering contract
and the editor preview handoff: external graph authoring still lowers validated
topology to a named `GraphDocument`, crosses into MoonDsp through
`AnalyzedGraph::analyze`, and builds validated control bindings on the
control side.

## Intended flow

```text
Mini PatternDoc / UntrackedPatternSnapshot
  -> scheduler events: ScoreEvent (Sound + ControlMap)
  -> template registry
  -> BoundTemplate for the selected AnalyzedGraph (targets and units)
  -> keyed controls / VoicePool note-on at block boundary

Graph DSL document
  -> normalized topology + declared named controls
  -> GraphDocument::of (named nodes)
  -> AnalyzedGraph::analyze
  -> BoundTemplate::of + compile/hotswap on the control side
```

Mini is the pattern/control layer. A graph DSL is the topology/template layer.
The bridge is metadata owned by the editor, host, or live-coding environment: it
selects a prepared template for a Mini event, transforms Mini control keys into
graph-facing keys, and addresses those keys to a graph or voice pool that holds
the template's bindings.

## Responsibility split

| Layer | Owns | Must not own |
| --- | --- | --- |
| Mini DSL | Text pattern syntax, rhythmic structure, event timing, each event's `Sound` and `ControlMap`, pattern snapshots, and block-boundary scheduler delivery. | DSP topology, graph node identity, graph source diagnostics, or graph recompilation policy. |
| Graph DSL authoring | Template names, topology, graph node names stable across edits, declared controls, defaults/requiredness, source diagnostics, and lowering to a `GraphDocument` plus binding declarations. | Pattern syntax, event-time scheduling, Mini drum/note semantics, or sample-accurate automation. |
| MoonDsp graph runtime | `DspNode`, `AnalyzedGraph`, compile diagnostics, validated `BoundTemplate` bindings, keyed runtime control validation, hotswap, and audio-safe processing. | Source parsing/projection, external name resolution, or deciding which template a Mini event meant. |

## Canonical control bridge

Each Mini event is a `ScoreEvent` (package `score`). Its `sound` selects the
template: `Hit(drum)` from `s("bd")`, or `Note(instrument, pitch~)` from
`note("C4")`, which plays the default instrument. Selection is a match on `Sound`, done on the control
side; a missing template is a control-side diagnostic, and nothing is parsed,
lowered, or compiled on the audio callback. A note's `pitch` is a MIDI note
number; the browser host binds it as the `note` key with `unit=MidiToHz` to
the template's oscillator frequency.

The event's `controls` are numeric `ControlMap` entries. The integration
bridge applies these rules before addressing them by key to the selected
template's graph or voice pool:

| Mini key | Mini meaning | Bridge behavior | Graph-control result |
| --- | --- | --- | --- |
| `lpf` | Low-pass cutoff in Hz from `.lpf(hz, resonance?)`. | Pass through only if the selected graph template declares/binds it to a low-pass filter. | Usually `GraphParam::Cutoff` on a mono or stereo `Biquad` whose mode is `LowPass`; runtime validation still checks sample-rate-dependent domains. |
| `lpf_resonance` | Optional low-pass resonance/Q from the second `.lpf(...)` argument. | Pass through only if the selected graph template declares/binds it to the same low-pass filter as `lpf`. Omitted arguments emit no key, preserving the template default. | Usually `GraphParam::Q` on the low-pass `Biquad`; Q must be finite and positive. |
| `hpf` | High-pass cutoff in Hz from `.hpf(hz, resonance?)`. | Pass through only if the selected graph template declares/binds it to a high-pass filter. | Usually `GraphParam::Cutoff` on a mono or stereo `Biquad` whose mode is `HighPass`; runtime validation still checks sample-rate-dependent domains. |
| `hpf_resonance` | Optional high-pass resonance/Q from the second `.hpf(...)` argument. | Pass through only if the selected graph template declares/binds it to the same high-pass filter as `hpf`. Omitted arguments emit no key, preserving the template default. | Usually `GraphParam::Q` on the high-pass `Biquad`; Q must be finite and positive. |
| `gain` | Linear gain from `.gain(g)`. | The browser host binds it to the voice frame on every instrument (`VoiceParam::Gain.binding(Gain)`), a cell of the voice's graph. | None; the voice frame scales the voice before pan. |
| `pan` | Voice pan from `.pan(p)` or `.jux(...)`. | The browser host binds it to the voice frame on every instrument (`VoiceParam::Pan.binding(Pan)`), a cell of the voice's graph. | None. |
| Future keys | Opaque numeric controls added by Mini or host code. | The graph document's declared-control schema decides whether the key is accepted, optional, required, defaulted, or reported as unknown. | A bound graph target only after validated binding compatibility. |

A voice pool's note-on ignores keys its template does not bind, so low level
callers can compose generic pattern maps; a graph's `set` rejects an
unbound key with `UnknownKey`, and an unbound key has no slot to stage in a
`set_all` batch. Editor-facing bridges that have a graph DSL
control schema should validate unknown graph-facing keys before addressing
them and surface those diagnostics in the authoring UI.

## Template selection

A bridge maintains a prepared registry entry per playable graph template:

- template name or route key used by the editor;
- the `Drum` or `Instrument` it plays;
- analyzed `AnalyzedGraph`;
- `BoundTemplate` built against that exact graph;
- compiled runtime, hot-swap target, or `VoicePool` prepared from that
  `BoundTemplate`.

For `s("bd")`, Mini emits `Hit(Bd)`, and the bridge matches it to the
registry entry for the `bd` graph template; `note("C4")` emits a note on the
default instrument. A host that registers every `Drum` and `Instrument` (as
the browser host does) selects with one total match and has no failure case.
A partial registry reports a missing-template diagnostic and skips the event
or keeps the last-good runtime alive; do not fall back to graph recompilation inside the scheduler or
audio callback.

## Required, optional, and defaulted controls

Graph DSL documents may declare controls as required or optional and may attach
defaults, but that metadata lives in the graph-authoring bridge, not in Mini and
not in `BoundTemplate`.

- A missing required event control with no default is an authoring/control-side
  diagnostic for that selected template.
- A missing optional control sets nothing; the compiled template's
  current/default parameter remains in effect.
- A bridge-level default may be materialized as a control value during event
  resolution. A default baked into a `DspNode` of the `GraphDocument` is part of
  the graph template and changes through the template-analysis/compile path.
- Retargeting a declared control to a different node/param requires binding a
  new `BoundTemplate` against the selected `AnalyzedGraph`.

## Recompile vs runtime control

Do not recompile graph templates for Mini-only changes. Use pattern snapshot
updates for timing changes and runtime controls for parameter values:

- Mini pattern edits that change timing, density, or event ordering;
- pitch, sound, and `ControlMap` value changes for cutoff, gain, pan, and future numeric
  automation;
- bridge-level defaults that are applied as event controls.

Use graph analysis/compile/hotswap or voice-pool replacement on the control side
for topology/template changes:

- adding, removing, or rewiring DSP nodes;
- changing node kinds or the output channel count;
- changing graph-authored static defaults encoded in `DspNode` values;
- adding/removing declared controls or changing their target node/param;
- rebuilding a template registry entry after graph DSL lowering changes.

Keyed control values are still validated by the graph runtime. Invalid runtime
values reject the control batch transactionally and should not trigger a graph
recompile attempt.

## Block-boundary staging

Pattern snapshot updates and graph template updates share the same timing rule:
prepare everything on the control side, then publish at a block boundary.

- Mini parsing, Mini lowering, graph DSL parsing/projection/lowering,
  `AnalyzedGraph::analyze`, binding validation, compile, and hotswap setup
  are control-thread/editor work.
- The scheduler commits queued pattern/song snapshots at block start before
  querying events.
- Hot-swap wrappers and `VoicePool::set_template` install already prepared
  templates/bindings transactionally.
- If a UI changes both pattern and graph template selection, stage the selected
  template, its bindings, and the replacement pattern snapshot together so the
  next block observes a coherent pair.

## Benchmark guidance

Do not treat all authoring work as one benchmark. Measure these paths
separately, as issue #118 tracks:

1. Mini parse/lower and pattern snapshot update cost;
2. per-event bridge control resolution and binding lookup;
3. graph DSL lowering, `AnalyzedGraph::analyze`, binding build, and compile;
4. audio block processing with already compiled runtimes and block-boundary
   controls.

Only the fourth category is audio-hot-path work. Performance-motivated changes
to the other categories should be backed by isolated measurements.

## Non-goals

- Replacing production Mini parsing with Loom.
- Embedding Mini pattern syntax inside the graph DSL.
- Letting graph recompilation stand in for Mini parameter automation.
- Adding sample-accurate automation; current control semantics are
  block-boundary.
