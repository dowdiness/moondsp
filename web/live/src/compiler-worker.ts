import { CURRENT_RUN } from "../../score-arena.js";
import * as compiler from "./generated/authoring.js";

export type Submission = {
  id: number; run: number; restart: boolean; wire: string;
  entries: { name: string; root: string }[];
};

self.onmessage = ({ data: memory }: MessageEvent<WebAssembly.Memory>) => {
  const header = new Int32Array(memory.buffer);
  const submit = compiler.connect_publisher(header);
  self.onmessage = ({ data }: MessageEvent<Submission>) => {
    const { id, run, restart, wire, entries } = data;
    let catalog = compiler.factory_catalog();
    for (const { name, root } of entries) {
      compiler.add_recording(catalog, name, root, next => { catalog = next; }, reason => { throw Error(reason); });
    }
    function publish() {
      const result = run === Atomics.load(header, CURRENT_RUN) ? submit(id, run, restart, wire, catalog) : "expired";
      if (result === "waiting") setTimeout(publish, 2);
      else if (result === "expired" || result === "published") postMessage({ id, run, kind: result });
      else postMessage({ id, run, kind: "problem", problem: JSON.parse(result) });
    }
    publish();
  };
};
