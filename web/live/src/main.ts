// Editor intents feed the Player's debounced source updates.
// Current song and sounding material versions remain owned by the audio engine.

import { Compartment, EditorState, Prec, type StateEffect } from "@codemirror/state";
import { EditorView, keymap, lineNumbers, highlightActiveLine, placeholder } from "@codemirror/view";
import { defaultKeymap, historyKeymap, undo, redo, undoDepth, redoDepth, isolateHistory } from "@codemirror/commands";
import { bracketMatching } from "@codemirror/language";
import { closeBrackets, closeBracketsKeymap, acceptCompletion } from "@codemirror/autocomplete";


import { completion, minilive, miniliveLanguage } from "./lang/minilive";
import { inlineControls } from "./inline-controls";
import { setSignalGraphs, signalPreview } from "./signal-preview";
import type * as PatternControls from "./pattern-controls";
import { loadScore, mountScoreSession } from "./score-session";
import { CM6Adapter } from "./canopy";
import type { Diagnostic } from "./canopy";
import { AudioEngine } from "./audio";
import { ProjectSamples } from "./local-samples";
import { mountRecording } from "./recording";
import type { Vocabulary } from "./authoring";
import type { EditorDraft } from "./editor-draft";
import type { DraftDiagnostic, Player, PlaybackView } from "./playback";
import { mountOutputObservation } from "./output-observation";
import { mountOutputScope } from "./output-scope";
import { mountSignalHorizon } from "./signal-horizon";
import { mountScoreLink } from "./score-link";
import { queryWorkspaceDom } from "./workspace-dom";
import { authoringView, sampleNotice, statusView, type AuthoringPhase } from "./status-view";
import { setText, writeAuthoring, writeStatus } from "./transport-status";
import { engineOptions } from "./engine-options";
import { mountNotice } from "./notice";
import { createScope } from "./scope";
import { playbackHighlights } from "./playback-highlights";
import { sourceHints } from "./source-hints";
import { createSourceElements } from "./source-elements";
import { codeLayout } from "./code-layout";
import { mountPlaybackObservation } from "./playback-observation";
import { playbackChanged } from "./phrase-update-status";
import "./phrase-update-status.css";
import { FIRST_SCORE } from "./examples";
import { mountHelpExamples } from "./help-examples";
import { createSideDrawerGroup } from "./side-drawer";
import { SoundAuditioner } from "./sound-audition";
import { mountSoundBrowser, type SoundBrowserController } from "./sound-browser";
import { parseSoundCatalog } from "./sound-catalog";
import type { SideDrawer } from "./side-drawer";

const INITIAL = loadScore(FIRST_SCORE);

function initialCursor(source: string): number {
  let firstNote: number | undefined;
  miniliveLanguage.parser.parse(source).iterate({ enter(ref) {
    if (firstNote !== undefined || ref.name !== "Chain") return;
    const call = ref.node.getChild("Call");
    const name = call?.getChild("CallName");
    if (!name || !call?.getChild("Args")?.getChild("String")) return;
    if (["note", "chord"].includes(source.slice(name.from, name.to))) firstNote = ref.from;
  } });
  return firstNote ?? Math.max(0, source.indexOf("$:"));
}

// ── DOM ─────────────────────────────────────────────────────

// The only DOM lookup: every shell below receives resolved elements.
const dom = queryWorkspaceDom(document);
// Everything mounted below is owned here and released newest first.
const scope = createScope();
const notice = scope.own(mountNotice(dom.sessionMessage));

// ── Editor ──────────────────────────────────────────────────

const listenerCompartment = new Compartment();
const controlsCompartment = new Compartment();
const patternCompartment = new Compartment();
const completionCompartment = new Compartment();
const contentAttributesCompartment = new Compartment();
/** Score tools: the draft, its player, and the score controls, present together once they load. */
type Tools = Readonly<{
  draft: EditorDraft;
  playback: Player;
  observation: ReturnType<typeof mountPlaybackObservation>;
  controls: typeof PatternControls;
  soundBrowser: SoundBrowserController;
  soundsDrawer: SideDrawer;
  /** Tell the page what the score can name, if that is new. */
  showNames(): void;
}>;
let tools: Tools | null = null;
let editing: EditorDraft | undefined;
let disposed = false;

