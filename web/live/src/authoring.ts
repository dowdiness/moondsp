import {
  create_draft as createDraft,
  factory_catalog,
  draft_catalog,
  extend_draft_catalog,
  add_recording,
  encode_manifest,
  parse_manifest,
  type CatalogHandle,
  player_query_window as playerQueryWindow,
  check_draft_within as checkDraftWithin,
  type QueryWindowHandle,
  draft_state as draftState,
  edit_draft as editDraft,
  prepare_playback as preparePlayback,
  locate_onsets as locateOnsets,
  vocabulary as vocabularyWire,
  methods_after as methodsAfterWire,
  draft_signals as draftSignals,
  locate_signals as locateSignals,
  type DraftHandle,
} from "./generated/authoring.js";

import type { AudioFormat } from "./playback-protocol";
import type { LocalEntry } from "./local-samples";
import { decodeDraftVersion, type DraftVersion } from "./draft-version";

export { manifest_byte_limit as manifestByteLimit, sample_root_matches as sampleRootMatches } from "./generated/authoring.js";

export function encodeManifest(entries: readonly LocalEntry[]) {
  let result!: Uint8Array<ArrayBuffer> | string;
  encode_manifest(emit => {
    for (const { name, file, root, policy } of entries) emit(name, file, root, policy);
  }, bytes => { result = bytes; }, reason => { result = reason; });
  return result;
}

export function parseManifest(bytes: Uint8Array) {
  const entries: LocalEntry[] = [];
  parse_manifest(bytes, (name, file, root, policy) => entries.push({ name, file, root, policy }),
    reason => { throw new Error(reason); });
  return entries;
}

/** Why the draft cannot play, as the parser decided it. */
export type SourceProblem =
  /** The code is wrong at `at`, a UTF-16 offset into the draft's text. */
  | Readonly<{ kind: "mistake"; at: number; message: string }>
  /** The code is valid but more than playback can afford. */
  | Readonly<{ kind: "over-limit"; message: string }>
  /** The compiler broke its own invariant; the author cannot fix it. */
  | Readonly<{ kind: "internal"; message: string }>;
export type DraftState = Readonly<{ text: string; version: DraftVersion; problem: SourceProblem | null }>;
export type DraftEdit = Readonly<{ from: number; to: number; inserted: string }>;
export type LocatedOnset = Readonly<{
  from: number;
  to: number;
  references: readonly Readonly<{ from: number; to: number }>[];
  notation: Readonly<{ from: number; to: number; start: number; pitch: number | null }> | null;
}>;

/** A name written on its own: a drum or a signal. */
export type Term = Readonly<{ name: string; description: string }>;
/** Default note pitch and gate fraction for auditioning an instrument. */
export type InstrumentPreview = Readonly<{ pitch: string; gate: number }>;
/** An instrument name, description, and its default audition parameters. */
export type InstrumentTerm = Readonly<{ name: string; description: string; preview: InstrumentPreview }>;
/** How a built-in sample's waveform is supplied (ADR-0026). */
export type SampleSource = "generated" | "recorded";
/** A built-in sample name and its waveform source. */
export type SampleTerm = Readonly<{ name: string; description: string; source: SampleSource }>;
/** Where a call is written. */
export type Position = "declaration" | "arrangement" | "pattern" | "song-item" | "after-song" | "after-pattern" | "callback" | "after-signal";
/** What completion offers in an argument; `number` and `text` offer nothing. */
export type ArgumentKind = "drums" | "instruments" | "callback" | "control" | "pattern" | "song-item" | "number" | "text";
export type Argument = Readonly<{ name: string; kind: ArgumentKind }>;
/** A name written with arguments: required, then optional, then any number of `repeated`. */
export type Call = Readonly<{
  name: string;
  position: Position;
  description: string;
  required: readonly Argument[];
  optional: readonly Argument[];
  repeated: Argument | null;
}>;
/** Every name a score writes (ADR-0023). `instruments.default` is what a note plays without `.s`. */
export type Vocabulary = Readonly<{
  drums: readonly Term[];
  instruments: Readonly<{ default: InstrumentTerm; others: readonly InstrumentTerm[] }>;
  /** Built-in samples, accepted by both `s("…")` and `.s("…")` (ADR-0026). */
  samples: readonly SampleTerm[];
  signals: readonly Term[];
  calls: readonly Call[];
}>;

