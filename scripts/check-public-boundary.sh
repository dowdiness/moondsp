#!/usr/bin/env bash
#
# Audits public .mbti files for:
# 1. `Array[Node]` — graphs cross the public boundary only as a `Patch` (ADR-0010).
# 2. Tiered consumer-API naming rules (#825):
#    - Strictly disallowed everywhere: `Manager`, `Helper`.
#    - Keep out of general consumer API (explicit transition allowlist only):
#      `Prepared*`, `prepare_*`, `Admission*`, `Executable*`, `Compiled*`.

set -euo pipefail

# Regenerate .mbti files
moon info >/dev/null

# The optional `@graph.` prefix matches cross-package references.
DSPN='Array\[(@graph\.)?Node\]'

# Public mbti files audited for Array[Node] (ADR-0010).
PATCH_BOUNDARY_FILES=(
  "graph/pkg.generated.mbti"
  "voice/pkg.generated.mbti"
  "pkg.generated.mbti"
)

# Public library mbti files audited for consumer-API naming (#825).
PUBLIC_MBTI_FILES=(
  "pkg.generated.mbti"
  "dsp/pkg.generated.mbti"
  "graph/pkg.generated.mbti"
  "voice/pkg.generated.mbti"
  "engine/pkg.generated.mbti"
  "sound_bank/pkg.generated.mbti"
  "presets/pkg.generated.mbti"
  "instrument/pkg.generated.mbti"
  "palette/pkg.generated.mbti"
  "pitch/pkg.generated.mbti"
  "harmony/pkg.generated.mbti"
  "rhythm/pkg.generated.mbti"
  "time/pkg.generated.mbti"
  "meter/pkg.generated.mbti"
  "control/pkg.generated.mbti"
  "identity/pkg.generated.mbti"
  "pattern/pkg.generated.mbti"
  "score/pkg.generated.mbti"
  "timeline/pkg.generated.mbti"
  "song/pkg.generated.mbti"
  "transport/pkg.generated.mbti"
  "scheduler/pkg.generated.mbti"
  "player/pkg.generated.mbti"
  "render/pkg.generated.mbti"
  "mini/pkg.generated.mbti"
)

# Check 1: No public Array[Node] entries.
patch_violations=()
for file in "${PATCH_BOUNDARY_FILES[@]}"; do
  if [[ ! -f "$file" ]]; then
    continue
  fi
  while IFS= read -r line; do
    patch_violations+=("$file: $line")
  done < <(grep -E "${DSPN}" "$file" || true)
done

if [[ ${#patch_violations[@]} -gt 0 ]]; then
  echo "ERROR: public Array[Node] entries; take a Patch instead:"
  printf '  %s\n' "${patch_violations[@]}"
  exit 1
fi

# Check 2: Tiered public-API naming rules (#825).
# Strictly banned vague nouns anywhere in public .mbti declarations:
BANNED_VAGUE_RE='\b[A-Za-z0-9_]*(Manager|Helper)[A-Za-z0-9_]*\b'
# Plumbing/implementation-shaped names kept out of general consumer API:
DISCOURAGED_PLUMBING_RE='\b([A-Za-z0-9_]*(Prepared|Admission|Executable|Compiled)[A-Za-z0-9_]*|prepare_[a-z0-9_]+)\b'

is_allowlisted_naming() {
  local file=$1
  local line=$2
  case "$file" in
    # Marked #internal(scheduler); kept out of root facade pkg.generated.mbti.
    "voice/pkg.generated.mbti")
      [[ "$line" == *"PreparedPatch"* || "$line" == *"VoicePool::prepare_patch"* ]] && return 0
      ;;
    # PlaybackBudget::CompiledSize is an explicit domain budget variant.
    "song/pkg.generated.mbti")
      [[ "$line" =~ ^[[:space:]]*CompiledSize$ ]] && return 0
      ;;
    # Scheduler runtime contract (not a general consumer facade).
    "scheduler/pkg.generated.mbti")
      [[ "$line" == *"ExecutableScore"* ]] && return 0
      ;;
    # Transition allowlist for Phase 1 follow-up / Phase 2.
    "player/pkg.generated.mbti"|"render/pkg.generated.mbti")
      [[ "$line" == *"AdmissionError"* ]] && return 0
      ;;
    "mini/pkg.generated.mbti")
      [[ "$line" == *"Draft::prepare_playback"* ]] && return 0
      ;;
  esac
  return 1
}

naming_violations=()
for file in "${PUBLIC_MBTI_FILES[@]}"; do
  if [[ ! -f "$file" ]]; then
    continue
  fi
  while IFS= read -r line; do
    if [[ "$line" == //* ]]; then
      continue
    fi
    if [[ "$line" =~ $BANNED_VAGUE_RE ]]; then
      naming_violations+=("$file (banned vague noun): $line")
    elif [[ "$line" =~ $DISCOURAGED_PLUMBING_RE ]]; then
      if ! is_allowlisted_naming "$file" "$line"; then
        naming_violations+=("$file (plumbing name in public API): $line")
      fi
    fi
  done < "$file"
done

if [[ ${#naming_violations[@]} -gt 0 ]]; then
  echo "ERROR: disallowed public API names in .mbti (#825):"
  printf '  %s\n' "${naming_violations[@]}"
  exit 1
fi

echo "OK: public .mbti boundaries and naming rules match."
