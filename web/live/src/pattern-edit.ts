import { isolateHistory } from "@codemirror/commands";
import { Transaction } from "@codemirror/state";
import type { EditorView } from "@codemirror/view";
import { applySourceChanges, projectNotation, type Edit, type SourceChange, type SourceEdit } from "./notation-structure";
import type { Pattern } from "./pattern-controls";

/** A source edit made by a pattern control, and the source it selects afterward. */
export type PatternEdit = Readonly<{ changes: readonly SourceChange[]; selection?: Readonly<{ from: number; to: number }> }>;

/**
 * Applies `edit`, whose positions are `offset` characters into the document, as
 * one undo step. Text already equal to its replacement is left alone, and an
 * edit that changes nothing only moves the selection.
 */
export function dispatchPatternEdit(view: EditorView, edit: PatternEdit, offset = 0): void {
  const changes = edit.changes
    .map(change => ({ from: change.from + offset, to: change.to + offset, insert: change.insert }))
    .filter(change => view.state.doc.sliceString(change.from, change.to) !== change.insert);
  const selection = edit.selection && { anchor: edit.selection.from + offset, head: edit.selection.to + offset };
  if (!changes.length) {
    if (selection) view.dispatch({ selection });
    return;
  }
  view.dispatch({
    changes, selection,
    annotations: [Transaction.userEvent.of("input.pattern"), isolateHistory.of("full")],
  });
  // Redo restores the selection recorded before the next selection change, so
  // record the edited source itself rather than a mapping of the old selection.
  if (selection) view.dispatch({ selection: view.state.selection });
}

/**
 * Applies an edit of the notation in `phrase`, or gives the reason it cannot
 * be applied. The editor refuses an edit whose result it could not show: it
 * could not change that back.
 */
export function applyNotationEdit(
  view: EditorView, phrase: Pick<Pattern, "contentFrom" | "contentTo" | "notationKind" | "names">, edit: Edit<SourceEdit>,
): string | null {
  if (!edit.ok) return edit.reason;
  const content = view.state.doc.sliceString(phrase.contentFrom, phrase.contentTo);
  const { error } = projectNotation(phrase.notationKind, applySourceChanges(content, edit.value.changes), phrase.names);
  if (error === null) dispatchPatternEdit(view, edit.value, phrase.contentFrom);
  return error;
}
