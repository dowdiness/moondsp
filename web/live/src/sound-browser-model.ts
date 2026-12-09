import type { CatalogSound, SoundCatalog, SoundCategory } from "./sound-catalog";
import { targetSoundName, type SoundTarget } from "./sound-edit";

export type FilterTab = "all" | SoundCategory;
export type NavigationKey = "ArrowDown" | "ArrowUp" | "Home" | "End";

/**
 * Selection and preview lifecycle. Encoding these as one discriminated union
 * makes impossible states (such as previewing without selection) unrepresentable.
 */
export type AuditionState =
  | Readonly<{ kind: "idle" }>
  | Readonly<{ kind: "selected"; sound: CatalogSound }>
  | Readonly<{ kind: "previewing"; sound: CatalogSound }>;

export type SoundBrowserModel = Readonly<{
  catalog: SoundCatalog;
  filter: FilterTab;
  audition: AuditionState;
  target: SoundTarget | null;
  error: string | null;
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
): SoundBrowserModel {
  return {
    catalog,
    filter: "all",
    audition: { kind: "idle" },
    target,
    error: null,
  };
}

export function selectFilter(model: SoundBrowserModel, filter: FilterTab): SoundBrowserModel {
  return { ...model, filter };
}

export function setTarget(model: SoundBrowserModel, target: SoundTarget | null): SoundBrowserModel {
  return { ...model, target };
}

export function clearError(model: SoundBrowserModel): SoundBrowserModel {
  return model.error === null ? model : { ...model, error: null };
}

export function beginAudition(model: SoundBrowserModel, sound: CatalogSound): SoundBrowserModel {
  return { ...model, audition: { kind: "previewing", sound }, error: null };
}

export function endAudition(model: SoundBrowserModel, sound: CatalogSound): SoundBrowserModel {
  if (model.audition.kind !== "previewing" || model.audition.sound !== sound) return model;
  return { ...model, audition: { kind: "selected", sound } };
}

export function failAudition(
  model: SoundBrowserModel,
  sound: CatalogSound,
  message: string,
): SoundBrowserModel {
  if (model.audition.kind !== "previewing" || model.audition.sound !== sound) return model;
  return { ...model, audition: { kind: "selected", sound }, error: message };
}

export function clearAudition(model: SoundBrowserModel): SoundBrowserModel {
  return { ...model, audition: { kind: "idle" }, error: null };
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

export function nextNavigationSound(
  model: SoundBrowserModel,
  key: NavigationKey,
  focusedSound: CatalogSound | null,
): CatalogSound | null {
  const visible = visibleSounds(model);
  if (visible.length === 0) return null;

  const index = focusedSound ? visible.indexOf(focusedSound) : -1;
  switch (key) {
    case "Home":
      return visible[0];
    case "End":
      return visible[visible.length - 1];
    case "ArrowDown":
      return visible[index < 0 ? 0 : Math.min(visible.length - 1, index + 1)];
    case "ArrowUp":
      return visible[index < 0 ? visible.length - 1 : Math.max(0, index - 1)];
  }
}

export function projectSoundRows(model: SoundBrowserModel): readonly SoundRowView[] {
  const activeSound = model.target
    ? targetSoundName(model.target, model.catalog.defaultInstrument)
    : null;

  return model.catalog.sounds.map(sound => ({
    sound,
    visible: model.filter === "all" || sound.category === model.filter,
    selected: model.audition.kind !== "idle" && model.audition.sound === sound,
    previewing: model.audition.kind === "previewing" && model.audition.sound === sound,
    applied: sound.kind === "applicable" && activeSound !== null && sound.name === activeSound,
  }));
}
