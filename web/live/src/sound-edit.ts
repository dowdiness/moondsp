import type { EditorState } from "@codemirror/state";
import type { SyntaxNode, Tree } from "@lezer/common";
import type { PatternEdit } from "./pattern-edit";

export type SoundEditSite =
  | Readonly<{ kind: "replace"; from: number; to: number; currentSound: string }>
  | Readonly<{ kind: "append"; at: number }>;

/** A `note(...)` or `chord(...)` chain under the cursor that `.s("...")` can target. */
export type SoundTarget = Readonly<{
  from: number;
  to: number;
  kind: "note" | "chord";
  label: string;
  site: SoundEditSite;
}>;

function parentNamed(node: SyntaxNode, name: string): SyntaxNode | null {
  for (let parent = node.parent; parent; parent = parent.parent) {
    if (parent.name === name) return parent;
  }
  return null;
}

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

function parseSoundCall(member: SyntaxNode, source: string): Extract<SoundEditSite, { kind: "replace" }> | null {
  const method = member.getChild("MethodName");
  if (!method || source.slice(method.from, method.to) !== "s") return null;
  if (hasSyntaxError(member)) return null;
  const args = member.getChild("Args");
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
 * Parses the `note(...)` or `chord(...)` phrase at the editor's main cursor:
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
      if (callName !== "note" && callName !== "chord") return;
      if (hasSyntaxError(call)) return;

      let site: SoundEditSite = { kind: "append", at: ref.node.to };
      for (const member of ref.node.getChildren("MemberCall")) {
        const parsed = parseSoundCall(member, source);
        if (parsed) site = parsed;
      }

      const bindingNode = parentNamed(ref.node, "Binding");
      const bindingName = bindingNode?.getChild("BindingName");
      const label = bindingName ? source.slice(bindingName.from, bindingName.to) : `${callName}(…)`;

      targets.push({
        from: ref.node.from,
        to: ref.node.to,
        kind: callName,
        label,
        site,
      });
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

/** Returns the effective sound name for `target`, falling back to `defaultInstrument` when `.s()` is omitted. */
export function targetSoundName(target: SoundTarget, defaultInstrument: string): string {
  return target.site.kind === "replace" ? target.site.currentSound : defaultInstrument;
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
