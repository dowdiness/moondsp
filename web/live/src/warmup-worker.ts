import { instantiateMoonBitWasm } from "../../moonbit-wasm.js";

self.onmessage = ({ data }: MessageEvent<WebAssembly.Module>) => {
  const { warm_up } = instantiateMoonBitWasm(data).exports;
  if (typeof warm_up !== "function") throw Error("Missing warm_up export");
  warm_up();
  postMessage(null);
};
