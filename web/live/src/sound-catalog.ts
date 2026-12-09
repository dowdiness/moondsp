import type { Term, Vocabulary } from "./authoring";

export type SoundCategory = "instrument" | "sample" | "drum";

/**
 * Parsed, self-contained playback instructions for a sound entry.
 * Once constructed, the audition engine needs no knowledge of vocabulary
 * categories or sample-bank lookup rules.
 */
export type AuditionPlan =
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

const INSTRUMENT_PREVIEW: Readonly<Record<string, Readonly<{ pitch: string; gate: number }>>> = {
  bass: { pitch: "C2", gate: 0.45 },
  pad: { pitch: "C4", gate: 0.55 },
};
const DEFAULT_INSTRUMENT_PREVIEW = { pitch: "C4", gate: 0.45 } as const;

function parseInstrument(term: Term): CatalogSound {
  const { pitch, gate } = INSTRUMENT_PREVIEW[term.name] ?? DEFAULT_INSTRUMENT_PREVIEW;
  return {
    kind: "applicable",
    category: "instrument",
    name: term.name,
    description: term.description,
    audition: {
      kind: "synthesized",
      cacheKey: `instrument:${term.name}`,
      score: `bpm(120); note("${pitch}").s("${term.name}").gate(${gate})`,
    },
  };
}

function parseSample(term: Term, recordedSamples: ReadonlySet<string>): CatalogSound {
  const audition: AuditionPlan = recordedSamples.has(term.name)
    ? { kind: "recorded", cacheKey: `recorded:${term.name}`, name: term.name }
    : { kind: "synthesized", cacheKey: `sample:${term.name}`, score: `bpm(120); s("${term.name}")` };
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

/**
 * Parses the authoring `Vocabulary` once into typed catalog entries with
 * resolved audition plans, given the set of externally recorded sample names.
 */
export function parseSoundCatalog(
  vocab: Vocabulary,
  recordedSamples: ReadonlySet<string>,
): SoundCatalog {
  return {
    defaultInstrument: vocab.instruments.default.name,
    sounds: [
      parseInstrument(vocab.instruments.default),
      ...vocab.instruments.others.map(parseInstrument),
      ...vocab.samples.map(term => parseSample(term, recordedSamples)),
      ...vocab.drums.map(parseDrum),
    ],
  };
}