// The phrase GUI publishes the elements it draws here; highlights and hints read them.
const sources = createSourceElements();
const view = new EditorView({
  parent: dom.editor,
  state: EditorState.create({
    doc: INITIAL,
    selection: { anchor: initialCursor(INITIAL) },
    extensions: [
      lineNumbers(),
      highlightActiveLine(),
      bracketMatching(),
      closeBrackets(),
      inlineControls(),
      signalPreview(),
      patternCompartment.of([]),
      completionCompartment.of(completion(null)),
      playbackHighlights(sources),
      sourceHints(sources),
      codeLayout(),
      controlsCompartment.of([]),
      EditorView.lineWrapping,
      placeholder('s("bd ~ sd ~")'),
      contentAttributesCompartment.of(EditorView.contentAttributes.of({
        "aria-label": "Music code", spellcheck: "false",
      })),
      keymap.of([
        { key: "Mod-Enter", scope: "editor pattern-control", run: () => { dom.transport.start.click(); return true; } },
        { key: "Mod-Shift-Enter", scope: "editor pattern-control", run: () => { dom.transport.restart.click(); return true; } },
      ]),
      minilive(),
      // Tab → accept the highlighted completion when the popup is open.
      // CM6's default completion keymap only binds Enter; most editors
      // (VS Code, Strudel) use Tab as the primary accept key. The
      // `autocompletion()` extension registers its own Tab binding for
      // snippet-field navigation at Prec.highest, so we have to match
      // that precedence to win. When no popup is open `acceptCompletion`
      // returns false and falls through to the snippet keymap below
      // (which advances the active snippet field if any) and then to
      // the default Tab handling.
      Prec.highest(keymap.of([{ key: "Tab", run: acceptCompletion }])),
      keymap.of([...defaultKeymap, ...historyKeymap, ...closeBracketsKeymap]),
      ...CM6Adapter.extensions(),
      listenerCompartment.of([]),
    ],
  }),
});
scope.own({ dispose: () => view.destroy() });

const adapter = new CM6Adapter(view);
const scoreSession = scope.own(mountScoreSession(dom.session, { view, notice }));
const drawers = createSideDrawerGroup();
const helpDrawer = scope.own(drawers.mount(dom.help.drawer, "cheat-collapsed"));
// Starting sounds and examples replace the score and play it from the beginning.
const helpExamples = scope.own(mountHelpExamples(dom.help.examples, source => {
  if (!tools) return;
  if (dom.help.drawer.narrow.matches) helpDrawer.close();
  replaceScore(source);
  restart(tools);
}));

function refreshEditorChrome(): void {
  dom.edit.undo.disabled = undoDepth(view.state) === 0;
  dom.edit.redo.disabled = redoDepth(view.state) === 0;
  const head = view.state.selection.main.head;
  const line = view.state.doc.lineAt(head);
  setText(dom.edit.cursorPosition, `Ln ${line.number}, Col ${head - line.from + 1}`);
  helpExamples.show(view.state.doc.toString());
  if (tools?.soundsDrawer.isOpen()) tools.soundBrowser.refresh();
}

function replaceScore(source: string): void {
  view.dispatch({
    changes: { from: 0, to: view.state.doc.length, insert: source },
    selection: { anchor: initialCursor(source) },
    annotations: isolateHistory.of("full"),
  });
  view.focus();
}

dom.edit.undo.addEventListener("click", () => { undo(view); view.focus(); });
dom.edit.redo.addEventListener("click", () => { redo(view); view.focus(); });
dom.transport.sourceToggle.addEventListener("click", () => {
  const enabled = dom.transport.sourceToggle.getAttribute("aria-pressed") !== "true";
  dom.transport.sourceToggle.setAttribute("aria-pressed", String(enabled));
  if (tools) view.dispatch({ effects: controlsCompartment.reconfigure(tools.controls.patternControlsVisible.of(enabled)) });
});
refreshEditorChrome();


// ── Engine ──────────────────────────────────────────────────

const options = engineOptions(new URLSearchParams(dom.page.location.search));
const samples = new ProjectSamples(options.sampleRate);
const engine = new AudioEngine(samples, "/moonbit_dsp.wasm", options);
scope.own({ dispose: () => engine.shutdown() });
const recording = mountRecording(dom.record, engine, notice);
if (recording) scope.own(recording);


function setLog(message: string, kind: "ok" | "error" | "info" = "info"): void {
  dom.log.textContent = message;
  dom.log.hidden = message.length === 0;
  dom.log.classList.toggle("error", kind === "error");
  dom.log.classList.toggle("ok", kind === "ok");
}


function applyStatus(state: PlaybackView): void {
  const status = statusView(state);
  writeStatus(dom.transport, status);
  signalHorizon.setCycle(state.cyclePosition, status.playing);
}
/** A diagnostic with a place marks it in the code; the log tells every one. */
function editorDiagnostics(diagnostic: DraftDiagnostic | null): Diagnostic[] {
  if (diagnostic === null || !("at" in diagnostic) || diagnostic.at === null) return [];
  // The editor can be one edit ahead of the draft the problem was found in.
  const length = view.state.doc.length;
  const at = Math.min(diagnostic.at, length);
  return [{ from: Math.max(0, at - (at === length ? 1 : 0)), to: Math.max(1, Math.min(length, at + 1)), severity: "error", message: diagnostic.message }];
}
let renderedPlayback: PlaybackView | undefined;

