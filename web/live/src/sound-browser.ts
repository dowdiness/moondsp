import { syntaxTree } from "@codemirror/language";
import type { EditorView } from "@codemirror/view";
import type { Term, Vocabulary } from "./authoring";
import { dispatchPatternEdit } from "./pattern-edit";
import type { AuditionSound, SoundAuditioner, SoundCategory } from "./sound-audition";
import { applySoundEdit, findSoundTarget, type SoundTarget } from "./sound-edit";
import "./sound-browser.css";

export type SoundBrowserHost = Readonly<{
  targetStatus: HTMLElement;
  tabs: HTMLElement;
  list: HTMLElement;
  error: HTMLElement;
}>;

type FilterTab = "all" | SoundCategory;

type SoundEntry = Readonly<{
  name: string;
  description: string;
  category: SoundCategory;
  isDefault?: boolean;
}>;

const TABS: readonly Readonly<{ id: FilterTab; label: string }>[] = [
  { id: "all", label: "All" },
  { id: "instrument", label: "Instruments" },
  { id: "sample", label: "Samples" },
  { id: "drum", label: "Drums" },
];

const CATEGORY_LABELS: Record<SoundCategory, string> = {
  instrument: "Voice",
  sample: "Sample",
  drum: "Drum",
};

function buildEntries(vocab: Vocabulary): readonly SoundEntry[] {
  return [
    { name: vocab.instruments.default.name, description: vocab.instruments.default.description, category: "instrument", isDefault: true },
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

  function updatePreviewState(name: string | null): void {
    previewingName = name;
    for (const item of rowElements) {
      const active = item.entry.name === previewingName;
      item.previewBtn.classList.toggle("is-previewing", active);
      item.previewBtn.setAttribute("aria-pressed", String(active));
    }
  }

  function auditionSound(entry: SoundEntry): void {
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
  }

  function applySound(entry: SoundEntry): void {
    const target = findSoundTarget(view.state, syntaxTree(view.state));
    if (!target) return;
    setError("");
    dispatchPatternEdit(view, applySoundEdit(target, entry.name));
    refresh();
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
      previewBtn.title = `Hear ${entry.name}`;
      previewBtn.innerHTML = `<svg viewBox="0 0 16 16" aria-hidden="true"><path d="M4.5 3.2 12.5 8l-8 4.8Z"/></svg>`;
      previewBtn.addEventListener("click", () => auditionSound(entry));

      const info = document.createElement("div");
      info.className = "sound-info";
      const heading = document.createElement("div");
      heading.className = "sound-heading";
      const nameEl = document.createElement("code");
      nameEl.className = "sound-name";
      nameEl.textContent = entry.name;
      const badge = document.createElement("span");
      badge.className = "sound-badge";
      badge.textContent = entry.isDefault ? `${CATEGORY_LABELS[entry.category]} · default` : CATEGORY_LABELS[entry.category];
      heading.append(nameEl, badge);

      const desc = document.createElement("p");
      desc.className = "sound-desc";
      desc.textContent = entry.description;
      info.append(heading, desc);

      let applyBtn: HTMLButtonElement | null = null;
      if (entry.category !== "drum") {
        applyBtn = document.createElement("button");
        applyBtn.type = "button";
        applyBtn.className = "sound-apply-btn";
        applyBtn.textContent = "Use";
        applyBtn.setAttribute("aria-label", `Use ${entry.name}`);
        applyBtn.setAttribute("aria-pressed", "false");
        applyBtn.addEventListener("click", () => applySound(entry));
        row.append(previewBtn, info, applyBtn);
      } else {
        const hint = document.createElement("span");
        hint.className = "sound-drum-hint";
        hint.textContent = `s("${entry.name}")`;
        row.append(previewBtn, info, hint);
      }

      rowElements.push({ entry, row, previewBtn, applyBtn });
      host.list.append(row);
    }

    renderListVisibility();
  }

  function refresh(): void {
    currentTarget = findSoundTarget(view.state, syntaxTree(view.state));
    const activeSound = currentTarget ? (currentTarget.currentSound ?? defaultInstrument) : null;
    if (currentTarget) {
      host.targetStatus.textContent = activeSound
        ? `Target: ${currentTarget.label} · current sound: ${activeSound}`
        : `Target: ${currentTarget.label}`;
      host.targetStatus.dataset.hasTarget = "true";
    } else {
      host.targetStatus.textContent = 'Place the cursor in a note() or chord() phrase to apply .s("…").';
      host.targetStatus.dataset.hasTarget = "false";
    }

    for (const item of rowElements) {
      if (!item.applyBtn) continue;
      const isActive = activeSound !== null && item.entry.name === activeSound;
      item.applyBtn.disabled = currentTarget === null;
      item.applyBtn.setAttribute("aria-pressed", String(isActive));
      item.applyBtn.textContent = isActive ? "Active" : "Use";
      item.row.classList.toggle("is-active", isActive);
    }
  }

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
      stopAudition();
      auditioner?.dispose();
    },
  };
}
