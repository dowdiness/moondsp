import { expect, test } from "@playwright/test";
import {
  boundaryInfo,
  duplicateRange,
  extendSourceRange,
  keepingSelection,
  leafNodes,
  layoutNodes,
  moveBoundary,
  moveRange,
  projectNotation,
  relocateNode,
  relocationTarget,
  repeatNode,
  sourceRangeNodes,
  splitNode,
  transposeRange,
  weightNode,
  type Edit,
} from "../src/notation-structure";

/** The value of an edit the notation accepts. */
function applied<T>(edit: Edit<T>): T {
  if (!edit.ok) throw new Error(`edit refused: ${edit.reason}`);
  return edit.value;
}

function apply(content: string, changes: readonly { from: number; to: number; insert: string }[]): string {
  return [...changes].sort((a, b) => b.from - a.from).reduce(
    (source, change) => source.slice(0, change.from) + change.insert + source.slice(change.to), content,
  );
}

test("structural edits keep the edited node's core selected, not suffixes added after it", () => {
  const content = "C4 D4";
  const projection = projectNotation("note", content);
  const [c, d] = leafNodes(projection);
  const split = keepingSelection(projection, c, applied(splitNode(content, projection, c)));
  const splitResult = apply(content, split.changes);
  expect(splitResult.slice(split.selection.from, split.selection.to)).toBe("[C4 C4]");
  const weighted = keepingSelection(projection, d, applied(weightNode(content, projection, d, 3)));
  const weightedResult = apply(content, weighted.changes);
  expect(weightedResult).toBe("C4 D4@3");
  expect(weightedResult.slice(weighted.selection.from, weighted.selection.to)).toBe("D4");
  // An edit before the node shifts the selection by the length it adds.
  const shifted = keepingSelection(projection, d, applied(weightNode(content, projection, c, 12)));
  const shiftedResult = apply(content, shifted.changes);
  expect(shiftedResult.slice(shifted.selection.from, shifted.selection.to)).toBe("D4");
  expect(shifted.selection.from).toBe(6);
});

test("an atom outside any sequence can change pitch in place but cannot move", () => {
  const projection = projectNotation("note", "C4");
  const [atom] = leafNodes(projection);
  expect(applied(relocateNode("C4", projection, atom, atom, "D4"))).toEqual({
    changes: [{ from: 0, to: 2, insert: "D4" }], selection: { from: 0, to: 2 },
  });
  expect(applied(relocateNode("C4", projection, atom, atom)).changes).toEqual([]);
});

test("nested split and postfix edits preserve the original modifier suffix", () => {
  const content = "[C4 D4]*2@3  E4";
  const projection = projectNotation("note", content);
  expect(projection.error).toBeNull();
  const atom = leafNodes(projection).find(index => projection.nodes[index].value === "C4");
  expect(atom).toBeDefined();
  expect(apply(content, applied(splitNode(content, projection, atom!)))).toBe("[[C4 C4] D4]*2@3  E4");
  const repeat = apply(content, applied(repeatNode(content, projection, atom!, 4)));
  expect(repeat).toContain("C4*4");
  expect(repeat).toContain("@3  E4");
});

test("repeated source remains one editable atom with linked projected events", () => {
  const content = "[C4 D4]*3";
  const projection = projectNotation("note", content);
  expect(projection.error).toBeNull();
  const c = leafNodes(projection).find(index => projection.nodes[index].value === "C4");
  expect(c).toBeDefined();
  expect(projection.events.filter(event => event.node === c).length).toBeGreaterThan(1);
  expect(applied(repeatNode(content, projection, c!, 1))).toEqual([]);
});

test("adjacent boundary edits preserve outer sibling boundaries and expose the shared split", () => {
  const content = "C4 D4 E4";
  const projection = projectNotation("note", content);
  expect(projection.error).toBeNull();
  const atoms = leafNodes(projection);
  const before = layoutNodes(projection).filter(item => atoms.includes(item.node));
  expect(boundaryInfo(projection, atoms[0])?.right).toBe(atoms[1]);
  const edited = apply(content, applied(moveBoundary(content, projection, atoms[0], 15)));
  const next = projectNotation("note", edited);
  expect(next.error).toBeNull();
  const afterAtoms = leafNodes(next);
  const after = layoutNodes(next).filter(item => afterAtoms.includes(item.node));
  expect(boundaryInfo(next, afterAtoms[0])).toMatchObject({ at: 15, of: 20 });
  expect(after[0].start).toBe(before[0].start);
  expect(after[2].start).toBe(before[2].start);
  expect(after.at(-1)?.end).toBe(before.at(-1)?.end);
});

