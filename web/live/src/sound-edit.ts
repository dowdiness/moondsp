import type { EditorState } from "@codemirror/state";
import type { SyntaxNode, Tree } from "@lezer/common";
import type { PatternEdit } from "./pattern-edit";

export type SoundEditSite =
  | Readonly<{ kind: "replace"; from: number; to: number; currentSound: string }>
  | Readonly<{ kind: "append"; at: number; currentSound: "default" | "several" }>;

/** The `note(...)`, `chord(...)` or `s(...)` chain under the cursor, and where its sound is written. */
export type SoundTarget = Readonly<{
  from: number;
  to: number;
  site: SoundEditSite;
}>;

function hasSyntaxError(node: SyntaxNode): boolean {
  if (node.type.isError) return true;
  for (let child = node.firstChild; child; child = child.nextSibling) {
    if (hasSyntaxError(child)) return true;
  }
  return false;
}

function parseQuotedLiteral(literal: string): string | null {
  if (literal.length < 2 || literal[0] !== '"' || literal.at(-1) !== '"') return null;
  return literal.slice(1, -1);
}

/** The site of the names in `s("...")` or `.s("...")`, or `null` for any other call. */
function parseSoundCall(call: SyntaxNode, source: string): Extract<SoundEditSite, { kind: "replace" }> | null {
  const name = call.getChild("CallName") ?? call.getChild("MethodName");
  if (!name || source.slice(name.from, name.to) !== "s") return null;
  if (hasSyntaxError(call)) return null;
  const args = call.getChild("Args");
  if (!args) return null;
  const children: SyntaxNode[] = [];
  for (let child = args.firstChild; child; child = child.nextSibling) {
    if (child.name !== "LineComment" && child.name !== "BlockComment") children.push(child);
  }
  if (children.length !== 3 || children[0].name !== "(" || children[1].name !== "String" || children[2].name !== ")") {
    return null;
  }
  const inner = parseQuotedLiteral(source.slice(children[1].from, children[1].to));
  if (inner === null) return null;
  return {
    kind: "replace",
    from: children[1].from,
    to: children[1].to,
    currentSound: inner.trim(),
  };
}

/**
 * Parses the `note(...)`, `chord(...)` or `s(...)` phrase at the editor's main cursor:
 * 1. innermost chain containing the cursor,
 * 2. nearest chain on the cursor's line,
 * 3. otherwise `null`.
 */
export function findSoundTarget(state: EditorState, tree: Tree): SoundTarget | null {
  const source = state.doc.toString();
  const targets: SoundTarget[] = [];

  tree.iterate({
    enter(ref) {
      if (ref.name !== "Chain") return;
      const call = ref.node.getChild("Call");
      if (!call) return;
      const nameNode = call.getChild("CallName");
      const callName = nameNode ? source.slice(nameNode.from, nameNode.to) : "";
      if (callName !== "note" && callName !== "chord" && callName !== "s") return;
      if (hasSyntaxError(call)) return;

      // One name in `s("...")` is replaced where it is. A rhythm of names stays, and `.s` after it chooses the sound.
      const named = parseSoundCall(call, source);
      let site: SoundEditSite = named && /^\w+$/.test(named.currentSound) ? named
        : { kind: "append", at: ref.node.to, currentSound: named ? "several" : "default" };
      for (const member of ref.node.getChildren("MemberCall")) {
        const parsed = parseSoundCall(member, source);
        if (parsed) site = parsed;
      }

      targets.push({ from: ref.node.from, to: ref.node.to, site });
    },
  });

  if (targets.length === 0) return null;
  const head = state.selection.main.head;
  let selected = targets.filter(t => head >= t.from && head <= t.to);
  if (selected.length === 0) {
    const line = state.doc.lineAt(head);
    selected = targets.filter(t => state.doc.lineAt(t.from).from === line.from);
    selected.sort((a, b) => Math.abs(a.from - head) - Math.abs(b.from - head));
    return selected[0] ?? null;
  }
  selected.sort((a, b) => (a.to - a.from) - (b.to - b.from));
  return selected[0] ?? null;
}

/** The one sound `target` plays, which is `defaultSound` where none is written, or `null` for several. */
export function targetSoundName(target: SoundTarget, defaultSound: string): string | null {
  if (target.site.kind === "replace") return target.site.currentSound;
  return target.site.currentSound === "default" ? defaultSound : null;
}

/**
 * Produces a single-step `PatternEdit` that sets the phrase's `.s("...")`
 * sound to `soundName`.
 */
export function applySoundEdit(target: SoundTarget, soundName: string): PatternEdit {
  const quoted = `"${soundName}"`;
  switch (target.site.kind) {
    case "replace": {
      const { from, to } = target.site;
      return {
        changes: [{ from, to, insert: quoted }],
        selection: { from: from + 1, to: from + 1 + soundName.length },
      };
    }
    case "append": {
      const { at } = target.site;
      const inserted = `.s(${quoted})`;
      return {
        changes: [{ from: at, to: at, insert: inserted }],
        selection: { from: at + 4, to: at + 4 + soundName.length },
      };
    }
  }
}
