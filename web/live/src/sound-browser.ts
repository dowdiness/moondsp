import { syntaxTree } from "@codemirror/language";
import type { EditorView } from "@codemirror/view";
import { dispatchPatternEdit } from "./pattern-edit";
import type { SoundAuditioner } from "./sound-audition";
import type { CatalogSound, SoundCatalog } from "./sound-catalog";
import { applySoundEdit, findSoundTarget } from "./sound-edit";
import {
  beginAudition,
  clearAudition,
  clearError,
  createBrowserModel,
  endAudition,
  failAudition,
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
  setCatalog(next: SoundCatalog): void;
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

  function runAudition(sound: CatalogSound): void {
    model = beginAudition(model, sound);
    render();
    void auditioner.audition(sound.audition, () => {
      model = endAudition(model, sound);
      render();
    }).catch(error => {
      model = failAudition(model, sound, error instanceof Error ? error.message : String(error));
      render();
    });
  }

  function buildRowDom(sound: CatalogSound): SoundRowDom {
    const row = document.createElement("li");
    row.className = "sound-row";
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
      applyBtn.addEventListener("click", () => {
        if (!model.target) return;
        dispatchPatternEdit(view, applySoundEdit(model.target, sound.name));
        model = clearError(setTarget(model, findSoundTarget(view.state, syntaxTree(view.state))));
        render();
      });
      row.append(previewBtn, applyBtn);
      return { kind: "applicable", sound, row, previewBtn, applyBtn };
    }

    row.append(previewBtn);
    return { kind: "preview-only", sound, row, previewBtn };
  }

  let rows: readonly SoundRowDom[] = catalog.sounds.map(buildRowDom);
  host.list.replaceChildren(...rows.map(dom => dom.row));

  const tabs = TABS.map(tab => {
    const button = document.createElement("button");
    button.type = "button";
    button.setAttribute("role", "tab");
    button.className = "sound-tab";
    button.textContent = tab.label;
    button.addEventListener("click", () => {
      model = selectFilter(model, tab.id);
      render();
    });
    return { id: tab.id, button };
  });
  host.tabs.replaceChildren(...tabs.map(tab => tab.button));

  function render(): void {
    for (const tab of tabs) {
      tab.button.setAttribute("aria-selected", String(tab.id === model.filter));
    }
    host.error.textContent = model.error ?? "";
    host.error.hidden = model.error === null;

    const hasTarget = model.target !== null;
    const rowViews = projectSoundRows(model);
    for (let i = 0; i < rows.length; i++) {
      const dom = rows[i];
      const rowView = rowViews[i];
      dom.row.hidden = !rowView.visible;
      dom.row.classList.toggle("is-selected", rowView.selected);
      dom.previewBtn.classList.toggle("is-previewing", rowView.previewing);
      dom.previewBtn.setAttribute("aria-pressed", String(rowView.previewing));

      if (dom.kind === "applicable") {
        dom.applyBtn.disabled = !hasTarget;
        dom.applyBtn.setAttribute("aria-pressed", String(hasTarget && rowView.applied));
      }
    }
  }

  function onListKeydown(event: KeyboardEvent): void {
    const key = parseNavigationKey(event.key);
    if (!key) return;
    const focusedRow = (event.target as Element | null)?.closest(".sound-row");
    const focusedSound = rows.find(dom => dom.row === focusedRow)?.sound ?? null;
    const sound = nextNavigationSound(model, key, focusedSound);
    if (!sound) return;

    event.preventDefault();
    rows[catalog.sounds.indexOf(sound)].previewBtn.focus();
    runAudition(sound);
  }

  host.list.addEventListener("keydown", onListKeydown);
  render();

  return {
    setCatalog(next) {
      auditioner.stop();
      catalog = next;
      model = selectFilter(createBrowserModel(next, model.target), model.filter);
      rows = next.sounds.map(buildRowDom);
      host.list.replaceChildren(...rows.map(dom => dom.row));
      render();
    },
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
