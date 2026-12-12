import { Patch, type PatchUpdate, type MountedPatch } from "@moondsp/browser";

export const DEFAULT_SETTINGS = { volume: 0.15, cutoff: 2_000 } as const;
export interface Settings { readonly volume: number; readonly cutoff: number }

type SynthParam = keyof Settings | "frequency";
export type SynthPatch = MountedPatch<SynthParam, "amp">;
export type SynthUpdate = PatchUpdate<SynthParam, "amp">;

export const SYNTH_PATCH = Patch({ ...DEFAULT_SETTINGS, frequency: 261.625565 }, g => {
  const oscillator = g.triangle(g.param("frequency"));
  const filter = g.lowpass(oscillator, { cutoffHz: g.param("cutoff"), q: 0.7 });
  const amp = g.adsr({ attack: 0.01, decay: 0.08, sustain: 0.7, release: 0.18 });
  return { output: g.gain(g.applyEnvelope(filter, amp), g.param("volume")), gates: { amp } };
});

export function noteOn(midi: number): SynthUpdate {
  return {
    params: { frequency: 440 * 2 ** ((midi - 69) / 12) },
    gates: [{ target: "amp", action: "on" }],
  };
}

export function noteOff(nextMidi: number | null = null): SynthUpdate {
  return nextMidi === null
    ? { gates: [{ target: "amp", action: "off" }] }
    : {
        params: { frequency: 440 * 2 ** ((nextMidi - 69) / 12) },
        gates: [{ target: "amp", action: "off" }, { target: "amp", action: "on" }],
      };
}
