// Apart from `pattern-edit`, which the page loads at the start: this needs the
// compiler, which loads later.
import type { EditorView } from "@codemirror/view";
import { applySourceChanges, projectNotation, type Edit } from "./notation-structure";
import type { Pattern } from "./pattern-controls";
import { dispatchPatternEdit, type PatternEdit } from "./pattern-edit";

/**
 * Applies an edit of the notation in `phrase`, or gives the reason it cannot
 * be applied. The editor refuses an edit whose result it could not show: it
 * could not change that back.
 */
export function applyNotationEdit(
  view: EditorView, phrase: Pick<Pattern, "contentFrom" | "contentTo" | "notationKind" | "names">, edit: Edit<PatternEdit>,
): string | null {
  if (!edit.ok) return edit.reason;
  const content = view.state.doc.sliceString(phrase.contentFrom, phrase.contentTo);
  const { error } = projectNotation(phrase.notationKind, applySourceChanges(content, edit.value.changes), phrase.names);
  if (error === null) dispatchPatternEdit(view, edit.value, phrase.contentFrom);
  return error;
}
