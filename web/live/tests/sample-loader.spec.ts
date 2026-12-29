import { expect, test } from "@playwright/test";
import { readFile } from "node:fs/promises";

const source = await readFile(new URL("../../sample-loader.js", import.meta.url));
const { SampleLoader } = await import(`data:text/javascript;base64,${source.toString("base64")}`);

function setup(factoryCount: number, locals: string[], overrides = {}) {
  const replies: { type: string }[] = [];
  const loader = new SampleLoader({
    sample_bank_capacity: () => 2,
    sample_bank_count: () => factoryCount,
    sample_bank_name_length: () => 1,
    sample_bank_name_char: () => 102,
    sample_clear_name() {},
    sample_push_char() {},
    sample_layout_stage: () => true,
    sample_layout_commit: () => true,
    sample_reserve: () => 0,
    sample_load_begin: () => 0,
    sample_load_append: () => 0,
    sample_load_commit: () => true,
    ...overrides,
  }, (message: { type: string }) => replies.push(structuredClone(message)));
  loader.receive({
    type: "sample-layout",
    entries: locals.map(name => ({ name, root: 60, missing: false })),
  });
  const send = (slot: number, id: number) => loader.receive({ type: "sample-load", channels: 1, slot, id, data: new Float32Array(2) });
  const receipts = () => replies.filter(message => message.type === "sample-receipt");
  return { loader, replies, send, receipts };
}

test("only a successful layout commit authorizes local sample slots, and an earlier list is not an error", () => {
  const { loader, replies, send, receipts } = setup(0, ["wind"], {
    sample_layout_commit: (count: number) => count === 1,
  });
  const entries = ["wind", "rain"].map(name => ({ name, root: 60, missing: false }));
  loader.receive({ type: "sample-layout", entries });
  expect(replies.at(-1)?.type).toBe("error");
  send(1, 1);
  expect(replies.at(-1)?.type).toBe("error");
  replies.length = 0;
  loader.receive({ type: "sample-layout", entries: [] });
  send(0, 2);
  expect(loader.step()).toBe(false);
  expect(receipts()).toEqual([{ type: "sample-receipt", name: "wind", id: 2, refusal: null }]);
  expect(replies.some(message => message.type === "error")).toBe(false);
});

test("stereo charges each scalar and only publishes after the last right sample", () => {
  const writes: number[] = [];
  const { loader, receipts, replies } = setup(0, ["wide"], {
    sample_load_begin(slot: number, frames: number, channels: number) {
      expect([slot, frames, channels]).toEqual([0, 8193, 2]);
      return 0;
    },
    sample_load_append(value: number) { writes.push(value); return 0; },
  });
  const data = new Float32Array(16386);
  data.set([1, -1], 16384);
  const load = { type: "sample-load", slot: 0, id: 1, channels: 2, data };
  loader.receive(load);
  loader.step();
  expect(writes).toHaveLength(16384);
  for (const invalid of [{ channels: undefined }, { channels: 3 }, { data: data.subarray(1) }]) {
    loader.receive({ ...load, ...invalid });
    expect(replies.pop()?.type).toBe("error");
  }
  loader.step(1);
  expect(receipts()).toEqual([]);
  loader.step(1);
  expect(writes.slice(-2)).toEqual([1, -1]);
  expect(receipts()).toEqual([{ type: "sample-receipt", name: "wide", id: 1, refusal: null }]);
});

test("a full queue wraps without reordering or confusing a later failure with a commit", () => {
  const { loader, send, receipts } = setup(0, ["a", "b"]);
  send(1, 1);
  send(0, 2);
  loader.step(3);
  send(1, 3);
  send(0, 4);
  loader.receive({ type: "sample-failed", slot: 0, reason: "decode failed" });
  expect(loader.status()).toEqual({ type: "sample-status", loading: ["a", "b"], failed: [], overLimit: [] });
  loader.step(4);
  expect(receipts()).toEqual([
    { type: "sample-receipt", name: "b", id: 1, refusal: null },
    { type: "sample-receipt", name: "a", id: 2, refusal: "superseded" },
    { type: "sample-receipt", name: "a", id: 4, refusal: null },
    { type: "sample-receipt", name: "b", id: 3, refusal: null },
  ]);
  expect(loader.status()).toEqual({ type: "sample-status", loading: [], failed: [], overLimit: [] });
});

