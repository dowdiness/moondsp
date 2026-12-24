import type { SoundTerm, Vocabulary } from "./authoring";
import { isDrum } from "./drums";
import { RECORDED_SAMPLES } from "./generated/recorded-samples.js";

export type SoundCategory = "instrument" | "sample" | "drum";

/**
 * Parsed, self-contained playback instructions for a sound entry.
 * Once constructed, the audition engine needs no knowledge of vocabulary
 * categories or sample-bank lookup rules.
 */
export type AuditionPlan =
  | Readonly<{ kind: "local"; name: string }>
  | Readonly<{ kind: "recorded"; cacheKey: string; name: string }>
  | Readonly<{ kind: "synthesized"; cacheKey: string; score: string }>;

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
    case "instrument": return { kind: "synthesized", cacheKey: `instrument:${name}`, score: `bpm(120); s("${name}").gate(0.5)` };
    case "generated": return { kind: "synthesized", cacheKey: `sample:${name}`, score: `bpm(120); s("${name}")` };
    case "recorded": return RECORDED_SAMPLES.some(sample => sample.name === name)
      ? { kind: "recorded", cacheKey: `recorded:${name}`, name }
      : { kind: "local", name };
  }
}

/** Parses the authoring `Vocabulary` once into typed catalog entries with resolved audition plans. */
export function parseSoundCatalog(vocab: Vocabulary): SoundCatalog {
  return {
    defaultSound: vocab.defaultSound,
    sounds: vocab.sounds.map(term => ({
      category: isDrum(term.name) ? "drum" : term.source === "instrument" ? "instrument" : "sample",
      name: term.name,
      description: term.description,
      audition: auditionOf(term),
    })),
  };
}
