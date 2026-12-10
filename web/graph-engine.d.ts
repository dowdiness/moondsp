/** Waveforms accepted by oscillator nodes. */
export type Waveform = 'sine' | 'saw' | 'square' | 'triangle';

export interface ParamRef<Name extends string> {
  readonly param: Name;
}

type Scalar<Name extends string> = [Name] extends [never] ? number : number | ParamRef<Name>;

export type BiquadMode = 'lowpass' | 'highpass' | 'bandpass';

declare const patchBrand: unique symbol;
/** Opaque reusable graph created by Patch() in this module; not serializable. */
export interface Patch<Name extends string = never, Gate extends string = never> {
  readonly [patchBrand]: { readonly params: Name; readonly gates: Gate };
}

export interface PatchUpdate<Name extends string = never, Gate extends string = never> {
  readonly params?: Partial<Record<Name, number>>;
  readonly gates?: readonly { readonly target: Gate; readonly action: 'on' | 'off' }[];
}

declare const nodeBrand: unique symbol;
/** Opaque authoring reference. Runtime checks reject references from other builders. */
export interface Signal<Kind extends string = string> {
  readonly [nodeBrand]: Kind;
}

export interface PatchBuilder<Name extends string> {
  param(name: Name): ParamRef<Name>;
  oscillator(waveform: Waveform, frequency: Scalar<Name>): Signal;
  gain(input: Signal, gain: Scalar<Name>): Signal;
  mul(left: Signal, right: Signal): Signal;
  biquad(input: Signal, mode: BiquadMode, cutoff: Scalar<Name>, q: Scalar<Name>): Signal;
  /** Stage times in seconds; `sustain` is a level from 0 to 1. */
  adsr(options: {
    readonly attack: Scalar<Name>;
    readonly decay: Scalar<Name>;
    readonly sustain: Scalar<Name>;
    readonly release: Scalar<Name>;
  }): Signal<'adsr'>;
}

/** Synchronous, single-owner construction. Returns a frozen opaque graph. */
export function Patch<Name extends string = never, Gate extends string = never>(
  params: Readonly<Record<Name, number>>,
  build: (graph: PatchBuilder<NoInfer<Name>>) => {
    readonly output: Signal;
    readonly gates?: Readonly<Record<Gate, Signal<'adsr'>>>;
  },
): Patch<Name, Gate>;

/** A paused, independent graph returned by PatchEngine.mount; not a constructor. */
export interface MountedPatch<Name extends string = never, Gate extends string = never> {
  /** Start/resume playback. The first successful play seals mount admission. */
  readonly play: () => Promise<void>;
  /** Freeze processing and oscillator phase. */
  readonly pause: () => Promise<void>;
  /** Apply parameters, then ordered gate actions, as one atomic render-boundary update.
   * Values preserves exact parameter keys even for prebound objects, not only literals.
   */
  readonly update: <Values extends Partial<Record<Name, number>> = Partial<Record<Name, number>>>(
    changes: Omit<PatchUpdate<Name, Gate>, 'params'> & {
      readonly params?: Values & Record<Exclude<keyof Values, Name>, never>;
    },
  ) => Promise<void>;
  /** Permanently detach. Concurrent/repeated calls share the same completion. */
  readonly unmount: () => Promise<void>;
}

export type EngineExit =
  | { readonly type: 'closed' }
  | { readonly type: 'failed'; readonly error: PatchEngineError };

export interface PatchEngineWaitOptions {
  /** Cancels only this wait with AbortError; the engine and other waiters continue. */
  readonly signal?: AbortSignal;
}

export interface PatchEngine {
  /** Connect the mono output using native overloads/returns. Throws synchronously after closing/failure. */
  readonly connect: AudioNode['connect'];
  /** Native disconnection, including targeted removal. Available after close for cleanup; does not pause. */
  readonly disconnect: AudioNode['disconnect'];
  /** Compile and register a paused graph, before playback in a suspended context. */
  readonly mount: <Name extends string = never, Gate extends string = never>(
    graph: Patch<Name, Gate>,
  ) => Promise<MountedPatch<Name, Gate>>;
  /** Observe retained exit without stopping the engine. Pre-aborted signals reject even after exit. */
  readonly wait: (options?: PatchEngineWaitOptions) => Promise<EngineExit>;
  /** Idempotent bounded shutdown; never closes the caller-owned context. */
  readonly close: () => Promise<void>;
}

export interface PatchEngineOptions {
  /** Must be suspended during creation and mounting. */
  readonly context: AudioContext | OfflineAudioContext;
  readonly wasmUrl?: string | URL;
  readonly processorUrl?: string | URL;
  /** Cancels creation only; aborting after success does not close the engine. */
  readonly signal?: AbortSignal;
  /** Close acknowledgement deadline in ms: >0 and <=2147483647; defaults to 5000. */
  readonly closeTimeoutMs?: number;
}

export type PatchEngineErrorCode =
  | 'INVALID_STATE'
  | 'LOAD_FAILED'
  | 'INITIALIZATION_FAILED'
  | 'ABORTED'
  | 'ENGINE_CLOSED'
  | 'PROCESSOR_FAILED'
  | 'MOUNT_CLOSED'
  | 'MOUNT_REJECTED'
  | 'INVALID_PATCH'
  | 'INVALID_CONTROL'
  | 'INVALID_HANDLE'
  | 'INVALID_REQUEST'
  | 'HOST_ERROR';

/** Structured engine error. Not every native transport exception is wrapped. */
export class PatchEngineError extends Error {
  constructor(code: PatchEngineErrorCode, message: string, nodeIndex?: number);
  code: PatchEngineErrorCode;
  /** Present when a decoding failure identifies a node. */
  nodeIndex?: number;
  /** Original initialization/cleanup exception or arbitrary AbortSignal.reason. */
  cause?: unknown;
}

/** Create a mono engine in a caller-owned context. Graph handles start paused. */
export function PatchEngine(options: PatchEngineOptions): Promise<PatchEngine>;
