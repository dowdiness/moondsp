import { syntaxTree } from "@codemirror/language";
import type { EditorView } from "@codemirror/view";
import { RECORDED_SAMPLES } from "../../sample-bank.js";
import type { Vocabulary } from "./authoring";
import { dispatchPatternEdit } from "./pattern-edit";
import type { SoundAuditioner } from "./sound-audition";
import { parseSoundCatalog, type CatalogSound } from "./sound-catalog";
import { applySoundEdit, findSoundTarget } from "./sound-edit";
import {
  beginAudition,
  clearAudition,
  createBrowserModel,
  endAudition,
  navigateSound,
  parseNavigationKey,
  projectSoundRows,
  selectFilter,
  setTarget,
  type FilterTab,
  type SoundBrowserModel,
} from "./sound-browser-model";
import "./sound-browser.css";

export type SoundBrowserHost = Readonly<{
  tabs: HTMLElement;
  list: HTMLElement;
  error: HTMLElement;
}>;

type SoundRowDom =
  | Readonly<{
      kind: "applicable";
      sound: Extract<CatalogSound, { kind: "applicable" }>;
      row: HTMLLIElement;
      previewBtn: HTMLButtonElement;
      applyBtn: HTMLButtonElement;
    }>
  | Readonly<{
      kind: "preview-only";
      sound: Extract<CatalogSound, { kind: "preview-only" }>;
      row: HTMLLIElement;
      previewBtn: HTMLButtonElement;
    }>;

type LoadedSession = {
  model: SoundBrowserModel;
  auditioner: SoundAuditioner;
  rows: ReadonlyMap<string, SoundRowDom>;
};

const TABS: readonly Readonly<{ id: FilterTab; label: string }>[] = [
  { id: "all", label: "All" },
  { id: "instrument", label: "Instruments" },
  { id: "sample", label: "Samples" },
  { id: "drum", label: "Drums" },
];

export type SoundBrowserController = Readonly<{
  setVocabulary(vocab: Vocabulary, auditioner: SoundAuditioner): void;
  refresh(): void;
  stopAudition(): void;
  dispose(): void;
}>;

