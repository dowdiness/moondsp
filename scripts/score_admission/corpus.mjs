const digits = n => Array.from({ length: n }, (_, i) => i % 10).join(' ');
// Disjoint pitch ranges keep the four leaves distinct even after interning.
// Each full tour ends on the opening score.
export function tourScore(i) {
  const n = i % 131 ? i : 0;
  return `note("${20 + n % 40} ${65 + Math.floor(n / 40)} 60 64").fast(2)`;
}

const refs = n => Array(n).fill('a').join(',');
const outer = (n, k) => `let a=note("${digits(n)}");stack(${refs(k)}).slow(1024)`;
const doubling = n => 'let a0=note("0");' +
  Array.from({ length: n }, (_, i) => `let a${i+1}=a${i}+a${i};`).join('') + `a${n}`;
export const corpus = [
  ['double6', doubling(6), true], ['double7', doubling(7), true], ['double8', doubling(8), false],
  ['wide', `let a = note("${digits(3900)}").slow(1000); stack(${refs(88)})`, false],
  ['outer114', outer(3966, 114), false],
  ['outer115', outer(3965, 115), false], // same 8,191-character envelope
  ['overlength', outer(3966, 115), false],
  ['belowBudget', outer(255, 63), true],
  ['aboveBudget', outer(256, 63), false],
];