test("a failed append spends the last write and a retry clears the previous failure", () => {
  let writes = 0;
  const { loader, send, receipts } = setup(0, ["a", "b"], {
    sample_load_append: () => ++writes === 2 ? 3 : 0,
  });
  send(0, 1);
  send(1, 2);
  loader.step(2);
  expect(writes).toBe(2);
  expect(loader.status().failed).toEqual([{ name: "a", reason: "non-finite sample" }]);
  send(0, 3);
  expect(loader.status().failed).toEqual([]);
  loader.step(4);
  expect(receipts()).toEqual([
    { type: "sample-receipt", name: "a", id: 1, refusal: "non-finite sample" },
    { type: "sample-receipt", name: "b", id: 2, refusal: null },
    { type: "sample-receipt", name: "a", id: 3, refusal: null },
  ]);
});

test("absolute slots address the factory prefix and committed local suffix", () => {
  const begun: number[] = [];
  const { loader, send, receipts } = setup(1, ["rain"], {
    sample_load_begin: (slot: number) => { begun.push(slot); return 0; },
  });
  loader.receive({ type: "sample-pending", channels: 1, slot: 0, frames: 1 });
  expect(loader.status()).toEqual({ type: "sample-status", loading: ["f"], failed: [], overLimit: [] });
  loader.receive({ type: "sample-failed", slot: 0, reason: "offline" });
  expect(loader.status().failed).toEqual([{ name: "f", reason: "offline" }]);
  send(1, 7);
  loader.receive({ type: "sample-load", channels: 1, slot: 0, data: new Float32Array(1) });
  loader.step();
  expect(begun).toEqual([1, 0]);
  expect(receipts()).toEqual([{ type: "sample-receipt", name: "rain", id: 7, refusal: null }]);
  loader.receive({ type: "sample-failed", slot: 0, reason: "offline" });
  expect(loader.status()).toEqual({ type: "sample-status", loading: [], failed: [], overLimit: [] });
});

test("a refused reservation cannot fall back to dynamic memory when the download finishes", () => {
  const { loader, replies } = setup(1, ["wind"], {
    sample_reserve: (slot: number, frames: number) => slot === 0 && frames === 400 ? 3 : 0,
    sample_load_begin: () => { throw new Error("unexpected dynamic allocation"); },
  });
  for (const frames of [undefined, 0, -1, 1.1, 2 ** 32 + 1]) {
    loader.receive({ type: "sample-pending", channels: 1, slot: 0, frames });
    expect(replies.pop()?.type).toBe("error");
  }
  loader.receive({ type: "sample-pending", channels: 1, slot: 0, frames: 400 });
  loader.receive({ type: "sample-load", channels: 1, slot: 0, data: new Float32Array(400) });
  loader.step();
  expect(loader.status().overLimit).toEqual([{ name: "f", limit: "memory" }]);
  expect(loader.status().loading).toEqual([]);
});

test("invalid slots and load IDs are protocol errors, not sample statuses", () => {
  const { loader, replies } = setup(1, []);
  const data = new Float32Array(1);
  for (const type of ["sample-pending", "sample-failed", "sample-load"]) {
    for (const slot of [undefined, -1, 0.5, "0", 1, 2]) {
      loader.receive({ type, slot, name: "f", data, reason: "offline" });
      expect(replies.pop()?.type).toBe("error");
    }
  }
  loader.receive({ type: "sample-load", channels: 1, slot: 0, id: 1, data });
  expect(replies.pop()?.type).toBe("error");
  loader.receive({ type: "sample-layout", entries: [{ name: "rain", root: 60, missing: false }] });
  for (const id of [undefined, 0, -1, 1.5, Number.MAX_SAFE_INTEGER + 1]) {
    loader.receive({ type: "sample-load", channels: 1, slot: 1, id, data });
    expect(replies.pop()?.type).toBe("error");
  }
  expect(replies).toEqual([]);
  expect(loader.status()).toEqual({ type: "sample-status", loading: [], failed: [], overLimit: [] });
});

test("unknown begin or append codes report protocol errors without a receipt or commit", () => {
  for (const operation of ["sample_load_begin", "sample_load_append"]) {
    const { loader, send, replies, receipts } = setup(1, ["rain"], {
      [operation]: () => 99,
      sample_load_commit: () => { throw new Error("unexpected commit"); },
    });
    send(1, 1);
    loader.step();
    loader.step();
    expect(replies.filter(message => message.type === "error")).toHaveLength(1);
    expect(receipts()).toEqual([]);
    expect(loader.status()).toEqual({ type: "sample-status", loading: [], failed: [], overLimit: [] });
  }
});

