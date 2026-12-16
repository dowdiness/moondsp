import { expect, test } from "@playwright/test";
import { decodeWorkletMessage, RequestId } from "../src/playback-protocol";

test("receipts carry the player's state and mode by name, not by ABI code", () => {
  const receipt = { type: "player-receipt", run: 0, id: 1,
    outcome: "accepted", state: "Playing", mode: "song", cyclePosition: 0, samplePosition: 128, tempo: 60,
    rejectedCount: 0 };
  const decoded = decodeWorkletMessage(receipt);
  expect(decoded.kind).toBe("receipt");
  if (decoded.kind === "receipt") expect(decoded.receipt).toMatchObject({ state: "Playing", mode: "song" });
  expect(decodeWorkletMessage({ ...receipt, state: 2, mode: 2 }).kind).toBe("protocol-error");
});

test("a receipt names one of three outcomes; only refusals carry a message", () => {
  const snapshot = { type: "player-receipt", run: 0, id: 1, state: "Playing", mode: "song", cyclePosition: 0,
    samplePosition: 128, tempo: 60, rejectedCount: 0 };
  const restart = decodeWorkletMessage({ ...snapshot, outcome: "restart-required", message: "song layout changed" });
  expect(restart.kind === "receipt" && restart.receipt).toMatchObject({ kind: "restart-required", message: "song layout changed" });
  expect(decodeWorkletMessage({ ...snapshot, outcome: "rejected" }).kind).toBe("protocol-error");
  expect(decodeWorkletMessage({ ...snapshot, outcome: "restart", message: "" }).kind).toBe("protocol-error");
  expect(decodeWorkletMessage({ ...snapshot, accepted: true }).kind).toBe("protocol-error");
});

test("rejects incomplete or unknown replies", () => {
  expect(decodeWorkletMessage({ type: "player-receipt", run: 0, id: 1 }).kind).toBe("protocol-error");
  expect(decodeWorkletMessage({ type: "invented-success", id: 1 }).kind).toBe("protocol-error");
});

test("request IDs fit the signed arena word and never wrap", () => {
  for (const id of [0, -1, 1.5, 0x80000000, Number.MAX_SAFE_INTEGER + 1]) {
    expect(RequestId.decode(id)).toBeNull();
  }
  const last = RequestId.decode(0x7ffffffe)!.next();
  expect(last).toEqual(RequestId.decode(0x7fffffff));
  expect(() => last.next()).toThrow(RangeError);
});

test("readiness carries the format the worklet built its player for", () => {
  const ready = { type: "ready", mode: "scheduler-dsp", sampleRate: 44100, blockSize: 256 };
  expect(decodeWorkletMessage(ready)).toEqual({ kind: "ready", format: { sampleRate: 44100, blockSize: 256 } });
  for (const broken of [{ sampleRate: undefined }, { sampleRate: 0 }, { blockSize: 0 }, { blockSize: 127.5 }]) {
    expect(decodeWorkletMessage({ ...ready, ...broken }).kind).toBe("protocol-error");
  }
});

test("status requires semantic mode/state strings and finite nonnegative musical position", () => {
  const status = { type: "player-status", run: 0, state: "Paused", mode: "pattern", cyclePosition: 1.25,
    samplePosition: 48000, tempo: 120, rejectedCount: 2 };
  expect(decodeWorkletMessage(status)).toMatchObject({ kind: "status", mode: "pattern", cyclePosition: 1.25, rejectedCount: 2 });
  for (const field of ["state", "mode"] as const) {
    expect(decodeWorkletMessage({ ...status, [field]: 0 }).kind).toBe("protocol-error");
  }
  expect(decodeWorkletMessage({ ...status, mode: "invalid" }).kind).toBe("protocol-error");
  for (const cyclePosition of [undefined, -1, Number.NaN, Number.POSITIVE_INFINITY]) {
    expect(decodeWorkletMessage({ ...status, cyclePosition }).kind).toBe("protocol-error");
  }
  for (const rejectedCount of [undefined, -1, 1.5]) {
    expect(decodeWorkletMessage({ ...status, rejectedCount }).kind).toBe("protocol-error");
  }
});

test("sample status names what is loading, which loads failed, and which a limit refused", () => {
  const status = { type: "sample-status", loading: ["ping"], failed: [{ name: "piano_c4", reason: "fetch: 404" }],
    overLimit: [{ name: "burst", limit: "memory" }] };
  expect(decodeWorkletMessage(status)).toEqual({
    kind: "samples", loading: ["ping"], failed: [{ name: "piano_c4", reason: "fetch: 404" }],
    overLimit: [{ name: "burst", limit: "memory" }],
  });
  for (const broken of [{ loading: "ping" }, { loading: [1] }, { failed: undefined }, { failed: [{ name: "piano_c4" }] },
    { overLimit: [{ name: "burst" }] }, { overLimit: undefined }]) {
    expect(decodeWorkletMessage({ ...status, ...broken }).kind).toBe("protocol-error");
  }
});