test("saturated sibling weights are reduced before finding a representable boundary", () => {
  const content = "C4@16 D4@16 E4@16";
  const projection = projectNotation("note", content);
  expect(projection.error).toBeNull();
  const atoms = leafNodes(projection);
  const before = layoutNodes(projection).filter(item => atoms.includes(item.node));
  const edited = apply(content, applied(moveBoundary(content, projection, atoms[0], 15)));
  expect(edited).toBe("C4@3 D4@1 E4@2");
  const next = projectNotation("note", edited);
  const afterAtoms = leafNodes(next);
  const after = layoutNodes(next).filter(item => afterAtoms.includes(item.node));
  expect(boundaryInfo(next, afterAtoms[0])).toMatchObject({ at: 15, of: 20 });
  expect(after[2].start).toBe(before[2].start);
});

test("a repeated weight is a notation mistake, and unusable boundary targets fail cleanly", () => {
  expect(projectNotation("note", "C4@2@3 D4").error).toMatch(/at most one '@'/);
  const content = "C4 D4";
  const projection = projectNotation("note", content);
  expect(projection.error).toBeNull();
  const atoms = leafNodes(projection);
  expect(boundaryInfo(projection, atoms[1])).toBeNull();
  expect(moveBoundary(content, projection, atoms[1], 10)).toMatchObject({ ok: false });
  expect(moveBoundary(content, projection, atoms[0], 0)).toMatchObject({ ok: false });
  expect(moveBoundary(content, projection, atoms[0], 20)).toMatchObject({ ok: false });
  const slow = "C4/2";
  const slowProjection = projectNotation("note", slow);
  expect(slowProjection.error).toBeNull();
  expect(repeatNode(slow, slowProjection, leafNodes(slowProjection)[0], 2)).toMatchObject({ ok: false, reason: expect.stringMatching(/combined/i) });
});
test("relocation rotates occupied and rest slots in either direction without changing separators", () => {
  const rightContent = " C4@2  ~\tD4*3 ";
  const rightProjection = projectNotation("note", rightContent);
  const rightAtoms = leafNodes(rightProjection);
  const c = rightAtoms.find(index => rightProjection.nodes[index].value === "C4")!;
  const d = rightAtoms.find(index => rightProjection.nodes[index].value === "D4")!;
  expect(relocationTarget(rightProjection, c, d)).toBe(d);
  const rightEdit = applied(relocateNode(rightContent, rightProjection, c, d));
  const rightResult = apply(rightContent, rightEdit.changes);
  expect(rightResult).toBe(" ~  D4*3\tC4@2 ");
  expect(rightResult.slice(rightEdit.selection.from, rightEdit.selection.to)).toBe("C4");

  const leftContent = "C4*3  ~\tD4@2";
  const leftProjection = projectNotation("note", leftContent);
  const leftAtoms = leafNodes(leftProjection);
  const leftC = leftAtoms.find(index => leftProjection.nodes[index].value === "C4")!;
  const leftD = leftAtoms.find(index => leftProjection.nodes[index].value === "D4")!;
  const leftEdit = applied(relocateNode(leftContent, leftProjection, leftD, leftC));
  const leftResult = apply(leftContent, leftEdit.changes);
  expect(leftResult).toBe("D4@2  C4*3\t~");
  expect(leftResult.slice(leftEdit.selection.from, leftEdit.selection.to)).toBe("D4");
});

test("relocation selection follows the moved token across changed slot lengths and pitch", () => {
  const content = "C4@2 D#5*2 E4";
  const projection = projectNotation("note", content);
  const atoms = leafNodes(projection);
  const source = atoms.find(index => projection.nodes[index].value === "C4")!;
  const target = atoms.find(index => projection.nodes[index].value === "E4")!;
  const edit = applied(relocateNode(content, projection, source, target, "D#5"));
  const result = apply(content, edit.changes);
  expect(result).toBe("D#5*2 E4 D#5@2");
  expect(result.slice(edit.selection.from, edit.selection.to)).toBe("D#5");
  expect(edit.selection.from).toBe(result.lastIndexOf("D#5"));
});