export function mountSoundBrowser(
  host: SoundBrowserHost,
  view: EditorView,
): SoundBrowserController {
  let pendingFilter: FilterTab = "all";
  let session: LoadedSession | null = null;
  const tabButtons = new Map<FilterTab, HTMLButtonElement>();

  function setError(message: string): void {
    host.error.textContent = message;
    host.error.hidden = message.length === 0;
  }

  function render(active: LoadedSession): void {
    const target = active.model.target;
    for (const rowView of projectSoundRows(active.model)) {
      const dom = active.rows.get(rowView.sound.name);
      if (!dom) continue;
      dom.row.hidden = !rowView.visible;
      dom.row.classList.toggle("is-selected", rowView.selected);
      dom.previewBtn.classList.toggle("is-previewing", rowView.previewing);
      dom.previewBtn.setAttribute("aria-pressed", String(rowView.previewing));

      if (dom.kind === "applicable") {
        if (target) {
          dom.applyBtn.disabled = false;
          dom.applyBtn.setAttribute("aria-pressed", String(rowView.applied));
          dom.applyBtn.onclick = () => {
            setError("");
            dispatchPatternEdit(view, applySoundEdit(target, dom.sound.name));
            active.model = setTarget(active.model, findSoundTarget(view.state, syntaxTree(view.state)));
            render(active);
          };
        } else {
          dom.applyBtn.disabled = true;
          dom.applyBtn.setAttribute("aria-pressed", "false");
          dom.applyBtn.onclick = null;
        }
      }
    }
  }

  function runAudition(active: LoadedSession, sound: CatalogSound): void {
    setError("");
    active.model = beginAudition(active.model, sound.name);
    render(active);
    void active.auditioner.audition(sound.audition, () => {
      active.model = endAudition(active.model, sound.name);
      render(active);
    }).catch(error => {
      if (active.model.previewingName === sound.name) {
        active.model = endAudition(active.model, sound.name);
        render(active);
        setError(error instanceof Error ? error.message : String(error));
      }
    });
  }

  function renderTabs(): void {
    host.tabs.replaceChildren();
    tabButtons.clear();
    for (const tab of TABS) {
      const btn = document.createElement("button");
      btn.type = "button";
      btn.setAttribute("role", "tab");
      btn.className = "sound-tab";
      btn.textContent = tab.label;
      btn.setAttribute("aria-selected", String(tab.id === pendingFilter));
      btn.addEventListener("click", () => {
        pendingFilter = tab.id;
        for (const [id, button] of tabButtons) {
          button.setAttribute("aria-selected", String(id === tab.id));
        }
        if (session) {
          session.model = selectFilter(session.model, tab.id);
          render(session);
        }
      });
      tabButtons.set(tab.id, btn);
      host.tabs.append(btn);
    }
  }

  function buildRowDom(active: LoadedSession, sound: CatalogSound): SoundRowDom {
    const row = document.createElement("li");
    row.className = "sound-row";
    row.dataset.category = sound.category;
    row.dataset.sound = sound.name;

    const previewBtn = document.createElement("button");
    previewBtn.type = "button";
    previewBtn.className = "sound-preview-btn";
    previewBtn.setAttribute("aria-label", `Preview ${sound.name}`);
    previewBtn.setAttribute("aria-pressed", "false");
    previewBtn.title = sound.description;

    const playIcon = document.createElement("span");
    playIcon.className = "sound-play-icon";
    playIcon.setAttribute("aria-hidden", "true");
    playIcon.innerHTML = `<svg viewBox="0 0 16 16"><path d="M4.5 3.2 12.5 8l-8 4.8Z"/></svg>`;

    const nameEl = document.createElement("code");
    nameEl.className = "sound-name";
    nameEl.textContent = sound.name;

    previewBtn.append(playIcon, nameEl);
    previewBtn.addEventListener("click", () => {
      previewBtn.focus({ preventScroll: true });
      runAudition(active, sound);
    });

    if (sound.kind === "applicable") {
      const applyBtn = document.createElement("button");
      applyBtn.type = "button";
      applyBtn.className = "sound-apply-btn";
      applyBtn.textContent = "Use";
      applyBtn.setAttribute("aria-label", `Use ${sound.name}`);
      applyBtn.setAttribute("aria-pressed", "false");
      row.append(previewBtn, applyBtn);
      return { kind: "applicable", sound, row, previewBtn, applyBtn };
    }

    row.append(previewBtn);
    return { kind: "preview-only", sound, row, previewBtn };
  }

  function onListKeydown(event: KeyboardEvent): void {
    if (!session) return;
    const key = parseNavigationKey(event.key);
    if (!key) return;
    const focusedRow = (event.target as Element | null)?.closest(".sound-row");
    const focusedName = focusedRow instanceof HTMLElement ? (focusedRow.dataset.sound ?? null) : null;
    const step = navigateSound(session.model, key, focusedName);
    if (!step) return;

    event.preventDefault();
    session.rows.get(step.sound.name)?.previewBtn.focus();
    runAudition(session, step.sound);
  }

  host.list.addEventListener("keydown", onListKeydown);
  renderTabs();

  return {
    setVocabulary(vocab, auditioner) {
      session?.auditioner.dispose();
      const catalog = parseSoundCatalog(vocab, RECORDED_SAMPLES);
      const target = findSoundTarget(view.state, syntaxTree(view.state));
      const rows = new Map<string, SoundRowDom>();
      const active: LoadedSession = {
        model: createBrowserModel(catalog, target, pendingFilter),
        auditioner,
        rows,
      };
      host.list.replaceChildren();
      for (const sound of catalog.sounds) {
        const dom = buildRowDom(active, sound);
        rows.set(sound.name, dom);
        host.list.append(dom.row);
      }
      session = active;
      render(active);
    },
    refresh() {
      if (!session) return;
      session.model = setTarget(session.model, findSoundTarget(view.state, syntaxTree(view.state)));
      render(session);
    },
    stopAudition() {
      if (!session) return;
      session.auditioner.stop();
      session.model = clearAudition(session.model);
      render(session);
    },
    dispose() {
      host.list.removeEventListener("keydown", onListKeydown);
      if (!session) return;
      session.auditioner.stop();
      session.auditioner.dispose();
      session = null;
    },
  };
}
