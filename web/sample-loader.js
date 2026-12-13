// Copies decoded samples into the scheduler's sample store from inside the
// AudioWorklet, a bounded number of samples per render quantum (ADR-0026).
// JS cannot write a wasm-gc array, so every sample is one export call: about
// 6 ns warm, 8-17 ns cold, and 16,384 of them take at most about 10% of a
// 128-frame block at 48 kHz (docs/performance/2026-11-24-sample-copy.md).

export const SAMPLE_CHUNK = 16384;

// `sample_load_begin`'s refusals, as the status channel names them.
const REFUSALS = { 1: "entries", 2: "length", 3: "memory", 4: "no-store" };

// `sample_load_write`'s refusals, as a failed load's reason.
const WRITE_REFUSALS = {
  1: "no load in progress",
  2: "sample offset outside the waveform",
  3: "non-finite sample",
  4: "no sample store",
};

export class SampleLoader {
  constructor(wasm, post) {
    this.wasm = wasm;
    this.post = post;
    const capacity = wasm.sample_bank_capacity();
    this.factoryCount = wasm.sample_bank_count();
    this.count = this.factoryCount;
    this.names = new Array(capacity);
    for (let entry = 0; entry < this.factoryCount; entry++) {
      const codes = [];
      for (let i = 0; i < wasm.sample_bank_name_length(entry); i++) codes.push(wasm.sample_bank_name_char(entry, i));
      this.names[entry] = String.fromCharCode(...codes);
    }
    // One pending waveform per slot. MessagePort copies replies synchronously,
    // so the next notification can reuse the same records.
    this.slots = Array.from({ length: capacity }, () => ({
      data: null, offset: -1, id: undefined, download: null,
      failure: { name: "", reason: null }, excess: { name: "", limit: null },
    }));
    this.queue = new Int32Array(capacity);
    this.head = 0;
    this.queued = 0;
    this.receipt = { type: "sample-receipt", name: "", id: 0, refusal: null };
    this.summary = { type: "sample-status", loading: [], failed: [], overLimit: [] };
    this.abiError = { type: "error", message: "unknown sample load refusal code" };
  }

  /**
   * Take a message about bank samples: `sample-pending` and `sample-failed`
   * from the page, which fetches and decodes, a `sample-load`, or
   * `sample-report`, which asks for the current status: reports go out only
   * when it changes, so a page that missed them asks again.
   */
  receive(message) {
    const { type, slot: entry } = message;
    if (type === "sample-report") {
      this.report();
      return;
    }
    if (type === "sample-layout") {
      if (!this.installLayout(message.entries)) this.post({ type: "error", message: "refused sample layout" });
      return;
    }
    if (!Number.isSafeInteger(entry) || entry < 0 || entry >= this.count ||
        (type === "sample-failed" && typeof message.reason !== "string")) {
      this.post({ type: "error", message: `invalid ${type} message` });
      return;
    }
    if (type === "sample-load" && (!(message.data instanceof Float32Array) ||
        (entry < this.factoryCount ? "id" in message : !Number.isSafeInteger(message.id) || message.id <= 0))) {
      this.post({ type: "error", message: "invalid sample-load message" });
      return;
    }
    const slot = this.slots[entry];
    if (type === "sample-pending") {
      const { frames } = message;
      if (entry >= this.factoryCount || !Number.isInteger(frames) || frames <= 0 || frames > 0x7fffffff) {
        this.post({ type: "error", message: "invalid sample-pending message" });
        return;
      }
      const code = this.wasm.sample_reserve(entry, frames);
      if (code !== 0 && !REFUSALS[code]) return this.post(this.abiError);
      slot.download = code === 0 ? "pending" : "refused";
      slot.excess.limit = REFUSALS[code] ?? null;
      this.report();
      return;
    }
    // The download can still finish after a refusal. Never spend local space on it.
    if (slot.download === "refused") return;
    slot.download = null;
    slot.failure.reason = type === "sample-failed" ? message.reason : null;
    if (type === "sample-load") {
      // A replacement retains its queue position. The next begin discards
      // any uncommitted PCM belonging to a partially copied predecessor.
      if (slot.data === null) {
        this.queue[(this.head + this.queued) % this.queue.length] = entry;
        this.queued++;
      } else this.reply(this.names[entry], slot.id, "superseded");
      slot.data = message.data;
      slot.id = message.id;
      slot.offset = -1;
    }
    this.report();
  }