function renderPlayback(state: PlaybackView): void {
  const playing = state.state === "Playing";
  if (playing !== (renderedPlayback?.state === "Playing")) recording?.setPlaying(playing);
  view.dispatch({ effects: playbackChanged.of(state) });
  applyStatus(state);
  tools?.observation.setPlaying(playing);
  if (state.feedback !== renderedPlayback?.feedback) {
    setLog(state.feedback ?? "", state.feedback === null ? "info" : "error");
  }
  if (state.samples !== renderedPlayback?.samples) {
    const notice = sampleNotice(state.samples);
    dom.sampleStatus.textContent = notice?.text ?? "";
    dom.sampleStatus.hidden = notice === null;
    dom.sampleStatus.dataset.tone = notice?.tone ?? "neutral";
  }
  if (state.diagnostic !== renderedPlayback?.diagnostic) {
    adapter.applyPatches([{ type: "SetDiagnostics", diagnostics: editorDiagnostics(state.diagnostic) }]);
  }
  renderedPlayback = state;
}
const output = scope.own(mountOutputObservation(dom.output, engine));
scope.own(mountOutputScope(dom.outputScope, output));
const signalHorizon = scope.own(mountSignalHorizon(dom.horizon, output));
scope.own(mountScoreLink(dom.share, { view, notice }));
if (import.meta.hot) import.meta.hot.dispose(() => {
  disposed = true;
  scope.dispose();
});


view.dispatch({
  effects: listenerCompartment.reconfigure([
    adapter.createUpdateListener(),
    EditorView.updateListener.of(update => {
      if (update.docChanged) scoreSession.changed();
      if (update.docChanged || update.selectionSet) refreshEditorChrome();
      if (!update.docChanged || !editing) return;
      try {
        tools?.playback.editStarted();
        // Preserve each transaction's causality; composing a replace and undo
        // into one text diff would incorrectly revive retired source identities.
        for (const transaction of update.transactions) {
          if (!transaction.docChanged) continue;
          const edits: { from: number; to: number; inserted: string }[] = [];
          transaction.changes.iterChanges((from, to, _newFrom, _newTo, inserted) => {
            edits.push({ from, to, inserted: inserted.toString() });
          }, true);
          editing.edit(edits);
        }
        tools?.observation.edited();
      } catch (error) {
        queueMicrotask(() => tools?.playback.reportDraftFailure(error));
      }
    }),
  ]),
});

let previewProblem: string | undefined;

// Preserve decorations through a syntactically incomplete edit. A valid
// revision whose curves cannot be sampled must clear the previous preview.
function signalGraphEffects(draft: EditorDraft): StateEffect<unknown>[] {
  const state = draft.state();
  if (state.text !== view.state.doc.toString()) return [];
  if (previewProblem) notice.retract(previewProblem);
  previewProblem = undefined;
  if (state.problem?.kind === "mistake") return [];
  if (state.problem !== null) return [setSignalGraphs.of([])];
  const preview = draft.signalGraphs();
  if (!preview.ok) {
    previewProblem = preview.message;
    notice.say(previewProblem);
    return [setSignalGraphs.of([])];
  }
  return [setSignalGraphs.of(preview.graphs)];
}

/** Play the editor's score from the beginning. */
function restart({ playback }: Tools): void {
  void playback.restart().catch(error => playback.report(error));
}

dom.transport.start.addEventListener("click", () => {
  if (!tools) return;
  const { playback } = tools;
  const state = playback.view().state;
  void (state === "Playing" || state === "Starting" ? playback.pause() : playback.play()).catch(error => playback.report(error));
});

dom.transport.restart.addEventListener("click", () => { if (tools) restart(tools); });

dom.transport.restoreScore.addEventListener("click", () => {
  const source = tools?.playback.view().currentSource ?? null;
  if (source !== null) replaceScore(source);
});

// Keep editing and saving independent of the compiler's network/evaluation time.
let authoringPhase: AuthoringPhase = "starting";
function setAuthoring(phase: AuthoringPhase): void {
  authoringPhase = phase;
  const authoring = authoringView(phase);
  writeAuthoring(dom.transport, authoring);
  helpExamples.setDisabled(authoring.restart.disabled);
  // The editor names the readiness notice while it is shown.
  view.dispatch({
    effects: contentAttributesCompartment.reconfigure(EditorView.contentAttributes.of({
      "aria-label": "Music code", spellcheck: "false",
      ...(authoring.readiness !== null ? { "aria-describedby": "score-readiness" } : {}),
    })),
  });
}
setAuthoring("starting");

