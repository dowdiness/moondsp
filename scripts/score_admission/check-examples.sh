#!/usr/bin/env bash
set -euo pipefail

# Use the shipped sources directly without exposing the private score image.
test_file=$(mktemp --suffix=_wbtest.mbt mini/score_examples_XXXXXXXX)
trap 'rm -f "$test_file"' EXIT
for file in examples/*.mini; do
  cat <<EOF
///|
test "$file" {
  let text = $(jq -Rs . < "$file")
  let score = check_program(text)
  for hz in [44100,96000,192000,384000] {
    let window = @pattern.QueryWindow::from_span(@time.Rational(128000000L,240000L*hz.to_int64())).unwrap()
    ignore(finish_score(PlaybackInput::text(text),window~,hz~))
  }
  let c = score.cost
  println("$file words=\{score.words.length()} compare=\{score.comparison} node_visits=\{c.node_visits} note_visits=\{c.note_visits} notes=\{c.notes} notes_made=\{c.notes_made} reads=\{c.reads} depth=\{c.depth}")
}
EOF
done > "$test_file"
moon test "$test_file" --deny-warn "$@"
