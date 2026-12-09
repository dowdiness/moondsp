#!/usr/bin/env bash
#
# Audits public .mbti files for `Array[Node]`. Graphs cross the public
# boundary only as a `Patch` (named nodes);
# a bare node array would bring back position-addressed authoring.

set -euo pipefail

# Regenerate .mbti files
moon info >/dev/null

# The optional `@graph.` prefix matches cross-package references.
DSPN='Array\[(@graph\.)?Node\]'

# Public mbti files audited by this script. The list is intentionally
# explicit (not auto-discovered): adding a public package is a deliberate
# architectural decision, and updating this list is the audit trail that
# proves the decision was reviewed against ADR-0010.
FILES=(
  "graph/pkg.generated.mbti"
  "voice/pkg.generated.mbti"
  "pkg.generated.mbti"
)

violations=()
for file in "${FILES[@]}"; do
  if [[ ! -f "$file" ]]; then
    continue
  fi
  while IFS= read -r line; do
    violations+=("$file: $line")
  done < <(grep -E "${DSPN}" "$file" || true)
done

if [[ ${#violations[@]} -gt 0 ]]; then
  echo "ERROR: public Array[Node] entries; take a Patch instead:"
  printf '  %s\n' "${violations[@]}"
  exit 1
fi

echo "OK: no public Array[Node] entries."