const POSITIONS: readonly Position[] = ["declaration", "arrangement", "pattern", "song-item", "after-song", "after-pattern", "callback", "after-signal"];
const ARGUMENT_KINDS: readonly ArgumentKind[] = ["drums", "instruments", "callback", "control", "pattern", "song-item", "number", "text"];
const SAMPLE_SOURCES: readonly SampleSource[] = ["generated", "recorded"];

const invalidVocabulary = (): never => { throw new Error("invalid vocabulary"); };
const record = (value: unknown): Record<string, unknown> =>
  typeof value === "object" && value !== null ? value as Record<string, unknown> : invalidVocabulary();
const list = <T>(value: unknown, item: (value: unknown) => T): readonly T[] =>
  Array.isArray(value) ? Object.freeze(value.map(item)) : invalidVocabulary();
const text = (value: unknown): string => typeof value === "string" ? value : invalidVocabulary();
const oneOf = <T extends string>(options: readonly T[]) => (value: unknown): T =>
  options.find(option => option === value) ?? invalidVocabulary();

function decodeTerm(value: unknown): Term {
  const { name, description } = record(value);
  return Object.freeze({ name: text(name), description: text(description) });
}

function decodeInstrumentPreview(value: unknown): InstrumentPreview {
  const { pitch, gate } = record(value);
  const parsedPitch = text(pitch);
  if (parsedPitch.length === 0 || typeof gate !== "number" || !Number.isFinite(gate) || gate <= 0 || gate > 1) {
    return invalidVocabulary();
  }
  return Object.freeze({ pitch: parsedPitch, gate });
}

function decodeInstrumentTerm(value: unknown): InstrumentTerm {
  const { name, description, preview } = record(value);
  return Object.freeze({
    name: text(name),
    description: text(description),
    preview: decodeInstrumentPreview(preview),
  });
}

function decodeSampleTerm(value: unknown): SampleTerm {
  const { name, description, source } = record(value);
  return Object.freeze({
    name: text(name),
    description: text(description),
    source: oneOf(SAMPLE_SOURCES)(source),
  });
}

function decodeArgument(value: unknown): Argument {
  const { name, kind } = record(value);
  return Object.freeze({ name: text(name), kind: oneOf(ARGUMENT_KINDS)(kind) });
}

function decodeCall(value: unknown): Call {
  const { name, position, description, required, optional, repeated } = record(value);
  return Object.freeze({
    name: text(name),
    position: oneOf(POSITIONS)(position),
    description: text(description),
    required: list(required, decodeArgument),
    optional: list(optional, decodeArgument),
    repeated: repeated === null ? null : decodeArgument(repeated),
  });
}

function vocabulary(catalog: CatalogHandle): Vocabulary {
  const wire = record(JSON.parse(vocabularyWire(catalog)));
  const instruments = record(wire.instruments);
  return Object.freeze({
    drums: list(wire.drums, decodeTerm),
    instruments: Object.freeze({ default: decodeInstrumentTerm(instruments.default), others: list(instruments.others, decodeInstrumentTerm) }),
    samples: list(wire.samples, decodeSampleTerm),
    signals: list(wire.signals, decodeTerm),
    calls: list(wire.calls, decodeCall),
  });
}

/** One use of a signal, sampled into equal buckets; `null` where it has no value. Times are in cycles. */
export type SignalCurve = Readonly<{
  lows: readonly (number | null)[];
  highs: readonly (number | null)[];
  spans: readonly (readonly [number, number])[];
  first: number | null;
  last: number | null;
}>;
/** A signal argument at `from`–`to` and the curves the music gives it over `window` cycles from cycle 0. */
export type SignalGraph = Readonly<{ from: number; to: number; window: number; song: boolean; curves: readonly SignalCurve[] }>;

const isValue = (value: unknown): value is number | null => value === null || (typeof value === "number" && Number.isFinite(value));