// Short startup should not flash loading labels; editing remains available.
const readinessNoticeTimer = window.setTimeout(() => {
  if (authoringPhase === "starting") setAuthoring("loading");
}, 500);
scope.own({ dispose: () => clearTimeout(readinessNoticeTimer) });

async function loadScoreTools(): Promise<void> {
  const toolsScope = createScope();
  try {
    const [{ EditorDraft }, player, controls, { mountLocalPicker }] = await Promise.all([
      import("./editor-draft"),
      import("./playback"),
      import("./pattern-controls"),
      import("./local-picker"),
    ]);
    if (disposed) return;
    // No await between reading the document and installing its edit listener.
    const draft = toolsScope.own(new EditorDraft(view.state.doc.toString(), () => {
      if (!tools) return;
      tools.playback.editDraft();
      tools.observation.edited();
      tools.showNames();
      const effects = signalGraphEffects(tools.draft);
      if (effects.length) view.dispatch({ effects });
    }, error => tools?.playback.reportDraftFailure(error)));
    editing = draft;
    const startup = new AbortController();
    scope.own({ dispose: () => startup.abort() });
    await draft.whenCurrent(startup.signal);
    startup.signal.throwIfAborted();
    const playback = new player.Player(engine, { draft }, renderPlayback);
    toolsScope.own({ dispose: () => { void playback.close(); } });
    const observation = toolsScope.own(mountPlaybackObservation(view, draft, engine, dom.page.document, error => {
      setLog(`Playback highlighting: ${error instanceof Error ? error.message : String(error)}`, "error");
    }));
    const patternControls = controls.patternControls(sources);
    let shown = draft.vocabulary();
    const nameEffects = (vocabulary: Vocabulary) => [
      patternCompartment.reconfigure([patternControls, controls.phraseNames.of(draft.catalog)]),
      completionCompartment.reconfigure(completion({ vocabulary, methodsAfter: receiver => draft.methodsAfter(receiver) })),
      ...signalGraphEffects(draft),
    ];
    const soundBrowser = toolsScope.own(mountSoundBrowser(
      dom.sounds.browser,
      view,
      parseSoundCatalog(shown),
      new SoundAuditioner("/moonbit_dsp.wasm", name => samples.recording(name), () => draft.state().sounds),
    ));
    const showNames = () => {
      const vocabulary = draft.vocabulary();
      if (vocabulary === shown) return;
      shown = vocabulary;
      soundBrowser.setCatalog(parseSoundCatalog(vocabulary));
      view.dispatch({ effects: nameEffects(vocabulary) });
    };
    toolsScope.own(mountLocalPicker(samples, draft, () => {
      observation.edited();
      playback.editStarted();
      showNames();
    }));
    const soundsDrawer = toolsScope.own(drawers.mount(dom.sounds.drawer, "sounds-collapsed", {
      onOpen: () => soundBrowser.refresh(),
      onClose: () => soundBrowser.stopAudition(),
    }));
    view.dispatch({
      // Adding notation must not move the user's selection to a startup phrase.
      effects: [
        view.scrollSnapshot(),
        ...nameEffects(shown),
        controlsCompartment.reconfigure(controls.patternControlsVisible.of(dom.transport.sourceToggle.getAttribute("aria-pressed") === "true")),
      ],
    });
    scope.own(toolsScope);
    dom.sounds.drawer.toggle.disabled = false;
    tools = { draft, playback, observation, controls, soundBrowser, soundsDrawer, showNames };
    setAuthoring("ready");
    refreshEditorChrome();
  } catch (error) {
    editing = undefined;
    toolsScope.dispose();
    if (disposed) return;
    tools = null;
    setAuthoring("failed");
    setLog(`Could not load score tools. Reload to try again. ${error instanceof Error ? error.message : String(error)}`, "error");
    refreshEditorChrome();
  }
}

// A task after the first animation frame lets the basic editor paint first.
let startupTimer: number | undefined;
const startupFrame = requestAnimationFrame(() => {
  startupTimer = window.setTimeout(() => { void loadScoreTools(); }, 0);
});
scope.own({ dispose: () => { cancelAnimationFrame(startupFrame); clearTimeout(startupTimer); } });

// End-to-end builds (`npm run build:e2e`) expose the engine so tests can drive
// its lifecycle and inject faults the page cannot cause. Production
// builds drop this branch.
declare global {
  interface Window {
    __moondspEngine?: AudioEngine;
  }
}
if (import.meta.env.MODE === "e2e") {
  window.__moondspEngine = engine;
}

// eslint-disable-next-line no-console
console.info("[moondsp/live] basic editor ready — loading score tools");
