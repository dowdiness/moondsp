export type PlayerOperation = "update" | "restart" | "play" | "pause";
export type PlayState = "Empty" | "Ready" | "Playing" | "Paused" | "Ended" | "Fault";
export type PlayerMode = "none" | "pattern" | "song";
export type PlayerSnapshot = Readonly<{
  state: PlayState;
  mode: PlayerMode;
  cyclePosition: number;
  samplePosition: number;
  tempo: number;
  /** Notes dropped during this Play because a value was out of range. */
  rejectedCount: number;
}>;
/**
 * The player's refusal of a command: `restart-required` when only Restart can
 * play the submitted song (ADR-0033), `rejected` for anything else.
 */
export type Refusal = Readonly<{ kind: "rejected" | "restart-required"; message: string }>;
export type PlayerReceipt = Readonly<{ id: number }> & (Readonly<{ kind: "accepted" }> | Refusal);
/** How the player's audio arrives: blocks of `blockSize` frames at `sampleRate`. */
export type AudioFormat = Readonly<{ sampleRate: number; blockSize: number }>;
