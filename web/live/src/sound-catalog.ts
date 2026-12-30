import type { SoundTerm, Vocabulary } from "./authoring";
import { isDrum } from "./drums";

export type SoundCategory = "instrument" | "sample" | "drum";

/**
 * Parsed, self-contained playback instructions for a sound entry.
 * Once constructed, the audition engine needs no knowledge of vocabulary
 * categories or sample-bank lookup rules.
 */
export type AuditionPlan =
  | Readonly<{ kind: "local"; name: string }>
  | Readonly<{ kind: "recorded"; name: string }>
  | Readonly<{ kind: "synthesized"; score: string }>
  /** The same below the sounds of the text, as they are when it is heard. */
  | Readonly<{ kind: "written"; score: string }>;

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
  switch (source) {
    case "instrument": return { kind: "synthesized", score: `bpm(120); s("${name}").gate(0.5)` };
    case "written": return { kind: "written", score: `bpm(120); s("${name}").gate(0.5)` };
    case "generated": return { kind: "synthesized", score: `bpm(120); s("${name}")` };
    case "recorded": return { kind: "recorded", name };
    case "local": return { kind: "local", name };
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
