import type { SoundTerm, Vocabulary } from "./authoring";
import { isDrum } from "./drums";

export type SoundCategory = "instrument" | "sample" | "drum";

/** A score that lets a sound be heard as it is in a score, and what the engine needs for it. */
export type AuditionPlan =
  | Readonly<{ kind: "synthesized"; score: string }>
  /** Below the sounds of the text, as they are when it is heard. */
  | Readonly<{ kind: "written"; score: string }>
  /** With the data of the sample of that name. */
  | Readonly<{ kind: "recorded" | "local"; name: string; score: string }>;

export type CatalogSound = Readonly<{
  category: SoundCategory;
  name: string;
  description: string;
  audition: AuditionPlan;
}>;

export type SoundCatalog = Readonly<{
  defaultSound: string;
  sounds: readonly CatalogSound[];
}>;

function auditionOf({ name, source }: SoundTerm): AuditionPlan {
  const note = `bpm(120); s("${name}")`;
  switch (source) {
    case "instrument": return { kind: "synthesized", score: `${note}.gate(0.5)` };
    case "written": return { kind: "written", score: `${note}.gate(0.5)` };
    case "generated": return { kind: "synthesized", score: note };
    // One note that is longer than any recording.
    case "recorded": case "local": return { kind: source, name, score: `${note}.slow(64)` };
  }
}

/** Parses the authoring `Vocabulary` once into typed catalog entries with resolved audition plans. */
export function parseSoundCatalog(vocab: Vocabulary): SoundCatalog {
  return {
    defaultSound: vocab.defaultSound,
    sounds: vocab.sounds.map(term => ({
      category: term.source !== "instrument" && term.source !== "written" ? "sample"
        : isDrum(term.name) ? "drum" : "instrument",
      name: term.name,
      description: term.description,
      audition: auditionOf(term),
    })),
  };
}
