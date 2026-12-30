// Copies decoded samples into the engine's sample store, a bounded number at a
// time, so that it renders in between (ADR-0026). JS cannot write a wasm-gc
// array, so every sample is one export call: about 6 ns warm and 8-17 ns cold
// (docs/performance/2026-11-24-sample-copy.md).

export const SAMPLE_CHUNK = 16384;

// `sample_load_begin`'s refusals, as the status channel names them.
const REFUSALS = { 1: "entries", 2: "length", 3: "memory", 4: "no-store" };

// `sample_load_append`'s refusals, as a failed load's reason.
const APPEND_REFUSALS = {
  1: "no load in progress",
  2: "waveform already full",
  3: "non-finite sample",
  4: "no sample store",
};

// Single source of truth for queue membership: a slot is in `this.queue`
// if and only if its phase is `"queued"` or `"copying"`.
function isQueued(phase) {
  return phase === "queued" || phase === "copying";
}

function isValidChannels(channels) {
  return channels === 1 || channels === 2;
}

/** Gives a text to the program, for the call that reads it. */
export function pushText(wasm, text) {
  wasm.text_clear();
  for (let i = 0; i < text.length; i++) wasm.text_push(text.charCodeAt(i));
}

/**
 * Gives the samples that the user added to the program, in their order. Those that
 * it has already stay. Returns whether it took them, all or none.
 */