test("nested repeated scopes remain intact and relocation rejects parent crossings", () => {
  const content = "[C4@2 D4*3]*2 E4";
  const projection = projectNotation("note", content);
  const atoms = leafNodes(projection);
  const c = atoms.find(index => projection.nodes[index].value === "C4")!;
  const d = atoms.find(index => projection.nodes[index].value === "D4")!;
  const e = atoms.find(index => projection.nodes[index].value === "E4")!;
  expect(relocationTarget(projection, c, d)).toBe(d);
  expect(relocationTarget(projection, c, e)).toBeNull();
  expect(apply(content, applied(relocateNode(content, projection, c, d)).changes)).toBe("[D4*3 C4@2]*2 E4");
  expect(relocateNode(content, projection, c, e)).toMatchObject({ ok: false, reason: expect.stringMatching(/same sequence/i) });
  const beforeGroup = applied(relocateNode(content, projection, e, c));
  const beforeGroupSource = apply(content, beforeGroup.changes);
  expect(beforeGroupSource).toBe("E4 [C4@2 D4*3]*2");
  expect(beforeGroupSource.slice(beforeGroup.selection.from, beforeGroup.selection.to)).toBe("E4");
});

test("source intervals resolve complete contiguous siblings and reject partial group crossings", () => {
  const content = "[C4 D4]*2  E4";
  const projection = projectNotation("note", content);
  const group = projection.nodes.findIndex(node => node.kind === "group");
  const e = leafNodes(projection).find(index => projection.nodes[index].value === "E4")!;
  expect(sourceRangeNodes(projection, 0, 7)).toEqual([group]);
  expect(sourceRangeNodes(projection, 2, 4)).toEqual([]);
  expect(extendSourceRange(projection, group, e)).toEqual([group, e]);
  const suffixed = projectNotation("note", "C4@2 E4");
  const c = leafNodes(suffixed).find(index => suffixed.nodes[index].value === "C4")!;
  expect(sourceRangeNodes(suffixed, 0, 2)).toEqual([c]);
  const inner = leafNodes(projection).filter(index => projection.nodes[index].value !== "E4");
  expect(sourceRangeNodes(projection, 1, 6)).toEqual(inner);
  const edited = applied(transposeRange(projection, inner, 1));
  expect(apply(content, edited.changes)).toBe("[C#4 D#4]*2  E4");
  const singleContent = "[C4]*2";
  const single = projectNotation("note", singleContent);
  const innerNote = leafNodes(single)[0];
  expect(sourceRangeNodes(single, 1, 3)).toEqual([innerNote]);
  expect(apply(singleContent, applied(duplicateRange(singleContent, single, [innerNote])).changes)).toBe("[C4 C4]*2");
});

test("range movement rotates separators and selection tracks a repeated block", () => {
  const content = "C4@2  E4\t~ D4";
  const projection = projectNotation("note", content);
  const nodes = leafNodes(projection).slice(0, 2);
  const edit = applied(moveRange(content, projection, nodes, 1));
  const result = apply(content, edit.changes);
  expect(result).toBe("~  C4@2\tE4 D4");
  expect(result.slice(edit.selection.from, edit.selection.to)).toBe("C4@2\tE4");
  const left = applied(moveRange(result, projectNotation("note", result), [leafNodes(projectNotation("note", result))[1]], -1));
  expect(apply(result, left.changes)).toBe("C4@2  ~\tE4 D4");
});

test("range transpose is atomic at MIDI limits and duplicate keeps independent repeated groups", () => {
  const content = "[C4@2 D4*3]*2  E4";
  const projection = projectNotation("note", content);
  const group = projection.nodes.findIndex(node => node.kind === "group");
  const duplicate = applied(duplicateRange(content, projection, [group]));
  const copied = apply(content, duplicate.changes);
  expect(copied).toBe("[C4@2 D4*3]*2 [C4@2 D4*3]*2  E4");
  expect(copied.slice(duplicate.selection.from, duplicate.selection.to)).toBe("[C4@2 D4*3]*2");
  const copyProjection = projectNotation("note", copied);
  const groups = copyProjection.nodes.flatMap((node, index) => node.kind === "group" ? [index] : []);
  const transposed = applied(transposeRange(copyProjection, [groups[1]], 1));
  expect(apply(copied, transposed.changes)).toContain("[C#4@2 D#4*3]*2");
  const high = "G9";
  const highProjection = projectNotation("note", high);
  expect(transposeRange(highProjection, [leafNodes(highProjection)[0]], 1)).toMatchObject({ ok: false });
});

test("a step in <> says that its weight counts cycles", () => {
  const projection = projectNotation("note", "C4 <D4@3 [E4 F4]>");
  expect(projection.error).toBeNull();
  const slotAround = (structure: typeof projection, value: string) => {
    const step = structure.nodes.find(node => node.value === value)!;
    return step.parent === null ? null : structure.nodes[step.parent].slot;
  };
  expect(["C4", "D4", "E4", "F4"].map(value => slotAround(projection, value))).toEqual(["share", "cycle", "share", "share"]);
  // Said once, by the sequence.
  expect(projection.nodes.filter(node => node.slot !== null).map(node => node.kind)).toEqual(["sequence", "sequence", "sequence"]);
  // A step alone still counts cycles.
  expect(slotAround(projectNotation("note", "<C4>"), "C4")).toBe("cycle");
  expect(projection.span).toBe(4);
});

