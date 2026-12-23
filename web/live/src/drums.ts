// The drum kit of the editor: the rows a step matrix always shows, their
// colour and their tab in the sound browser. The score language itself does
// not tell drums from other sounds (ADR-0050).

export const DRUMS: readonly Readonly<{ name: string; label: string }>[] = [
  { name: "bd", label: "Kick" },
  { name: "sd", label: "Snare" },
  { name: "hh", label: "Hi-hat" },
  { name: "oh", label: "Open hat" },
  { name: "cp", label: "Clap" },
];

export const isDrum = (name: string): boolean => DRUMS.some(drum => drum.name === name);
