import { ScoreNames, type DraftEdit, type PlayerWindow, type Draft } from "./authoring";
import { DraftChannel, type Reply } from "./draft-channel";
import { sameDraftVersion } from "./draft-version";

type Locations = { onsets: ReturnType<Draft["locateOnsets"]>; signals: ReturnType<Draft["locateSignals"]> };
type Revision = Extract<Reply, { kind: "draft" }>;

/** The editor keeps only the latest confirmed projection. The worker owns history. */
export class EditorDraft extends ScoreNames {
  private readonly channel: DraftChannel;
  private confirmed?: Revision;
  private failure?: Error;
  private readonly readers = new Set<() => void>();
  private readonly locations = new Map<number, (result: Locations | null) => void>();
  private next = 0;

  constructor(text: string, changed: () => void, failed: (error: Error) => void) {
    super();
    const worker = new Worker(new URL("./score-worker.ts", import.meta.url), { type: "module" });
    this.channel = new DraftChannel(worker, text, reply => {
      switch (reply.kind) {
        case "draft":
          if (this.channel.current) {
            this.confirmed = reply;
            this.write(reply.state.sounds);
            this.wake();
            changed();
          }
          break;
        case "locations": {
          const deliver = this.locations.get(reply.id);
          this.locations.delete(reply.id);
          deliver?.(this.channel.current && sameDraftVersion(reply.version, this.state().version) ? reply : null);
          break;
        }
        case "resync-required": case "worker-lost": {
          const error = Error("Lost score editing history. Reload to resynchronize.");
          this.stop(error);
          queueMicrotask(() => failed(error));
        }
      }
    });
  }

  private wake() {
    for (const read of this.readers) read();
    this.readers.clear();
  }
  private stop(error: Error) {
    this.failure = error;
    this.wake();
    for (const deliver of this.locations.values()) deliver(null);
    this.locations.clear();
  }
  dispose() {
    this.channel.close();
    this.stop(new DOMException("Editor closed", "AbortError"));
  }
  async whenCurrent(signal: AbortSignal) {
    while (!this.channel.current) {
      signal.throwIfAborted();
      if (this.failure) throw this.failure;
      await new Promise<void>(resolve => {
        const wake = () => {
          this.readers.delete(wake);
          signal.removeEventListener("abort", wake);
          resolve();
        };
        this.readers.add(wake);
        signal.addEventListener("abort", wake, { once: true });
      });
    }
  }
  private get revision(): Revision {
    if (!this.confirmed) throw Error("Draft is still opening");
    return this.confirmed;
  }
  state() { return this.revision.state; }
  signalGraphs() { return this.revision.graphs; }
  edit(edits: DraftEdit[]) { this.channel.edit(edits); }
  override declare<T extends { name: string; root: string }>(entries: readonly T[]) {
    const additions = super.declare(entries);
    this.channel.declare(entries.map(({ name, root }) => ({ name, root })));
    return additions;
  }
  checkWithin(window: PlayerWindow) {
    this.channel.check(window.format);
    return this.state();
  }
  prepare() {
    const { input } = this.revision;
    if (!this.channel.current || input === null) throw Error("No playable draft revision");
    return input;
  }
  locate(rows: readonly (readonly number[])[], signals: [number, number][]): Promise<Locations | null> {
    if (!this.channel.current) return Promise.resolve(null);
    const id = ++this.next;
    return new Promise(resolve => {
      this.locations.set(id, resolve);
      this.channel.locate(id, rows.map(row => [...row]), signals);
    });
  }
}
