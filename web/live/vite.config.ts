import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { defineConfig, normalizePath } from "vite";
import type { Plugin } from "vite";
import { lezer } from "@lezer/generator/rollup";

const doc = (name: string) => fileURLToPath(new URL(`../../docs/${name}.md`, import.meta.url));

/** What Help shows of the documentation: the block of that name, in place of the comment with it. */
const HELP_BLOCKS = {
  SYNTAX_REFERENCE: doc("mini-notation"),
  SHAPES: doc("sound-notation"),
  PARTS: doc("sound-notation"),
};

const helpFromDocs: Plugin = {
  name: "help-from-docs",
  buildStart() {
    for (const path of Object.values(HELP_BLOCKS)) this.addWatchFile(path);
  },
  transformIndexHtml(html) {
    for (const [name, path] of Object.entries(HELP_BLOCKS)) {
      const block = readFileSync(path, "utf8").split(`<!-- LIVE_${name}_START -->`)[1]?.split(`<!-- LIVE_${name}_END -->`);
      if (block?.length !== 2 || !block[0].trim()) throw new Error(`${path} has no block LIVE_${name}`);
      const parts = html.split(`<!-- LIVE_${name} -->`);
      if (parts.length !== 2) throw new Error(`index.html must have one place for LIVE_${name}`);
      html = parts[0] + block[0].trim() + parts[1];
    }
    return html;
  },
  handleHotUpdate({ file, server }) {
    if (Object.values(HELP_BLOCKS).some(path => normalizePath(path) === normalizePath(file))) {
      server.ws.send({ type: "full-reload" });
      return [];
    }
  },
};

// Required for the memory that the page shares with the engine and the audio callback.
const isolationHeaders = {
  "Cross-Origin-Opener-Policy": "same-origin",
  "Cross-Origin-Embedder-Policy": "require-corp",
};

export default defineConfig({
  plugins: [lezer(), helpFromDocs, {
    name: "isolated-worker-revalidation",
    configurePreviewServer(server) {
      // Vite's static server skips preview.headers on 304. WebKit checks
      // the worker response's COEP again when reopening a graph.
      server.middlewares.use((_request, response, next) => {
        for (const [name, value] of Object.entries(isolationHeaders)) response.setHeader(name, value);
        next();
      });
    },
  }],
  server: {
    port: 5180,
    strictPort: false,
    // Amp orb portals proxy the dev server through per-thread onamp.dev hosts.
    allowedHosts: [".onamp.dev"],
    headers: isolationHeaders,
  },
  build: {
    target: "es2022",
    sourcemap: true,
    rollupOptions: {
      output: {
        manualChunks(id) {
          const path = normalizePath(id);
          if (path.endsWith("/src/generated/authoring.js")) return "authoring";
          if (/\/node_modules\/(?:@codemirror|@lezer)\//.test(path)) return "editor";
        },
      },
    },
  },
});
