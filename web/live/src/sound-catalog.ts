import type { InstrumentTerm, SampleTerm, Term, Vocabulary } from "./authoring";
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

export type CatalogSound =
  | Readonly<{
      kind: "applicable";
      category: "instrument" | "sample";
      name: string;
      description: string;
      audition: AuditionPlan;
    }>
  | Readonly<{
      kind: "preview-only";
      category: "drum";
      name: string;
      description: string;
      audition: AuditionPlan;
    }>;

export type SoundCatalog = Readonly<{
  defaultInstrument: string;
  sounds: readonly CatalogSound[];
}>;

function parseInstrument(term: InstrumentTerm): CatalogSound {
  return {
    kind: "applicable",
    category: "instrument",
    name: term.name,
    description: term.description,
    audition: {
      kind: "synthesized",
      cacheKey: `instrument:${term.name}`,
      score: `bpm(120); note("${term.preview.pitch}").s("${term.name}").gate(${term.preview.gate})`,
    },
  };
}

function parseSample(term: SampleTerm): CatalogSound {
  const audition: AuditionPlan = term.source === "generated"
    ? { kind: "synthesized", cacheKey: `sample:${term.name}`, score: `bpm(120); s("${term.name}")` }
    : RECORDED_SAMPLES.some(sample => sample.name === term.name)
      ? { kind: "recorded", cacheKey: `recorded:${term.name}`, name: term.name }
      : { kind: "local", name: term.name };
  return {
    kind: "applicable",
    category: "sample",
    name: term.name,
    description: term.description,
    audition,
  };
}

function parseDrum(term: Term): CatalogSound {
  return {
    kind: "preview-only",
    category: "drum",
    name: term.name,
    description: term.description,
    audition: {
      kind: "synthesized",
      cacheKey: `drum:${term.name}`,
      score: `bpm(120); s("${term.name}")`,
    },
  };
}

/** Parses the authoring `Vocabulary` once into typed catalog entries with resolved audition plans. */
export function parseSoundCatalog(vocab: Vocabulary): SoundCatalog {
  return {
    defaultInstrument: vocab.instruments.default.name,
    sounds: [
      parseInstrument(vocab.instruments.default),
      ...vocab.instruments.others.map(parseInstrument),
      ...vocab.samples.map(parseSample),
      ...vocab.drums.map(parseDrum),
    ],
  };
}
