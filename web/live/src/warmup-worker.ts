import { instantiateMoonBitWasm } from "../../moonbit-wasm.js";

self.onmessage = ({ data }: MessageEvent<WebAssembly.Module>) => {
  const { player_warm_up } = instantiateMoonBitWasm(data).exports;
  if (typeof player_warm_up !== "function") throw Error("Missing player_warm_up export");
  player_warm_up();
  postMessage(null);
};
