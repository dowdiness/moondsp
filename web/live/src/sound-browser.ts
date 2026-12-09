import { syntaxTree } from "@codemirror/language";
import type { EditorView } from "@codemirror/view";
import { dispatchPatternEdit } from "./pattern-edit";
import type { SoundAuditioner } from "./sound-audition";
import type { CatalogSound, SoundCatalog } from "./sound-catalog";
import { applySoundEdit, findSoundTarget } from "./sound-edit";
import {
  beginAudition,
  clearAudition,
  createBrowserModel,
  endAudition,
  nextNavigationSound,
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

const TABS: readonly Readonly<{ id: FilterTab; label: string }>[] = [
  { id: "all", label: "All" },
  { id: "instrument", label: "Instruments" },
  { id: "sample", label: "Samples" },
  { id: "drum", label: "Drums" },
];

export type SoundBrowserController = Readonly<{
  refresh(): void;
  stopAudition(): void;
  dispose(): void;
}>;

/**
 * Imperative shell for the sound browser. Constructed only once `catalog` and
 * `auditioner` are ready, so no uninitialized state exists.
 */
export function mountSoundBrowser(
  host: SoundBrowserHost,
  view: EditorView,
  catalog: SoundCatalog,
  auditioner: SoundAuditioner,
): SoundBrowserController {
  let model: SoundBrowserModel = createBrowserModel(
    catalog,
    findSoundTarget(view.state, syntaxTree(view.state)),
  );
  const tabButtons = new Map<FilterTab, HTMLButtonElement>();
  const rows = new Map<string, SoundRowDom>();

  function setError(message: string): void {
    host.error.textContent = message;
    host.error.hidden = message.length === 0;
  }

  function render(): void {
    const target = model.target;
    for (const rowView of projectSoundRows(model)) {
      const dom = rows.get(rowView.sound.name);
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
            model = setTarget(model, findSoundTarget(view.state, syntaxTree(view.state)));
            render();
          };
        } else {
          dom.applyBtn.disabled = true;
          dom.applyBtn.setAttribute("aria-pressed", "false");
          dom.applyBtn.onclick = null;
        }
      }
    }
  }

  function runAudition(sound: CatalogSound): void {
    setError("");
    model = beginAudition(model, sound.name);
    render();
    void auditioner.audition(sound.audition, () => {
      model = endAudition(model, sound.name);
      render();
    }).catch(error => {
      if (model.previewingName === sound.name) {
        model = endAudition(model, sound.name);
        render();
        setError(error instanceof Error ? error.message : String(error));
      }
    });
  }

  function buildTabs(): void {
    host.tabs.replaceChildren();
    tabButtons.clear();
    for (const tab of TABS) {
      const btn = document.createElement("button");
      btn.type = "button";
      btn.setAttribute("role", "tab");
      btn.className = "sound-tab";
      btn.textContent = tab.label;
      btn.setAttribute("aria-selected", String(tab.id === model.filter));
      btn.addEventListener("click", () => {
        model = selectFilter(model, tab.id);
        for (const [id, button] of tabButtons) {
          button.setAttribute("aria-selected", String(id === model.filter));
        }
        render();
      });
      tabButtons.set(tab.id, btn);
      host.tabs.append(btn);
    }
  }

  function buildRowDom(sound: CatalogSound): SoundRowDom {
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
      runAudition(sound);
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
    const key = parseNavigationKey(event.key);
    if (!key) return;
    const focusedRow = (event.target as Element | null)?.closest(".sound-row");
    const focusedName = focusedRow instanceof HTMLElement ? (focusedRow.dataset.sound ?? null) : null;
    const sound = nextNavigationSound(model, key, focusedName);
    if (!sound) return;

    event.preventDefault();
    rows.get(sound.name)?.previewBtn.focus();
    runAudition(sound);
  }

  host.list.replaceChildren();
  for (const sound of catalog.sounds) {
    const dom = buildRowDom(sound);
    rows.set(sound.name, dom);
    host.list.append(dom.row);
  }
  host.list.addEventListener("keydown", onListKeydown);
  buildTabs();
  render();

  return {
    refresh() {
      model = setTarget(model, findSoundTarget(view.state, syntaxTree(view.state)));
      render();
    },
    stopAudition() {
      auditioner.stop();
      model = clearAudition(model);
      render();
    },
    dispose() {
      host.list.removeEventListener("keydown", onListKeydown);
      auditioner.stop();
      auditioner.dispose();
    },
  };
}
