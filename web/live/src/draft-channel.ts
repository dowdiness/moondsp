import type { Draft, DraftEdit, DraftState, PlaybackInput } from "./authoring";
import type { DraftVersion } from "./draft-version";
import type { Command } from "./score-worker";
import type { AudioFormat } from "./playback-protocol";

export type Reply =
  | { kind: "draft"; state: DraftState; graphs: ReturnType<Draft["signalGraphs"]>; input: PlaybackInput | null }
  | { kind: "declared"; entries: ReturnType<Draft["declare"]> }
  | { kind: "locations"; id: number; version: DraftVersion;
      onsets: ReturnType<Draft["locateOnsets"]>; signals: ReturnType<Draft["locateSignals"]> }
  | { kind: "resync-required" | "worker-lost" };

type Change = Omit<Extract<Command, { kind: "edit" }>, "base"> | Extract<Command, { kind: "declare" | "format" }>;

/** One edit in the worker's mailbox. A lost history requires a fresh session,
 * not an inferred replacement of the old text or a reset of the grant. */
export class DraftChannel {
  private readonly changes: { change: Change; units: number }[] = [];
  private units = 0;
  private version: DraftVersion | null = null;
  private stopped = false;

  constructor(private readonly worker: Worker, text: string,
    private readonly receive: (reply: Reply) => void) {
    worker.onmessage = ({ data }: MessageEvent<Reply>) => {
      if (data.kind === "resync-required") this.close();
      if (data.kind === "draft") this.version = data.state.version;
      receive(data);
      if (data.kind === "draft") this.flush();
    };
    worker.onerror = worker.onmessageerror = () => {
      this.close();
      receive({ kind: "worker-lost" });
    };
    worker.postMessage({ kind: "open", text } satisfies Command);
  }

  edit(edits: DraftEdit[]) {
    this.enqueue({ kind: "edit", edits }, edits.reduce((n, edit) => n + 1 + edit.inserted.length, 0));
  }

  check(format: AudioFormat) { this.enqueue({ kind: "format", format }, 1); }

  get current() { return this.version !== null && !this.changes.length && !this.stopped; }

  declare(entries: Extract<Command, { kind: "declare" }>["entries"]) {
    this.enqueue({ kind: "declare", entries }, entries.reduce((n, e) => n + 1 + e.name.length + e.root.length, 0));
  }

  locate(id: number, rows: number[][], signals: [number, number][]) {
    if (this.stopped) throw Error("Score session closed");
    this.worker.postMessage({ kind: "locate", id, rows, signals } satisfies Command);
  }

  private enqueue(change: Change, units: number) {
    if (this.stopped) throw Error("Score session closed");
    this.units += units;
    if (this.changes.length >= 64 || this.units > 1048576) {
      this.close();
      this.receive({ kind: "resync-required" });
      return;
    }
    this.changes.push({ change, units });
    this.flush();
  }

  private flush() {
    if (!this.version || this.stopped) return;
    const next = this.changes.shift();
    if (next) {
      this.units -= next.units;
      const change = next.change;
      const command: Command = change.kind === "edit" ? { ...change, base: this.version } : change;
      this.worker.postMessage(command);
      this.version = null;
    }
  }

  close() {
    this.stopped = true;
    this.worker.onmessage = this.worker.onerror = this.worker.onmessageerror = null;
    this.worker.terminate();
    this.changes.length = 0;
  }
}