function isSignalGraph(value: unknown): value is SignalGraph {
  if (typeof value !== "object" || value === null) return false;
  const graph = value as Record<string, unknown>;
  return Number.isSafeInteger(graph.from) && Number.isSafeInteger(graph.to) && Number(graph.to) > Number(graph.from) &&
    typeof graph.window === "number" && graph.window > 0 && typeof graph.song === "boolean" &&
    Array.isArray(graph.curves) && graph.curves.every(raw => {
      if (typeof raw !== "object" || raw === null) return false;
      const curve = raw as Record<string, unknown>;
      return Array.isArray(curve.lows) && curve.lows.length > 0 && curve.lows.every(isValue) &&
        Array.isArray(curve.highs) && curve.highs.length === curve.lows.length && curve.highs.every(isValue) &&
        Array.isArray(curve.spans) && curve.spans.every(span => Array.isArray(span) && span.length === 2 && span.every(Number.isFinite)) &&
        isValue(curve.first) && isValue(curve.last);
    });
}

function decodeProblem(raw: unknown, text: string): SourceProblem | null | undefined {
  if (raw === null) return null;
  if (typeof raw !== "object") return undefined;
  const { kind, at, message } = raw as Record<string, unknown>;
  if (typeof message !== "string") return undefined;
  if (kind === "mistake") {
    return Number.isSafeInteger(at) && Number(at) >= 0 && Number(at) <= text.length
      ? Object.freeze({ kind, at: Number(at), message }) : undefined;
  }
  return kind === "over-limit" || kind === "internal" ? Object.freeze({ kind, message }) : undefined;
}

function decodeState(raw: { text: unknown; version: unknown; problem: unknown }): DraftState {
  const version = decodeDraftVersion(raw.version);
  const text = raw.text;
  const problem = typeof text === "string" ? decodeProblem(raw.problem, text) : undefined;
  if (!version || typeof text !== "string" || problem === undefined) throw new Error("invalid authoring state");
  return Object.freeze({ text, version, problem });
}


/** The window a player queries over; only `playerWindow` can create one. */
export type PlayerWindow = Readonly<{ handle: QueryWindowHandle; format: AudioFormat }>;

/** The window of a player running in `format`, or why no player can run it. */
export function playerWindow(format: AudioFormat): { kind: "runs"; window: PlayerWindow } | { kind: "unsupported"; message: string } {
  let outcome: { kind: "runs"; window: PlayerWindow } | { kind: "unsupported"; message: string } | undefined;
  playerQueryWindow(format.sampleRate, format.blockSize,
    handle => { outcome = { kind: "runs", window: Object.freeze({ handle, format }) }; },
    message => { outcome = { kind: "unsupported", message }; });
  if (!outcome) throw new Error("authoring did not answer for the player format");
  return outcome;
}

// The worker sends plain data. Only a successful Draft preparation
// grants the type that playback accepts.
declare const prepared: unique symbol;
export type PlaybackInput = Readonly<{
  [prepared]: void;
  wire: string;
  source: string;
  draftVersion: DraftVersion;
}>;

export class SampleNames {
  constructor(public sampleCatalog = factory_catalog()) {}
  vocabulary(): Vocabulary { return vocabulary(this.sampleCatalog); }
  methodsAfter(receiver: string): readonly Call[] {
    return list(JSON.parse(methodsAfterWire(this.sampleCatalog, receiver)), decodeCall);
  }
  declare<T extends { name: string; root: string }>(entries: readonly T[]) {
    let catalog = this.sampleCatalog;
    const additions: (T & { midi: number; slot: number })[] = [];
    for (const entry of entries) {
      add_recording(catalog, entry.name, entry.root, (next, midi, slot) => {
        catalog = next;
        additions.push({ ...entry, midi, slot });
      }, reason => { throw new Error(reason); });
    }
    this.sampleCatalog = catalog;
    return additions;
  }
}