  // Publish names only after Wasm has accepted the complete prefix and suffix.
  installLayout(entries) {
    if (!Array.isArray(entries) || entries.length > this.slots.length - this.factoryCount) return false;
    for (let index = 0; index < entries.length; index++) {
      const entry = entries[index];
      if (typeof entry?.name !== "string" || entry.name.length > 64 ||
          !Number.isFinite(entry.root) || typeof entry.missing !== "boolean") return false;
      this.wasm.clear_playback_input();
      for (let i = 0; i < entry.name.length; i++) this.wasm.push_playback_char(entry.name.charCodeAt(i));
      if (!this.wasm.sample_layout_stage(index, entry.root)) return false;
    }
    if (!this.wasm.sample_layout_commit(entries.length)) return false;
    let changed = false;
    for (let i = this.count - this.factoryCount; i < entries.length; i++) {
      const entry = entries[i];
      this.names[this.count++] = entry.name;
      if (entry.missing) {
        this.slots[this.factoryCount + i].failure.reason = "Reconnect in Local samples";
        changed = true;
      }
    }
    if (changed) this.report();
    return true;
  }

  reply(name, id, reason) {
    if (id === undefined) return;
    this.receipt.name = name;
    this.receipt.id = id;
    this.receipt.refusal = reason;
    this.post(this.receipt);
  }

  finish(entry, refusal) {
    const slot = this.slots[entry];
    slot.data = null;
    this.head = (this.head + 1) % this.queue.length;
    this.queued--;
    if (refusal === undefined) this.post(this.abiError);
    else this.reply(this.names[entry], slot.id, refusal);
  }

  /**
   * Copy at most `budget` samples, finishing waveforms in order. Call once
   * per render quantum, before rendering, so a finished waveform plays from
   * this block on. Allocates nothing while copying.
   */
  step(budget = SAMPLE_CHUNK) {
    const initial = this.queued;
    while (budget > 0 && this.queued > 0) {
      const entry = this.queue[this.head];
      const load = this.slots[entry];
      if (load.offset < 0) {
        const refusal = this.wasm.sample_load_begin(entry, load.data.length);
        if (refusal !== 0) {
          const limit = REFUSALS[refusal];
          load.excess.limit = limit ?? null;
          this.finish(entry, limit);
          continue;
        }
        load.excess.limit = null;
        load.offset = 0;
      }
      const { data } = load;
      const end = Math.min(data.length, load.offset + budget);
      let refusal = 0;
      let i = load.offset;
      for (; i < end; i++) {
        refusal = this.wasm.sample_load_write(i, data[i]);
        if (refusal !== 0) break;
      }
      budget -= i - load.offset;
      load.offset = i;
      if (refusal !== 0) {
        // The pending waveform is never committed; the next begin reuses it.
        const reason = WRITE_REFUSALS[refusal];
        load.failure.reason = reason ?? null;
        this.finish(entry, reason);
      } else if (end === data.length) {
        const reason = this.wasm.sample_load_commit() ? null : "commit refused";
        if (reason) load.failure.reason = reason;
        this.finish(entry, reason);
      }
    }
    if (this.queued !== initial) this.report();
  }

  /**
   * What the page shows: samples still loading, whether the page is fetching
   * them or they wait to be copied, and loads that failed.
   */
  status() {
    const { loading, failed, overLimit } = this.summary;
    let active = 0, errors = 0, limits = 0;
    for (let i = 0; i < this.count; i++) {
      const slot = this.slots[i];
      if (slot.download === "pending" || slot.data !== null) loading[active++] = this.names[i];
      if (slot.failure.reason !== null) {
        slot.failure.name = this.names[i];
        failed[errors++] = slot.failure;
      }
      if (slot.excess.limit !== null) {
        slot.excess.name = this.names[i];
        overLimit[limits++] = slot.excess;
      }
    }
    loading.length = active;
    failed.length = errors;
    overLimit.length = limits;
    return this.summary;
  }

  report() {
    this.post(this.status());
  }
}
