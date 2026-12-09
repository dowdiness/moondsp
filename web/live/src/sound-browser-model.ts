import type { CatalogSound, SoundCatalog, SoundCategory } from "./sound-catalog";
import { targetSoundName, type SoundTarget } from "./sound-edit";

export type FilterTab = "all" | SoundCategory;
export type NavigationKey = "ArrowDown" | "ArrowUp" | "Home" | "End";

export type SoundBrowserModel = Readonly<{
  catalog: SoundCatalog;
  filter: FilterTab;
  selectedName: string | null;
  previewingName: string | null;
  target: SoundTarget | null;
}>;

export type SoundRowView = Readonly<{
  sound: CatalogSound;
  visible: boolean;
  selected: boolean;
  previewing: boolean;
  applied: boolean;
}>;

export function createBrowserModel(
  catalog: SoundCatalog,
  target: SoundTarget | null,
  filter: FilterTab = "all",
): SoundBrowserModel {
  return {
    catalog,
    filter,
    selectedName: null,
    previewingName: null,
    target,
  };
}

export function selectFilter(model: SoundBrowserModel, filter: FilterTab): SoundBrowserModel {
  return { ...model, filter };
}

export function setTarget(model: SoundBrowserModel, target: SoundTarget | null): SoundBrowserModel {
  return { ...model, target };
}

export function beginAudition(model: SoundBrowserModel, name: string): SoundBrowserModel {
  return { ...model, selectedName: name, previewingName: name };
}

export function endAudition(model: SoundBrowserModel, name: string): SoundBrowserModel {
  return model.previewingName === name ? { ...model, previewingName: null } : model;
}

export function clearAudition(model: SoundBrowserModel): SoundBrowserModel {
  return { ...model, selectedName: null, previewingName: null };
}

export function visibleSounds(model: SoundBrowserModel): readonly CatalogSound[] {
  if (model.filter === "all") return model.catalog.sounds;
  return model.catalog.sounds.filter(sound => sound.category === model.filter);
}

export function parseNavigationKey(key: string): NavigationKey | null {
  switch (key) {
    case "ArrowDown":
    case "ArrowUp":
    case "Home":
    case "End":
      return key;
    default:
      return null;
  }
}

export function navigateSound(
  model: SoundBrowserModel,
  key: NavigationKey,
  focusedName: string | null,
): Readonly<{ model: SoundBrowserModel; sound: CatalogSound }> | null {
  const visible = visibleSounds(model);
  if (visible.length === 0) return null;

  const index = focusedName ? visible.findIndex(sound => sound.name === focusedName) : -1;
  let nextIndex: number;
  switch (key) {
    case "Home":
      nextIndex = 0;
      break;
    case "End":
      nextIndex = visible.length - 1;
      break;
    case "ArrowDown":
      nextIndex = index < 0 ? 0 : Math.min(visible.length - 1, index + 1);
      break;
    case "ArrowUp":
      nextIndex = index < 0 ? visible.length - 1 : Math.max(0, index - 1);
      break;
  }

  const sound = visible[nextIndex];
  return {
    model: beginAudition(model, sound.name),
    sound,
  };
}

export function projectSoundRows(model: SoundBrowserModel): readonly SoundRowView[] {
  const activeSound = model.target
    ? targetSoundName(model.target, model.catalog.defaultInstrument)
    : null;

  return model.catalog.sounds.map(sound => ({
    sound,
    visible: model.filter === "all" || sound.category === model.filter,
    selected: sound.name === model.selectedName,
    previewing: sound.name === model.previewingName,
    applied: sound.kind === "applicable" && activeSound !== null && sound.name === activeSound,
  }));
}