/** The document owns its source identities across playback runs. */
export class Draft {
  private readonly handle: DraftHandle;
  constructor(text: string, catalog = factory_catalog()) {
    let handle: DraftHandle | undefined;
    createDraft(text, catalog, created => { handle = created; }, message => { throw new Error(message); });
    if (!handle) throw new Error("authoring constructor did not return a Draft");
    this.handle = handle;
  }
  /** Publish the entire batch as one revision, preserving the document's history. */
  declare<T extends { name: string; root: string }>(entries: readonly T[]) {
    const names = new SampleNames(this.sampleCatalog);
    const additions = names.declare(entries);
    extend_draft_catalog(this.handle, names.sampleCatalog, reason => { throw new Error(reason); });
    return additions;
  }
  get sampleCatalog(): CatalogHandle { return draft_catalog(this.handle); }
  vocabulary(): Vocabulary { return vocabulary(this.sampleCatalog); }
  methodsAfter(receiver: string): readonly Call[] {
    return list(JSON.parse(methodsAfterWire(this.sampleCatalog, receiver)), decodeCall);
  }
  state(): DraftState {
    return decodeState(JSON.parse(draftState(this.handle)));
  }
  edit(transaction: Readonly<{ base: DraftVersion; edits: readonly DraftEdit[] }>): DraftState {
    const result = JSON.parse(editDraft(this.handle, JSON.stringify(transaction)));
    if (!result.ok) throw new Error(result.message);
    return decodeState(result.state);
  }
  /** From now on, also report what a player querying over `window` would refuse, before it is asked to play. */
  checkWithin(window: PlayerWindow): DraftState {
    return decodeState(JSON.parse(checkDraftWithin(this.handle, window.handle)));
  }
  prepare(): PlaybackInput {
    const result = JSON.parse(preparePlayback(this.handle));
    if (!result.ok) throw new Error(result.message);
    if (typeof result.input !== "string") throw new Error("Invalid prepared playback input");
    const state = this.state();
    return Object.freeze({ wire: result.input, source: state.text, draftVersion: state.version }) as PlaybackInput;
  }
  locateOnsets(rows: readonly (readonly number[])[]): readonly (LocatedOnset | null)[] {
    const result: unknown = JSON.parse(locateOnsets(this.handle, JSON.stringify(rows)));
    if (!Array.isArray(result) || result.length !== rows.length) throw new Error("Invalid playback origin lookup");
    const range = (value: unknown): boolean => {
      if (typeof value !== "object" || value === null) return false;
      const item = value as Record<string, unknown>;
      return Number.isSafeInteger(item.from) && Number.isSafeInteger(item.to) &&
        Number(item.from) >= 0 && Number(item.to) > Number(item.from);
    };
    for (const item of result) {
      if (item === null) continue;
      if (!range(item) || !Array.isArray(item.references) || !item.references.every(range) ||
        (item.notation !== null && (!range(item.notation) ||
          !Number.isFinite(item.notation.start) ||
          (item.notation.pitch !== null && !Number.isFinite(item.notation.pitch))))) {
        throw new Error("Invalid playback origin location");
      }
    }
    return result as (LocatedOnset | null)[];
  }
  /** Where each `[epoch, serial]` signal identity from playback is in the current text, or null once it is retired. */
  locateSignals(identities: readonly (readonly [number, number])[]): readonly (Readonly<{ from: number; to: number }> | null)[] {
    const result: unknown = JSON.parse(locateSignals(this.handle, JSON.stringify(identities)));
    if (!Array.isArray(result) || result.length !== identities.length || !result.every(item => item === null ||
        (Number.isSafeInteger(item?.from) && Number.isSafeInteger(item?.to) && item.to > item.from))) {
      throw new Error("Invalid signal location");
    }
    return result;
  }
  /** A preview failure is independent of playback admission. */
  signalGraphs(): { ok: true; graphs: readonly SignalGraph[] } | { ok: false; message: string } {
    const result: unknown = JSON.parse(draftSignals(this.handle));
    if (result && typeof result === "object" && "ok" in result) {
      if (result.ok === true && "graphs" in result && Array.isArray(result.graphs)
          && result.graphs.every(isSignalGraph)) return { ok: true, graphs: result.graphs };
      if (result.ok === false && "message" in result && typeof result.message === "string") {
        return { ok: false, message: result.message };
      }
    }
    throw new Error("Invalid signal preview");
  }
}
