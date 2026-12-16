import { DraftChannel as DocumentChannel, type Reply } from "../src/draft-channel";

// Drive both workers against the isolated query probe, including deliberately
// stale publications that a live compiler would discard before writing.
export class DraftChannel extends DocumentChannel {
  private readonly compiler = new Worker("/arena/compiler.js", { type: "module" });
  private queued?: { id: number; run: number; restart: boolean };
  private busy = false;
  private wire: string | null = null;
  constructor(worker: Worker, memory: WebAssembly.Memory, text: string,
    private readonly report: (event: Reply | { kind: string; id: number }) => void) {
    super(worker, text, event => {
      if (event.kind === "draft") this.wire = event.input?.wire ?? null;
      if (event.kind === "resync-required" || event.kind === "worker-lost") this.compiler.terminate();
      report(event);
      this.submit();
    });
    this.compiler.postMessage(memory);
    this.compiler.onmessage = ({ data }) => {
      this.busy = false;
      report(data);
      this.submit();
    };
  }
  compile(id: number, run: number, restart: boolean) {
    if (this.queued) this.report({ kind: "superseded", id: this.queued.id });
    this.queued = { id, run, restart };
    this.submit();
  }
  private submit() {
    if (this.busy || !this.current || !this.queued) return;
    const request = this.queued;
    this.queued = undefined;
    if (!this.wire) return this.report({ kind: "problem", id: request.id });
    this.busy = true;
    this.compiler.postMessage({ ...request, wire: this.wire });
  }
  override close() {
    super.close();
    this.compiler.terminate();
  }
}
