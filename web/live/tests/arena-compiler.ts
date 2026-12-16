import { scoreCompiler } from "../../score-arena.js";
import * as compiler from "../src/generated/authoring.js";

// The probe has no UI receipt port. Return the actual grant result instead.
self.onmessage = ({ data: memory }) => {
  const scores = scoreCompiler(memory, compiler);
  self.onmessage = ({ data: { id, run, restart, wire } }) => {
    const problem = scores.publish(id, run, restart, wire);
    if (problem) throw Error(problem.message);
    function collect() {
      const kind = scores.decision();
      if (kind) postMessage({ id, kind });
      else setTimeout(collect, 2);
    }
    collect();
  };
};
