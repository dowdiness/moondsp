import { expect, test } from "@playwright/test";
import { DraftChannel, type Reply } from "../src/draft-channel";

type Handler = ((event: { data: unknown }) => void) | null;
const scope = globalThis as unknown as { self: { onmessage: Handler }; postMessage: (reply: unknown) => void };
scope.self = { onmessage: null };
await import("../src/score-worker");
const begin = scope.self.onmessage;

/** The score worker in this thread. It answers after the caller has gone on, as a worker does. */
function open(text: string) {
  scope.self.onmessage = begin;
  let isTerminated = false;
  const worker = {
    onmessage: null as Handler,
    postMessage(message: unknown) {
      const data = structuredClone(message);
      queueMicrotask(() => { if (!isTerminated) scope.self.onmessage!({ data }); });
    },
    terminate() { isTerminated = true; },
  };
  scope.postMessage = reply => worker.onmessage?.({ data: structuredClone(reply) });
  const replies: Reply[] = [];
  const channel = new DraftChannel(worker as unknown as Worker, text, reply => replies.push(reply));
  const settle = () => new Promise(resolve => setTimeout(resolve, 0));
  return { channel, replies, settle };
}

test("samples and edits share one ordered history", async () => {
  const { channel, replies, settle } = open('note("60")');
  channel.declare([{ name: "rain", root: "A4" }]);
  channel.edit([{ from: 6, to: 8, inserted: "62" }]);
  expect(channel.current).toBe(false);
  await settle();
  expect(channel.current).toBe(true);
  channel.locate(7, [], []);
  await settle();
  expect(replies.map(reply => reply.kind === "draft" ? reply.state.text : reply.kind)).toEqual(
    ['note("60")', "declared", 'note("60")', 'note("62")', "locations"]);
  expect(replies.at(-1)).toMatchObject({ id: 7, version: [expect.anything(), 2] });
});

test("more edits than can wait ask for a new session, and nothing is answered any more", async () => {
  const { channel, replies, settle } = open('note("60")');
  for (let i = 0; i < 65; i++) channel.edit([{ from: 0, to: 0, inserted: " " }]);
  await settle();
  expect(replies).toEqual([{ kind: "resync-required" }]);
  expect(() => channel.edit([])).toThrow("Score session closed");
});
