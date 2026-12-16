// Install only in the browser test bundle, never in public/ or dist/.
import { execFileSync } from "node:child_process";
import { copyFileSync, cpSync } from "node:fs";
import { build } from "vite";

const root = new URL("../../../", import.meta.url);
execFileSync("moon", ["build", "scripts/score_arena", "scripts/score_admission", "--target", "wasm-gc", "--release"], {
  cwd: root, env: { ...process.env, NEW_MOON_MOD: "0" }, stdio: "inherit",
});
cpSync("tests/arena", "dist-e2e/arena", { recursive: true });
copyFileSync(new URL("_build/wasm-gc/release/build/scripts/score_admission/score_admission.wasm", root),
  "dist-e2e/arena/reference.wasm");
copyFileSync("src/generated/authoring.js", "dist-e2e/arena/authoring.js");
copyFileSync("../score-arena.js", "dist-e2e/arena/score-arena.js");
execFileSync("moon-wasm-opt", ["--all-features", "../score-reader.wat", "-o", "dist-e2e/arena/reader.wasm"]);
await build({ configFile: false, publicDir: false, build: { outDir: "dist-e2e/arena", emptyOutDir: false,
  lib: { entry: { worker: "src/score-worker.ts", session: "tests/arena-session.ts", compiler: "tests/arena-compiler.ts" }, formats: ["es"],
    fileName: (_, name) => `${name}.js` } } });
copyFileSync(new URL("_build/wasm-gc/release/build/scripts/score_arena/score_arena.wasm", root),
  "dist-e2e/arena/probe.wasm");
