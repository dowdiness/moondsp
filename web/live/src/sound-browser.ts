import { syntaxTree } from "@codemirror/language";
import type { EditorView } from "@codemirror/view";
import type { Term, Vocabulary } from "./authoring";
import { dispatchPatternEdit } from "./pattern-edit";
import type { AuditionSound, SoundAuditioner, SoundCategory } from "./sound-audition";
import { applySoundEdit, findSoundTarget, type SoundTarget } from "./sound-edit";
import "./sound-browser.css";

export type SoundBrowserHost = Readonly<{
  tabs: HTMLElement;
  list: HTMLElement;
  error: HTMLElement;
}>;

type FilterTab = "all" | SoundCategory;

type SoundEntry = Readonly<{
  name: string;
  description: string;
  category: SoundCategory;
}>;

const TABS: readonly Readonly<{ id: FilterTab; label: string }>[] = [
  { id: "all", label: "All" },
  { id: "instrument", label: "Instruments" },
  { id: "sample", label: "Samples" },
  { id: "drum", label: "Drums" },
];

function buildEntries(vocab: Vocabulary): readonly SoundEntry[] {
  return [
    { name: vocab.instruments.default.name, description: vocab.instruments.default.description, category: "instrument" },
    ...vocab.instruments.others.map((term: Term): SoundEntry => ({ name: term.name, description: term.description, category: "instrument" })),
    ...vocab.samples.map((term: Term): SoundEntry => ({ name: term.name, description: term.description, category: "sample" })),
    ...vocab.drums.map((term: Term): SoundEntry => ({ name: term.name, description: term.description, category: "drum" })),
  ];
}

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
  let entries: readonly SoundEntry[] = [];
  let defaultInstrument: string | null = null;
  let auditioner: SoundAuditioner | null = null;
  let activeFilter: FilterTab = "all";
  let currentTarget: SoundTarget | null = null;
  let selectedName: string | null = null;
  let previewingName: string | null = null;
  const tabButtons = new Map<FilterTab, HTMLButtonElement>();
  const rowElements: Array<{
    entry: SoundEntry;
    row: HTMLLIElement;
    previewBtn: HTMLButtonElement;
    applyBtn: HTMLButtonElement | null;
  }> = [];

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
        renderListVisibility();
      });
      tabButtons.set(tab.id, btn);
      host.tabs.append(btn);
    }
  }

  function renderListVisibility(): void {
    for (const item of rowElements) {
      item.row.hidden = activeFilter !== "all" && item.entry.category !== activeFilter;
    }
  }

  function updateSelectedState(name: string | null): void {
    selectedName = name;
    for (const item of rowElements) {
      item.row.classList.toggle("is-selected", item.entry.name === selectedName);
    }
  }

  function updatePreviewState(name: string | null): void {
    previewingName = name;
    for (const item of rowElements) {
      const active = item.entry.name === previewingName;
      item.previewBtn.classList.toggle("is-previewing", active);
      item.previewBtn.setAttribute("aria-pressed", String(active));
    }
  }

  function auditionSound(entry: SoundEntry): void {
    updateSelectedState(entry.name);
    if (!auditioner) return;
    setError("");
    updatePreviewState(entry.name);
    const sound: AuditionSound = { name: entry.name, category: entry.category };
    void auditioner.audition(sound, () => {
      if (previewingName === entry.name) updatePreviewState(null);
    }).catch(error => {
      if (previewingName === entry.name) {
        updatePreviewState(null);
        setError(error instanceof Error ? error.message : String(error));
      }
    });
  }

  function stopAudition(): void {
    auditioner?.stop();
    updatePreviewState(null);
    updateSelectedState(null);
  }

  function applySound(entry: SoundEntry): void {
    const target = findSoundTarget(view.state, syntaxTree(view.state));
    if (!target) return;
    setError("");
    dispatchPatternEdit(view, applySoundEdit(target, entry.name));
    refresh();
  }

  function onListKeydown(event: KeyboardEvent): void {
    if (event.key !== "ArrowDown" && event.key !== "ArrowUp" && event.key !== "Home" && event.key !== "End") return;
    const visible = rowElements.filter(item => !item.row.hidden);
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
    auditionSound(target.entry);
  }

  function rebuildRows(): void {
    host.list.replaceChildren();
    rowElements.length = 0;

    for (const entry of entries) {
      const row = document.createElement("li");
      row.className = "sound-row";
      row.dataset.category = entry.category;
      row.dataset.sound = entry.name;

      const previewBtn = document.createElement("button");
      previewBtn.type = "button";
      previewBtn.className = "sound-preview-btn";
      previewBtn.setAttribute("aria-label", `Preview ${entry.name}`);
      previewBtn.setAttribute("aria-pressed", "false");
      previewBtn.title = entry.description;

      const playIcon = document.createElement("span");
      playIcon.className = "sound-play-icon";
      playIcon.setAttribute("aria-hidden", "true");
      playIcon.innerHTML = `<svg viewBox="0 0 16 16"><path d="M4.5 3.2 12.5 8l-8 4.8Z"/></svg>`;

      const nameEl = document.createElement("code");
      nameEl.className = "sound-name";
      nameEl.textContent = entry.name;

      previewBtn.append(playIcon, nameEl);
      previewBtn.addEventListener("click", () => {
        previewBtn.focus({ preventScroll: true });
        auditionSound(entry);
      });

      let applyBtn: HTMLButtonElement | null = null;
      if (entry.category !== "drum") {
        applyBtn = document.createElement("button");
        applyBtn.type = "button";
        applyBtn.className = "sound-apply-btn";
        applyBtn.textContent = "Use";
        applyBtn.setAttribute("aria-label", `Use ${entry.name}`);
        applyBtn.setAttribute("aria-pressed", "false");
        applyBtn.addEventListener("click", () => applySound(entry));
        row.append(previewBtn, applyBtn);
      } else {
        row.append(previewBtn);
      }

      rowElements.push({ entry, row, previewBtn, applyBtn });
      host.list.append(row);
    }

    renderListVisibility();
  }

  function refresh(): void {
    currentTarget = findSoundTarget(view.state, syntaxTree(view.state));
    const activeSound = currentTarget ? (currentTarget.currentSound ?? defaultInstrument) : null;

    for (const item of rowElements) {
      if (!item.applyBtn) continue;
      const isActive = activeSound !== null && item.entry.name === activeSound;
      item.applyBtn.disabled = currentTarget === null;
      item.applyBtn.setAttribute("aria-pressed", String(isActive));
    }
  }

  host.list.addEventListener("keydown", onListKeydown);
  renderTabs();
  refresh();

  return {
    setVocabulary(vocab, nextAuditioner) {
      entries = buildEntries(vocab);
      defaultInstrument = vocab.instruments.default.name;
      auditioner = nextAuditioner;
      rebuildRows();
      refresh();
    },
    refresh,
    stopAudition,
    dispose() {
      host.list.removeEventListener("keydown", onListKeydown);
      stopAudition();
      auditioner?.dispose();
    },
  };
}