test("a load gets exactly one correlated receipt, and only a successful commit means installed", () => {
  let begin = 0, append = 0, commit = 0, commits = 0;
  const { loader, send, receipts } = setup(1, ["a"], {
    sample_load_begin: () => begin,
    sample_load_append: () => append,
    sample_load_commit: () => { commits++; return commit; },
  });
  send(1, 1);
  loader.step(1);
  expect(receipts()).toEqual([]);
  send(1, 2);
  begin = 3;
  loader.step();
  expect(loader.status().overLimit).toEqual([{ name: "a", limit: "memory" }]);
  send(1, 3);
  expect(loader.status().overLimit).toEqual([]);
  begin = 0;
  append = 3;
  loader.step();
  expect(commits).toBe(0);
  send(1, 4);
  append = 0;
  loader.step();
  expect(loader.status().failed).toEqual([{ name: "a", reason: "commit refused" }]);
  send(1, 5);
  commit = 1;
  loader.step();
  expect(commits).toBe(2);
  expect(loader.status().failed).toEqual([]);
  expect(receipts()).toEqual([
    { type: "sample-receipt", id: 1, name: "a", refusal: "superseded" },
    { type: "sample-receipt", id: 2, name: "a", refusal: "memory" },
    { type: "sample-receipt", id: 3, name: "a", refusal: "non-finite sample" },
    { type: "sample-receipt", id: 4, name: "a", refusal: "commit refused" },
    { type: "sample-receipt", id: 5, name: "a", refusal: null },
  ]);
});

test("late download failure cannot override queued, copying, ready, overLimit, or refused phases", () => {
  let beginCode = 0;
  const { loader, send, replies } = setup(1, ["a"], {
    sample_reserve: () => 3,
    sample_load_begin: () => beginCode,
  });

  // refused (factory slot 0)
  loader.receive({ type: "sample-pending", channels: 1, slot: 0, frames: 10 });
  const beforeRefusedFail = replies.length;
  loader.receive({ type: "sample-failed", slot: 0, reason: "late network error" });
  expect(replies).toHaveLength(beforeRefusedFail);
  expect(loader.status().overLimit).toEqual([{ name: "f", limit: "memory" }]);
  expect(loader.status().failed).toEqual([]);

  // queued (local slot 1)
  send(1, 1);
  const beforeQueuedFail = replies.length;
  loader.receive({ type: "sample-failed", slot: 1, reason: "late download error" });
  expect(replies).toHaveLength(beforeQueuedFail);
  expect(loader.status().loading).toEqual(["a"]);
  expect(loader.status().failed).toEqual([]);

  // copying (local slot 1, partially copied)
  loader.step(1);
  const beforeCopyingFail = replies.length;
  loader.receive({ type: "sample-failed", slot: 1, reason: "late download error" });
  expect(replies).toHaveLength(beforeCopyingFail);
  expect(loader.status().loading).toEqual(["a"]);
  expect(loader.status().failed).toEqual([]);

  // ready (local slot 1, finished)
  loader.step(1);
  const beforeReadyFail = replies.length;
  loader.receive({ type: "sample-failed", slot: 1, reason: "late download error" });
  expect(replies).toHaveLength(beforeReadyFail);
  expect(loader.status().failed).toEqual([]);

  // overLimit (local slot 1)
  beginCode = 3;
  send(1, 2);
  loader.step();
  const beforeOverLimitFail = replies.length;
  loader.receive({ type: "sample-failed", slot: 1, reason: "late download error" });
  expect(replies).toHaveLength(beforeOverLimitFail);
  expect(loader.status().overLimit).toEqual([
    { name: "f", limit: "memory" },
    { name: "a", limit: "memory" },
  ]);
  expect(loader.status().failed).toEqual([]);
});

test("repeated superseding loads keep queue bounded and preserve FIFO order", () => {
  const { loader, send, receipts } = setup(0, ["a", "b"]);
  // Queue both slots at full capacity (2), then supersede both while queued and copying.
  send(0, 1);
  send(1, 2);
  send(0, 3);
  send(1, 4);
  loader.step(1); // starts copying slot 0 (id 3)
  send(0, 5);     // supersedes copying slot 0 without duplicating its queue entry
  send(1, 6);     // supersedes queued slot 1 without duplicating its queue entry
  expect(loader.queued).toBe(2);
  loader.step(10);
  expect(loader.queued).toBe(0);
  expect(receipts()).toEqual([
    { type: "sample-receipt", name: "a", id: 1, refusal: "superseded" },
    { type: "sample-receipt", name: "b", id: 2, refusal: "superseded" },
    { type: "sample-receipt", name: "a", id: 3, refusal: "superseded" },
    { type: "sample-receipt", name: "b", id: 4, refusal: "superseded" },
    { type: "sample-receipt", name: "a", id: 5, refusal: null },
    { type: "sample-receipt", name: "b", id: 6, refusal: null },
  ]);
});
