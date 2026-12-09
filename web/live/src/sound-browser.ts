import type { EditorView } from "@codemirror/view";
import type { Term, Vocabulary } from "./authoring";
import { miniliveLanguage } from "./lang/minilive";
import { dispatchPatternEdit } from "./pattern-edit";
import type { AuditionSound, SoundAuditioner, SoundCategory } from "./sound-audition";
import { applySoundEdit, findSoundTarget, type SoundTarget } from "./sound-edit";
import "./sound-browser.css";

export type SoundBrowserHost = Readonly<{
  workspace: HTMLElement;
  dialog: HTMLDialogElement;
  toggle: HTMLButtonElement;
  close: HTMLButtonElement;
  narrow: MediaQueryList;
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
  const entries: SoundEntry[] = [
    { name: vocab.instruments.default.name, description: vocab.instruments.default.description, category: "instrument", isDefault: true },
    ...vocab.instruments.others.map((term: Term): SoundEntry => ({ name: term.name, description: term.description, category: "instrument" })),
    ...vocab.samples.map((term: Term): SoundEntry => ({ name: term.name, description: term.description, category: "sample" })),
    ...vocab.drums.map((term: Term): SoundEntry => ({ name: term.name, description: term.description, category: "drum" })),
  ];
  return entries;
}

export type SoundBrowserController = Readonly<{
  setVocabulary(vocab: Vocabulary, auditioner: SoundAuditioner): void;
  refresh(): void;
  setOpen(open: boolean, restoreFocus?: boolean): void;
  isOpen(): boolean;
  dispose(): void;
}>;

export function mountSoundBrowser(
  host: SoundBrowserHost,
  view: EditorView,
  onOpen?: () => void,
): SoundBrowserController {
  let entries: readonly SoundEntry[] = [];
  let auditioner: SoundAuditioner | null = null;
  let activeFilter: FilterTab = "all";
  let currentTarget: SoundTarget | null = null;
  let previewingName: string | null = null;
  let previewTimer: number | undefined;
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

  function setOpen(open: boolean, restoreFocus = true): void {
    if (open) onOpen?.();
    host.workspace.classList.toggle("sounds-collapsed", !open);
    host.dialog.inert = !open;
    host.toggle.setAttribute("aria-expanded", String(open));
    if (open && !host.dialog.open) {
      if (host.narrow.matches) host.dialog.showModal();
      else host.dialog.show();
      refresh();
    } else if (!open && host.dialog.open) {
      auditioner?.stop();
      host.dialog.close();
      if (restoreFocus) host.toggle.focus();
    }
  }

  function isOpen(): boolean {
    return host.dialog.open;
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
    if (previewTimer !== undefined) window.clearTimeout(previewTimer);
    const sound: AuditionSound = { name: entry.name, category: entry.category };
    void auditioner.audition(sound).then(() => {
      previewTimer = window.setTimeout(() => {
        if (previewingName === entry.name) updatePreviewState(null);
      }, 900);
    }, error => {
      updatePreviewState(null);
      setError(error instanceof Error ? error.message : String(error));
    });
  }

  function applySound(entry: SoundEntry): void {
    const target = findSoundTarget(view.state, miniliveLanguage.parser.parse(view.state.doc.toString()));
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
    currentTarget = findSoundTarget(view.state, miniliveLanguage.parser.parse(view.state.doc.toString()));
    if (currentTarget) {
      const activeSound = currentTarget.currentSound ?? "triangle";
      host.targetStatus.textContent = `Target: ${currentTarget.label} · current sound: ${activeSound}`;
      host.targetStatus.dataset.hasTarget = "true";
    } else {
      host.targetStatus.textContent = "Place the cursor in a note() or chord() phrase to apply .s(\"…\").";
      host.targetStatus.dataset.hasTarget = "false";
    }

    const activeSound = currentTarget ? (currentTarget.currentSound ?? "triangle") : null;
    for (const item of rowElements) {
      if (!item.applyBtn) continue;
      const isActive = activeSound !== null && item.entry.name === activeSound;
      item.applyBtn.disabled = currentTarget === null;
      item.applyBtn.setAttribute("aria-pressed", String(isActive));
      item.applyBtn.textContent = isActive ? "Active" : "Use";
      item.row.classList.toggle("is-active", isActive);
    }
  }

  const onToggleClick = () => setOpen(!host.dialog.open);
  const onCloseClick = () => setOpen(false);
  const onCancel = (event: Event) => { event.preventDefault(); setOpen(false); };
  const onKeydown = (event: KeyboardEvent) => {
    if (event.key === "Escape") { event.preventDefault(); setOpen(false); }
  };
  const onNarrowChange = () => {
    if (!host.dialog.open) return;
    host.dialog.close();
    setOpen(true);
  };

  host.toggle.addEventListener("click", onToggleClick);
  host.close.addEventListener("click", onCloseClick);
  host.dialog.addEventListener("cancel", onCancel);
  host.dialog.addEventListener("keydown", onKeydown);
  host.narrow.addEventListener("change", onNarrowChange);

  renderTabs();
  refresh();

  return {
    setVocabulary(vocab, nextAuditioner) {
      entries = buildEntries(vocab);
      auditioner = nextAuditioner;
      rebuildRows();
      refresh();
    },
    refresh,
    setOpen,
    isOpen,
    dispose() {
      if (previewTimer !== undefined) window.clearTimeout(previewTimer);
      auditioner?.dispose();
      host.toggle.removeEventListener("click", onToggleClick);
      host.close.removeEventListener("click", onCloseClick);
      host.dialog.removeEventListener("cancel", onCancel);
      host.dialog.removeEventListener("keydown", onKeydown);
      host.narrow.removeEventListener("change", onNarrowChange);
    },
  };
}
