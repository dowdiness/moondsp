import { Draft, playerWindow, type DraftEdit } from "./authoring";
import { sameDraftVersion, type DraftVersion } from "./draft-version";
import type { AudioFormat } from "./playback-protocol";

export type Command =
  | { kind: "open"; text: string }
  | { kind: "format"; format: AudioFormat }
  | { kind: "edit"; base: DraftVersion; edits: DraftEdit[] }
  | { kind: "declare"; entries: { name: string; root: string }[] }
  | { kind: "locate"; id: number; rows: number[][]; signals: [number, number][] };

function open({ text }: Extract<Command, { kind: "open" }>) {
  const draft = new Draft(text);
  function report() {
    const state = draft.state();
    const input = state.problem ? null : draft.prepare();
    postMessage({ kind: "draft", state, input, graphs: draft.signalGraphs() });
  }
  report();
  return (message: Command) => {
    switch (message.kind) {
      case "open": throw Error("Draft already opened");
      case "format": {
        const window = playerWindow(message.format);
        if (window.kind === "unsupported") throw Error(window.message);
        draft.checkWithin(window.window);
        report();
        break;
      }
      case "declare":
        postMessage({ kind: "declared", entries: draft.declare(message.entries) });
        report();
        break;
      case "edit":
        if (!sameDraftVersion(message.base, draft.state().version)) {
          self.onmessage = () => { throw Error("Resynchronize in a fresh session"); };
          postMessage({ kind: "resync-required" });
          return;
        }
        draft.edit({ base: message.base, edits: message.edits });
        report();
        break;
      case "locate":
        postMessage({ kind: "locations", id: message.id, version: draft.state().version,
          onsets: draft.locateOnsets(message.rows), signals: draft.locateSignals(message.signals) });
    }
  };
}

self.onmessage = ({ data }: MessageEvent<Command>) => {
  if (data.kind !== "open") throw Error("Missing score session");
  const receive = open(data);
  self.onmessage = event => receive(event.data);
};