test("a boundary in <> moves by whole cycles and keeps how long the group lasts", () => {
  const content = "<C4@3 D4 E4>";
  const projection = projectNotation("note", content);
  const [c, d, e] = leafNodes(projection);
  expect(boundaryInfo(projection, c)).toEqual({ right: d, at: 3, of: 4, least: 1, most: 3 });
  const edited = apply(content, applied(moveBoundary(content, projection, c, 2)));
  expect(edited).toBe("<C4@2 D4@2 E4>");
  expect(projectNotation("note", edited).span).toBe(projection.span);
  // A pointer between two cycles takes the nearer one.
  expect(apply(content, applied(moveBoundary(content, projection, c, 2.4)))).toBe("<C4@2 D4@2 E4>");
  // A step leaves at least one cycle to the other.
  const wide = "[<C4@14 D4@6>]*2";
  const wideProjection = projectNotation("note", wide);
  const [wideC] = leafNodes(wideProjection);
  expect(boundaryInfo(wideProjection, wideC)).toMatchObject({ at: 14, of: 20, least: 1, most: 19 });
  expect(apply(wide, applied(moveBoundary(wide, wideProjection, wideC, 19)))).toBe("[<C4@19 D4@1>]*2");
  expect(apply(wide, applied(moveBoundary(wide, wideProjection, wideC, 1)))).toBe("[<C4@1 D4@19>]*2");
  expect(moveBoundary(wide, wideProjection, wideC, 20)).toMatchObject({ ok: false });
  const full = projectNotation("note", "[<C4@32 D4@32>]*2");
  expect(full.error).toBeNull();
  expect(boundaryInfo(full, leafNodes(full)[0])).toMatchObject({ at: 32, of: 64, least: 1, most: 63 });
  // In shares too, a step that was already longer than 16 can change.
  const long = "C4@100 D4@20";
  const longProjection = projectNotation("note", long);
  expect(apply(long, applied(moveBoundary(long, longProjection, leafNodes(longProjection)[0], 10)))).toBe("C4@3 D4@3");
  // Weights with a common divisor are cycles too, and are not reduced.
  const even = "<C4@2 D4@2>";
  const evenProjection = projectNotation("note", even);
  expect(apply(even, applied(moveBoundary(even, evenProjection, leafNodes(evenProjection)[0], 3)))).toBe("<C4@3 D4@1>");
  // One cycle each: there is nothing between them to move.
  expect(boundaryInfo(projection, d)).toBeNull();
  expect(moveBoundary(content, projection, d, 1)).toMatchObject({ ok: false, reason: expect.stringMatching(/no boundary/) });
  expect(projection.nodes[e].weight).toBe(1);
});

test("edits in <> that name a length or a copy change how many cycles it lasts, and the others do not", () => {
  const content = "<C4 D4 [E4 F4]>";
  const projection = projectNotation("note", content);
  const [c, d, e] = leafNodes(projection);
  const after = (changes: Parameters<typeof apply>[1]) => {
    const text = apply(content, changes);
    return [text, projectNotation("note", text).span];
  };
  expect(after(applied(relocateNode(content, projection, c, d)).changes)).toEqual(["<D4 C4 [E4 F4]>", 3]);
  expect(after(applied(moveRange(content, projection, [c], 2)).changes)).toEqual(["<D4 [E4 F4] C4>", 3]);
  expect(after(applied(transposeRange(projection, [c, d], 2)).changes)).toEqual(["<D4 E4 [E4 F4]>", 3]);
  expect(after(applied(splitNode(content, projection, c)))).toEqual(["<[C4 C4] D4 [E4 F4]>", 3]);
  expect(after(applied(repeatNode(content, projection, c, 2)))).toEqual(["<C4*2 D4 [E4 F4]>", 3]);
  expect(after(applied(weightNode(content, projection, c, 2)))).toEqual(["<C4@2 D4 [E4 F4]>", 4]);
  expect(after(applied(duplicateRange(content, projection, [d])).changes)).toEqual(["<C4 D4 D4 [E4 F4]>", 4]);
  // Inside a step of <>, a sequence divides its cycle as anywhere else.
  expect(boundaryInfo(projection, e)).toMatchObject({ at: 10, of: 20 });
});
