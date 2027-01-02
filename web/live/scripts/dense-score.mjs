// 16 different bars for each layer, 8 pitched notes to a bar: 128 notes, about 2,900 words a layer.
// Without names an address spells out all of it, and a layer takes about 4,500 words.
export const dense = (layers, { bpm = 80, before = [], named = true } = {}) => {
  const pitches = ["C3", "Eb3", "F3", "G3", "Bb3"];
  const bar = (l, b) => `note("${Array.from({ length: 8 }, (_, i) =>
    `${pitches[(i * (b + 1) + l) % 5]}@${5 + (i + b) % 2} ~@${7 - (i + b) % 2}`).join(" ")}").s("triangle").gain(0.0${1 + (b + l) % 9})`;
  const all = Array.from({ length: layers }, (_, l) => `cat(${Array.from({ length: 16 }, (_, b) => bar(l, b)).join(", ")})`);
  const names = named ? all.map((_, l) => `l${l}`) : all;
  return `bpm(${bpm});\n${named ? all.map((text, l) => `let l${l} = ${text};\n`).join("") : ""}stack(${[...before, ...names].join(", ")})`;
};
