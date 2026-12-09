import { syntaxTree } from "@codemirror/language";
import type { EditorView } from "@codemirror/view";
import type { Vocabulary } from "./authoring";
import { dispatchPatternEdit } from "./pattern-edit";
import type { SoundAuditioner } from "./sound-audition";
import { parseSoundCatalog, type CatalogSound, type SoundCatalog, type SoundCategory } from "./sound-catalog";
import { applySoundEdit, findSoundTarget, targetSoundName } from "./sound-edit";
import "./sound-browser.css";

export type SoundBrowserHost = Readonly<{
  tabs: HTMLElement;
  list: HTMLElement;
  error: HTMLElement;
}>;

type FilterTab = "all" | SoundCategory;

type SoundRow =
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
  catalog: SoundCatalog;
  auditioner: SoundAuditioner;
  rows: readonly SoundRow[];
  selectedName: string | null;
  previewingName: string | null;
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
  let activeFilter: FilterTab = "all";
  let session: LoadedSession | null = null;
  const tabButtons = new Map<FilterTab, HTMLButtonElement>();

  function setError(message: string): void {
    host.error.textContent = message;
    host.error.hidden = message.length === 0;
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
      btn.setAttribute("aria-selected", String(tab.id === activeFilter));
      btn.addEventListener("click", () => {
        activeFilter = tab.id;
        for (const [id, button] of tabButtons) {
          button.setAttribute("aria-selected", String(id === activeFilter));
        }
        if (session) renderListVisibility(session.rows);
      });
      tabButtons.set(tab.id, btn);
      host.tabs.append(btn);
    }
  }

  function renderListVisibility(rows: readonly SoundRow[]): void {
    for (const item of rows) {
      item.row.hidden = activeFilter !== "all" && item.sound.category !== activeFilter;
    }
  }

  function updateSelectedState(active: LoadedSession, name: string | null): void {
    active.selectedName = name;
    for (const item of active.rows) {
      item.row.classList.toggle("is-selected", item.sound.name === name);
    }
  }

  function updatePreviewState(active: LoadedSession, name: string | null): void {
    active.previewingName = name;
    for (const item of active.rows) {
      const playing = item.sound.name === name;
      item.previewBtn.classList.toggle("is-previewing", playing);
      item.previewBtn.setAttribute("aria-pressed", String(playing));
    }
  }

  function auditionSound(active: LoadedSession, sound: CatalogSound): void {
    updateSelectedState(active, sound.name);
    setError("");
    updatePreviewState(active, sound.name);
    void active.auditioner.audition(sound.audition, () => {
      if (active.previewingName === sound.name) updatePreviewState(active, null);
    }).catch(error => {
      if (active.previewingName === sound.name) {
        updatePreviewState(active, null);
        setError(error instanceof Error ? error.message : String(error));
      }
    });
  }

  function applyTargetState(active: LoadedSession): void {
    const target = findSoundTarget(view.state, syntaxTree(view.state));
    const activeSound = target ? targetSoundName(target, active.catalog.defaultInstrument) : null;

    for (const item of active.rows) {
      if (item.kind !== "applicable") continue;
      if (target) {
        const isApplied = item.sound.name === activeSound;
        item.applyBtn.disabled = false;
        item.applyBtn.setAttribute("aria-pressed", String(isApplied));
        item.applyBtn.onclick = () => {
          setError("");
          dispatchPatternEdit(view, applySoundEdit(target, item.sound.name));
          applyTargetState(active);
        };
      } else {
        item.applyBtn.disabled = true;
        item.applyBtn.setAttribute("aria-pressed", "false");
        item.applyBtn.onclick = null;
      }
    }
  }

  function buildRow(active: LoadedSession, sound: CatalogSound): SoundRow {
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
      auditionSound(active, sound);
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
    if (event.key !== "ArrowDown" && event.key !== "ArrowUp" && event.key !== "Home" && event.key !== "End") return;
    const visible = session.rows.filter(item => !item.row.hidden);
    if (visible.length === 0) return;

    const currentRow = (event.target as Element | null)?.closest(".sound-row");
    const index = currentRow ? visible.findIndex(item => item.row === currentRow) : -1;
    let nextIndex: number;
    if (event.key === "Home") nextIndex = 0;
    else if (event.key === "End") nextIndex = visible.length - 1;
    else if (event.key === "ArrowDown") nextIndex = index < 0 ? 0 : Math.min(visible.length - 1, index + 1);
    else nextIndex = index < 0 ? visible.length - 1 : Math.max(0, index - 1);

    event.preventDefault();
    const target = visible[nextIndex];
    target.previewBtn.focus();
    auditionSound(session, target.sound);
  }

  host.list.addEventListener("keydown", onListKeydown);
  renderTabs();

  return {
    setVocabulary(vocab, auditioner) {
      session?.auditioner.dispose();
      const catalog = parseSoundCatalog(vocab);
      const rows: SoundRow[] = [];
      const active: LoadedSession = {
        catalog,
        auditioner,
        rows,
        selectedName: null,
        previewingName: null,
      };
      host.list.replaceChildren();
      for (const sound of catalog.sounds) {
        const item = buildRow(active, sound);
        rows.push(item);
        host.list.append(item.row);
      }
      session = active;
      renderListVisibility(rows);
      applyTargetState(active);
    },
    refresh() {
      if (session) applyTargetState(session);
    },
    stopAudition() {
      if (!session) return;
      session.auditioner.stop();
      updatePreviewState(session, null);
      updateSelectedState(session, null);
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
