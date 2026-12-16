import "./local-picker.css";
import { encodeManifest, manifestByteLimit, parseManifest, sampleRootMatches, type Draft } from "./authoring";
import type { ProjectSamples, LocalSample } from "./local-samples";

function loadChoice(source: LocalSample | undefined, root: string) {
  if (!source) return { label: "Add", error: "" };
  return {
    label: source.audio ? "Replace" : "Reconnect",
    error: sampleRootMatches(root, source.midi) ? "" : `Keep the root at ${source.root} or use a new name.`,
  };
}

export function mountLocalPicker(
  samples: ProjectSamples,
  draft: Pick<Draft, "declare">,
  catalogChanged: () => void,
): { dispose(): void } {
  const audio = document.getElementById("local-file");
  const name = document.getElementById("local-name");
  const root = document.getElementById("local-root");
  const load = document.getElementById("local-load");
  const status = document.getElementById("local-status");
  const list = document.getElementById("local-list");
  const manifest = document.getElementById("local-manifest");
  const open = document.getElementById("local-import");
  const save = document.getElementById("local-export");
  if (!(audio instanceof HTMLInputElement && name instanceof HTMLInputElement && root instanceof HTMLInputElement &&
    load instanceof HTMLButtonElement && status instanceof HTMLElement && list instanceof HTMLUListElement &&
    manifest instanceof HTMLInputElement && open instanceof HTMLButtonElement && save instanceof HTMLButtonElement)) {
    throw new Error("Missing local sample controls");
  }

  const session = new AbortController();
  const { signal } = session;
  const sources = samples.entries;
  let pending: AbortController | undefined;
  let noticeFor: string | undefined;
  let suggested = "";

  const show = (message: string, error = false) => {
    status.textContent = message;
    status.classList.toggle("is-error", error);
  };

  const renderList = () => {
    save.disabled = sources.size === 0;
    list.replaceChildren(...Array.from(sources.values(), entry => {
      const row = document.createElement("li");
      const label = document.createElement("span");
      const title = document.createElement("strong");
      title.textContent = `${entry.name} · ${entry.root}`;
      // A manifest path alone can be nearly 1 MiB. Keep the filename visible.
      const path = entry.file.length > 96 ? `${entry.file.slice(0, 24)}…${entry.file.slice(-64)}` : entry.file;
      label.append(title, `${samples.state(entry)} · ${path}`);
      const button = document.createElement("button");
      button.type = "button";
      button.value = entry.name;
      const action = entry.audio ? "Replace" : "Reconnect";
      button.textContent = `${action}…`;
      button.setAttribute("aria-label", `${action} ${entry.name}`);
      row.append(label, button);
      return row;
    }));
  };

  samples.observe(change => {
    if (change.kind === "catalog") return catalogChanged();
    renderList();
    if (!noticeFor) return;
    if (change.kind === "transfer" && (noticeFor !== change.name || change.queued)) return;
    const sample = sources.get(noticeFor)!;
    const refusal = change.kind === "transfer" ? change.refusal
      : change.interrupted.has(noticeFor) ? "Audio graph closed" : null;
    if (refusal !== null) {
      // A fresh graph can replay the old recording, not this failed selection.
      noticeFor = undefined;
      show(`${sample.name}: ${refusal}`, true);
    } else show(`${samples.state(sample)} ${sample.name} · ${sample.root}`);
  }, signal);

  const refresh = () => {
    pending?.abort();
    noticeFor = undefined;
    const key = name.value.trim();
    const pitch = root.value;
    const { label, error } = loadChoice(sources.get(key), pitch);
    load.textContent = label;
    load.disabled = !audio.files?.length || !key || !pitch || !!error;
    show(error, !!error);
  };

  const reset = () => {
    audio.value = name.value = suggested = "";
    root.value = "A4";
    refresh();
  };

  // Selecting another file or editing either field supersedes any pending read or decode.
  const run = async (message: string, task: (signal: AbortSignal) => Promise<string>, sampleName?: string) => {
    pending?.abort();
    pending = new AbortController();
    const request = pending.signal;
    noticeFor = undefined;
    load.disabled = true;
    show(message);
    try {
      const result = await task(request);
      if (request.aborted) return;
      pending = undefined;
      renderList();
      reset();
      noticeFor = sampleName;
      show(result);
    } catch (error) {
      if (request.aborted) return;
      pending = undefined;
      renderList();
      refresh();
      show(error instanceof Error ? error.message : String(error), true);
    }
  };

  audio.addEventListener("change", () => {
    const file = audio.files?.[0];
    if (file && (!name.value || name.value === suggested)) {
      suggested = file.name.replace(/\.(wav|flac)$/i, "").replace(/[^a-zA-Z0-9_]+/g, "_");
      name.value = suggested;
    }
    refresh();
  }, { signal });
  name.addEventListener("input", refresh, { signal });
  root.addEventListener("input", refresh, { signal });
  list.addEventListener("click", event => {
    if (!(event.target instanceof HTMLButtonElement)) return;
    const entry = sources.get(event.target.value)!;
    audio.value = suggested = "";
    name.value = entry.name;
    root.value = entry.root;
    refresh();
    audio.focus();
    audio.click();
  }, { signal });
  load.addEventListener("click", () => {
    const file = audio.files?.[0];
    if (!file) return;
    const input = { name: name.value.trim(), file: file.name, root: root.value };
    void run(`Loading ${file.name}…`, async request => {
      try {
        const state = await samples.load(draft, input, file, request);
        return `${state} ${input.name} · ${sources.get(input.name)!.root}`;
      } catch (error) {
        throw new Error(`${input.name}: ${error instanceof Error ? error.message : error}`);
      }
    }, input.name);
  }, { signal });
  open.addEventListener("click", () => manifest.click(), { signal });
  manifest.addEventListener("change", () => {
    const file = manifest.files?.[0];
    manifest.value = "";
    if (!file) return;
    void run(`Reading ${file.name}…`, async request => {
      if (file.size > manifestByteLimit()) throw new Error("Sample manifest exceeds 1 MiB");
      const bytes = new Uint8Array(await file.arrayBuffer());
      request.throwIfAborted();
      const entries = parseManifest(bytes);
      samples.register(draft, entries);
      return `Imported ${entries.length}. Reconnect each missing file.`;
    });
  }, { signal });
  save.addEventListener("click", () => {
    const samples = Array.from(sources.values());
    const bytes = encodeManifest(samples);
    if (typeof bytes === "string") {
      show(bytes, true);
      status.scrollIntoView({ block: "nearest" });
      return;
    }
    const shared = samples.find((entry, i) => samples.findIndex(other => other.file === entry.file) !== i);
    if (shared && !window.confirm(`Multiple samples use “${shared.file}”. The CLI will play the same file for them. If they are different recordings, rename and reconnect them first. Export anyway?`)) return;
    const blob = new Blob([bytes], { type: "application/json" });
    const link = document.createElement("a");
    link.download = "samples.json";
    link.href = URL.createObjectURL(blob);
    link.click();
    setTimeout(() => URL.revokeObjectURL(link.href), 1000);
  }, { signal });

  reset();
  renderList();
  return { dispose() { session.abort(); pending?.abort(); } };
}
