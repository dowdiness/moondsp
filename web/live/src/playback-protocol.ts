const PLAY_STATES = ["Empty", "Ready", "Playing", "Paused", "Ended", "Fault"] as const;
const PLAY_MODES = ["none", "pattern", "song"] as const;


export class RequestId {
  private constructor(readonly value: number) {}
  static first(): RequestId { return new RequestId(1); }
  static decode(value: unknown): RequestId | null {
    return typeof value === "number" && Number.isSafeInteger(value) && value > 0 ? new RequestId(value) : null;
  }
  next(): RequestId {
    if (this.value === Number.MAX_SAFE_INTEGER) throw new RangeError("request id exhausted");
    return new RequestId(this.value + 1);
  }
}

export type PlayerOperation = "update" | "restart" | "play" | "pause";
export type PlayState = "Empty" | "Ready" | "Playing" | "Paused" | "Ended" | "Fault";
export type PlayerMode = "none" | "pattern" | "song";
export type PlayerSnapshot = Readonly<{
  state: PlayState;
  mode: PlayerMode;
  cyclePosition: number;
  samplePosition: number;
  tempo: number;
  pendingCount: number;
  skippedCount: number;
  /** Notes dropped during this Play because a value was out of range. */
  rejectedCount: number;
}>;
/**
 * The player's refusal of a command: `restart-required` when only Restart can
 * play the submitted song (ADR-0033), `rejected` for anything else.
 */
export type Refusal = Readonly<{ kind: "rejected" | "restart-required"; message: string }>;
export type PlayerReceipt = PlayerSnapshot & Readonly<{ id: RequestId }> & (Readonly<{ kind: "accepted" }> | Refusal);
/** How the player's audio arrives: blocks of `blockSize` frames at `sampleRate`. */
export type AudioFormat = Readonly<{ sampleRate: number; blockSize: number }>;

/** Bank samples still copying into the worklet, and loads it refused (ADR-0026 Decision 5). */
export type SampleStatus = Readonly<{
  /** Samples the page is fetching or decoding, or the worklet is copying. */
  loading: readonly string[];
  /** Samples the page could not fetch or decode, and why. */
  failed: readonly Readonly<{ name: string; reason: string }>[];
  overLimit: readonly Readonly<{ name: string; limit: string }>[];
}>;

export type WorkletMessage =
  | { kind: "ready"; format: AudioFormat }
  | ({ kind: "samples" } & SampleStatus)
  | { kind: "sample-receipt"; id: number; name: string; refusal: string | null }
  | { kind: "receipt"; receipt: PlayerReceipt }
  | ({ kind: "status" } & PlayerSnapshot)
  | { kind: "runtime-error"; message: string }
  | { kind: "protocol-error"; message: string };

function record(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}
function count(value: unknown): value is number {
  return typeof value === "number" && Number.isSafeInteger(value) && value >= 0;
}
function tempo(value: unknown): value is number {
  return typeof value === "number" && Number.isFinite(value) && value >= 0.001 && value <= 1000;
}
function cyclePosition(value: unknown): value is number {
  return typeof value === "number" && Number.isFinite(value) && value >= 0;
}
function playState(value: unknown): value is PlayState {
  return typeof value === "string" && (PLAY_STATES as readonly string[]).includes(value);
}
function mode(value: unknown): value is PlayerMode {
  return typeof value === "string" && (PLAY_MODES as readonly string[]).includes(value);
}
function names(value: unknown): value is string[] {
  return Array.isArray(value) && value.every(name => typeof name === "string");
}
function sampleStatus(value: Record<string, unknown>): SampleStatus | null {
  const { loading, failed, overLimit } = value;
  if (!names(loading) || !Array.isArray(failed) || !Array.isArray(overLimit)) return null;
  const broken: { name: string; reason: string }[] = [];
  for (const entry of failed) {
    if (!record(entry) || typeof entry.name !== "string" || typeof entry.reason !== "string") return null;
    broken.push({ name: entry.name, reason: entry.reason });
  }
  const refused: { name: string; limit: string }[] = [];
  for (const entry of overLimit) {
    if (!record(entry) || typeof entry.name !== "string" || typeof entry.limit !== "string") return null;
    refused.push({ name: entry.name, limit: entry.limit });
  }
  return { loading: [...loading], failed: broken, overLimit: refused };
}
function snapshot(value: Record<string, unknown>): PlayerSnapshot | null {
  if (!playState(value.state) || !mode(value.mode) || !cyclePosition(value.cyclePosition) || !count(value.samplePosition) ||
      !tempo(value.tempo) || !count(value.pendingCount) || !count(value.skippedCount) || !count(value.rejectedCount)) return null;
  return { state: value.state, mode: value.mode, cyclePosition: value.cyclePosition, samplePosition: value.samplePosition,
    tempo: value.tempo, pendingCount: value.pendingCount, skippedCount: value.skippedCount, rejectedCount: value.rejectedCount };
}

export function decodeWorkletMessage(value: unknown): WorkletMessage {
  if (!record(value)) return { kind: "protocol-error", message: "worklet reply is not an object" };
  if (value.type === "ready") {
    const { sampleRate, blockSize } = value;
    return typeof sampleRate === "number" && Number.isFinite(sampleRate) && sampleRate > 0 &&
      typeof blockSize === "number" && Number.isSafeInteger(blockSize) && blockSize > 0
      ? { kind: "ready", format: { sampleRate, blockSize } }
      : { kind: "protocol-error", message: "worklet ready without its audio format" };
  }
  if (value.type === "error" && typeof value.message === "string") return { kind: "runtime-error", message: value.message };
  if (value.type === "player-status") {
    const view = snapshot(value);
    return view ? { kind: "status", ...view } : { kind: "protocol-error", message: "invalid player status" };
  }
  if (value.type === "sample-status") {
    const status = sampleStatus(value);
    return status ? { kind: "samples", ...status } : { kind: "protocol-error", message: "invalid sample status" };
  }
  if (value.type === "sample-receipt") {
    const { id, name, refusal } = value;
    return count(id) && id > 0 && typeof name === "string" && (refusal === null || (typeof refusal === "string" && refusal.length > 0))
      ? { kind: "sample-receipt", id, name, refusal }
      : { kind: "protocol-error", message: "invalid sample receipt" };
  }
  if (value.type === "player-receipt") {
    const id = RequestId.decode(value.id);
    const view = snapshot(value);
    if (id && view) {
      const { outcome, message } = value;
      if (outcome === "accepted") return { kind: "receipt", receipt: { ...view, id, kind: "accepted" } };
      if ((outcome === "rejected" || outcome === "restart-required") && typeof message === "string") {
        return { kind: "receipt", receipt: { ...view, id, kind: outcome, message } };
      }
    }
    return { kind: "protocol-error", message: "invalid player receipt" };
  }
  return { kind: "protocol-error", message: "unknown worklet message" };
}