export function commitSampleLayout(wasm, entries) {
  if (!Array.isArray(entries)) return false;
  for (let index = 0; index < entries.length; index++) {
    const { name, root, missing } = entries[index] ?? {};
    if (typeof name !== "string" || !Number.isFinite(root) || typeof missing !== "boolean") return false;
    pushText(wasm, name);
    if (!wasm.sample_layout_stage(index, root)) return false;
  }
  return wasm.sample_layout_commit(entries.length);
}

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
      phase: "idle", data: null, channels: 0, offset: 0, id: undefined,
      failure: { name: "", reason: null }, excess: { name: "", limit: null },
    }));
    this.queue = new Int32Array(capacity);
    this.head = 0;
    this.queued = 0;
    this.receipt = { type: "sample-receipt", name: "", id: 0, refusal: null };
    this.summary = { type: "sample-status", loading: [], failed: [], overLimit: [] };
    this.abiError = { type: "error", message: "unknown sample load refusal code" };
  }

  isValidSlot(entry) {
    return Number.isSafeInteger(entry) && entry >= 0 && entry < this.count;
  }

  /**
   * Take a message about bank samples: `sample-pending` and `sample-failed`
   * from the page, which fetches and decodes, a `sample-load`, or
   * `sample-report`, which asks for the current status: reports go out only
   * when it changes, so a page that missed them asks again.
   */
  receive(message) {
    const { type, slot: entry, channels } = message;
    switch (type) {
      case "sample-report":
        this.report();
        return;

      case "sample-layout":
        this.installLayout(message.entries);
        return;

      case "sample-pending": {
        const { frames } = message;
        if (!this.isValidSlot(entry) || entry >= this.factoryCount ||
            !Number.isInteger(frames) || frames <= 0 || frames > 0x7fffffff) {
          this.post({ type: "error", message: "invalid sample-pending message" });
          return;
        }
        if (!isValidChannels(channels)) {
          this.post({ type: "error", message: "invalid sample-pending channels" });
          return;
        }
        const outcome = this.transitionPending(entry, frames, channels);
        if (outcome === "abi-error") this.post(this.abiError);
        else if (outcome === "changed") this.report();
        return;
      }

      case "sample-failed": {
        if (!this.isValidSlot(entry) || typeof message.reason !== "string") {
          this.post({ type: "error", message: "invalid sample-failed message" });
          return;
        }
        if (this.transitionFailed(entry, message.reason)) this.report();
        return;
      }

      case "sample-load": {
        if (!this.isValidSlot(entry)) {
          this.post({ type: "error", message: "invalid sample-load message" });
          return;
        }
        if (!isValidChannels(channels)) {
          this.post({ type: "error", message: "invalid sample-load channels" });
          return;
        }
        if (!(message.data instanceof Float32Array) ||
            message.data.length % channels !== 0 || message.data.length > 0x7fffffff ||
            (entry < this.factoryCount ? "id" in message : !Number.isSafeInteger(message.id) || message.id <= 0)) {
          this.post({ type: "error", message: "invalid sample-load message" });
          return;
        }
        const superseded = this.transitionEnqueue(entry, message);
        if (superseded === null) return;
        if (superseded !== undefined) this.reply(this.names[entry], superseded, "superseded");
        this.report();
        return;
      }
    }
  }

  transitionPending(entry, frames, channels) {
    const slot = this.slots[entry];
    // Only the initial factory download needs a reservation. A retry reuses it.
    if (slot.phase !== "idle") return "noop";
    const code = this.wasm.sample_reserve(entry, frames, channels);
    if (code !== 0 && !REFUSALS[code]) return "abi-error";
    slot.phase = code === 0 ? "pending" : "refused";
    slot.excess.limit = REFUSALS[code] ?? null;
    return "changed";
  }

  transitionFailed(entry, reason) {
    const slot = this.slots[entry];
    // A download diagnostic cannot override a refused, queued, copying, ready,
    // overLimit, or already-failed slot.
    if (slot.phase !== "pending" && slot.phase !== "idle") return false;
    slot.phase = "failed";
    slot.failure.reason = reason;
    return true;
  }

  /**
   * Returns `null` when ignored (`refused` reservation), `undefined` when
   * enqueued without superseding a local transfer ID, or the superseded ID.
   */
  transitionEnqueue(entry, message) {
    const slot = this.slots[entry];
    // The download can still finish after a refusal. Never spend local space on it.
    if (slot.phase === "refused") return null;
    let supersededId = undefined;
    // Queue membership is owned solely by `slot.phase`. A replacement retains
    // its queue position; the next begin discards uncommitted PCM.
    if (isQueued(slot.phase)) {
      supersededId = slot.id;
    } else {
      this.queue[(this.head + this.queued) % this.queue.length] = entry;
      this.queued++;
    }
    slot.phase = "queued";
    slot.data = message.data;
    slot.channels = message.channels;
    slot.id = message.id;
    slot.offset = 0;
    return supersededId;
  }

  /**
   * Takes the samples that the user added. The list comes by itself and with each score. It
   * only grows, so a shorter one was sent before the last one.
   */
  installLayout(entries) {
    if (Array.isArray(entries) && entries.length < this.count - this.factoryCount) return;
    if (!commitSampleLayout(this.wasm, entries)) {
      this.post({ type: "error", message: "refused sample layout" });
      return;
    }
    let isAnyMissing = false;
    for (let i = this.count - this.factoryCount; i < entries.length; i++) {
      const entry = entries[i];
      this.names[this.count++] = entry.name;
      if (entry.missing) {
        const slot = this.slots[this.factoryCount + i];
        slot.phase = "failed";
        slot.failure.reason = "Reconnect in Local samples";
        isAnyMissing = true;
      }
    }
    if (isAnyMissing) this.report();
  }

  reply(name, id, reason) {
    if (id === undefined) return;
    this.receipt.name = name;
    this.receipt.id = id;
    this.receipt.refusal = reason;
    this.post(this.receipt);
  }

  transitionFinish(entry, refusal, limit = false) {
    const slot = this.slots[entry];
    slot.data = null;
    slot.id = undefined;
    this.head = (this.head + 1) % this.queue.length;
    this.queued--;
    if (refusal === undefined) {
      slot.phase = "idle";
      return "abi-error";
    }
    if (refusal === null) slot.phase = "ready";
    else if (limit) {
      slot.phase = "overLimit";
      slot.excess.limit = refusal;
    } else {
      slot.phase = "failed";
      slot.failure.reason = refusal;
    }
    return "reply";
  }

  finish(entry, refusal, limit = false) {
    const id = this.slots[entry].id;
    const outcome = this.transitionFinish(entry, refusal, limit);
    if (outcome === "abi-error") this.post(this.abiError);
    else this.reply(this.names[entry], id, refusal);
  }

  /**
   * Copy at most `budget` Float values, finishing waveforms in order. Call once
   * between two fills of the ring: a finished waveform plays from the next block
   * on. Returns whether there is more to copy.
   */
  step(budget = SAMPLE_CHUNK) {
    const initial = this.queued;
    while (budget > 0 && this.queued > 0) {
      const entry = this.queue[this.head];
      const load = this.slots[entry];
      if (load.phase === "queued") {
        const refusal = this.wasm.sample_load_begin(entry, load.data.length / load.channels, load.channels);
        if (refusal !== 0) {
          this.finish(entry, REFUSALS[refusal], true);
          continue;
        }
        load.phase = "copying";
      }
      const { data } = load;
      const end = Math.min(data.length, load.offset + budget);
      let refusal = 0;
      let i = load.offset;
      for (; i < end; i++) {
        refusal = this.wasm.sample_load_append(data[i]);
        if (refusal !== 0) break;
      }
      budget -= i - load.offset;
      load.offset = i;
      if (refusal !== 0) {
        budget--; // The failed append also consumed one Wasm call.
        this.finish(entry, APPEND_REFUSALS[refusal]);
      } else if (end === data.length) {
        this.finish(entry, this.wasm.sample_load_commit() ? null : "commit refused");
      }
    }
    if (this.queued !== initial) this.report();
    return this.queued > 0;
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
      const phase = slot.phase;
      if (phase === "pending" || isQueued(phase)) {
        loading[active++] = this.names[i];
      } else if (phase === "failed") {
        slot.failure.name = this.names[i];
        failed[errors++] = slot.failure;
      } else if (phase === "refused" || phase === "overLimit") {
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
