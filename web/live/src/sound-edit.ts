import type { EditorState } from "@codemirror/state";
import type { SyntaxNode } from "@lezer/common";
import { miniliveLanguage } from "./lang/minilive";
import type { PatternEdit } from "./pattern-edit";

/** A `note(...)` or `chord(...)` chain under the cursor that `.s("...")` can target. */
export type SoundTarget = Readonly<{
  from: number;
  to: number;
  kind: "note" | "chord";
  label: string;
  /** The literal inside the chain's last `.s("...")` call, or null if omitted. */
  currentSound: string | null;
  /** Span of the `"..."` string token inside the last `.s("...")`, if simple. */
  soundStringSpan: Readonly<{ from: number; to: number }> | null;
}>;

function parentNamed(node: SyntaxNode, name: string): SyntaxNode | null {
  for (let parent = node.parent; parent; parent = parent.parent) {
    if (parent.name === name) return parent;
  }
  return null;
}

function unquote(literal: string): string | null {
  if (literal.length < 2 || literal[0] !== '"' || literal.at(-1) !== '"') return null;
  return literal.slice(1, -1);
}

/**
 * Finds the `note(...)` or `chord(...)` phrase at the editor's main cursor,
 * using the same resolution priority as `pattern-controls.ts`:
 * 1. innermost chain containing the cursor,
 * 2. nearest chain on the cursor's line,
 * 3. otherwise `null`.
 */
export function findSoundTarget(state: EditorState): SoundTarget | null {
  const source = state.doc.toString();
  const tree = miniliveLanguage.parser.parse(source);
  const targets: SoundTarget[] = [];

  tree.iterate({
    enter(ref) {
      if (ref.name !== "Chain") return;
      const call = ref.node.getChild("Call");
      if (!call) return;
      const nameNode = call.getChild("CallName");
      const callName = nameNode ? source.slice(nameNode.from, nameNode.to) : "";
      if (callName !== "note" && callName !== "chord") return;

      let broken = false;
      call.toTree().iterate({ enter(node) { if (node.type.isError) broken = true; } });
      if (broken) return;

      let currentSound: string | null = null;
      let soundStringSpan: { from: number; to: number } | null = null;
      for (const member of ref.node.getChildren("MemberCall")) {
        const method = member.getChild("MethodName");
        if (!method || source.slice(method.from, method.to) !== "s") continue;
        let memberBroken = false;
        member.toTree().iterate({ enter(node) { if (node.type.isError) memberBroken = true; } });
        if (memberBroken) continue;
        const args = member.getChild("Args");
        if (!args) continue;
        const children: SyntaxNode[] = [];
        for (let child = args.firstChild; child; child = child.nextSibling) {
          if (child.name !== "LineComment" && child.name !== "BlockComment") children.push(child);
        }
        if (children.length === 3 && children[0].name === "(" && children[1].name === "String" && children[2].name === ")") {
          const inner = unquote(source.slice(children[1].from, children[1].to));
          if (inner !== null) {
            currentSound = inner.trim();
            soundStringSpan = { from: children[1].from, to: children[1].to };
          }
        }
      }

      const bindingNode = parentNamed(ref.node, "Binding");
      const bindingName = bindingNode?.getChild("BindingName");
      const label = bindingName ? source.slice(bindingName.from, bindingName.to) : `${callName}(…)`;

      targets.push({
        from: ref.node.from,
        to: ref.node.to,
        kind: callName,
        label,
        currentSound,
        soundStringSpan,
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

/**
 * Produces a single-step `PatternEdit` that sets the phrase's `.s("...")`
 * sound to `soundName`, updating an existing `.s("...")` literal in place or
 * appending `.s("...")` to the end of the chain.
 */
export function applySoundEdit(target: SoundTarget, soundName: string): PatternEdit {
  const quoted = `"${soundName}"`;
  if (target.soundStringSpan) {
    const { from, to } = target.soundStringSpan;
    return {
      changes: [{ from, to, insert: quoted }],
      selection: { from: from + 1, to: from + 1 + soundName.length },
    };
  }
  const inserted = `.s(${quoted})`;
  return {
    changes: [{ from: target.to, to: target.to, insert: inserted }],
    selection: { from: target.to + 4, to: target.to + 4 + soundName.length },
  };
}
