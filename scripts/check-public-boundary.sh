#!/usr/bin/env bash
#
# Audits public .mbti files for:
# 1. `Array[Node]` — graphs cross the public boundary only as a `Patch` (ADR-0010).
# 2. Tiered consumer-API naming rules (#825), checked per identifier:
#    - Strictly disallowed everywhere: `Manager`, `Helper`, `Data`.
#    - Keep out of general consumer API (explicit per-identifier transition
#      allowlist only): `prepare`, `prepare_*`, `Prepared*`, `Admission*`,
#      `Executable*`, `Compiled*`.

set -euo pipefail

# Regenerate .mbti files
moon info >/dev/null

python3 - << 'EOF'
import re
import sys
from pathlib import Path

PATCH_BOUNDARY_FILES = [
    "graph/pkg.generated.mbti",
    "voice/pkg.generated.mbti",
    "pkg.generated.mbti",
]

PUBLIC_MBTI_FILES = [
    "pkg.generated.mbti",
    "dsp/pkg.generated.mbti",
    "graph/pkg.generated.mbti",
    "voice/pkg.generated.mbti",
    "engine/pkg.generated.mbti",
    "sound_bank/pkg.generated.mbti",
    "presets/pkg.generated.mbti",
    "instrument/pkg.generated.mbti",
    "palette/pkg.generated.mbti",
    "pitch/pkg.generated.mbti",
    "harmony/pkg.generated.mbti",
    "rhythm/pkg.generated.mbti",
    "time/pkg.generated.mbti",
    "meter/pkg.generated.mbti",
    "control/pkg.generated.mbti",
    "identity/pkg.generated.mbti",
    "pattern/pkg.generated.mbti",
    "score/pkg.generated.mbti",
    "timeline/pkg.generated.mbti",
    "song/pkg.generated.mbti",
    "transport/pkg.generated.mbti",
    "scheduler/pkg.generated.mbti",
    "player/pkg.generated.mbti",
    "render/pkg.generated.mbti",
    "mini/pkg.generated.mbti",
]

# The optional `@graph.` prefix matches cross-package references.
ARRAY_NODE_RE = re.compile(r"Array\[(@graph\.)?Node\]")

# Extract qualified (`Type::method`) or unqualified identifiers.
IDENT_RE = re.compile(r"[A-Za-z_][A-Za-z0-9_]*(?:::[A-Za-z_][A-Za-z0-9_]*)?")

# Strictly banned vague nouns anywhere in public .mbti declarations:
BANNED_VAGUE_RE = re.compile(r"(Manager|Helper|Data)")

# Plumbing/implementation-shaped names kept out of general consumer API:
DISCOURAGED_PLUMBING_RE = re.compile(
    r"(Prepared|Admission|Executable|Compiled)|(^|::|_)prepare($|_)"
)

# Explicit per-identifier transition allowlist (never whole-line matching).
ALLOWLISTED_IDENTIFIERS: dict[str, set[str]] = {
    # Marked #internal(scheduler); kept out of root facade pkg.generated.mbti.
    "voice/pkg.generated.mbti": {
        "PreparedPatch",
        "PreparedPatch::install",
        "VoicePool::prepare_patch",
    },
    # PlaybackBudget::CompiledSize is an explicit domain budget variant.
    "song/pkg.generated.mbti": {
        "CompiledSize",
    },
    # Scheduler runtime contract (transition allowlist).
    "scheduler/pkg.generated.mbti": {
        "ExecutableScore",
        "ExecutableScore::capture_end",
        "ExecutableScore::prepare",
        "ExecutableScore::restart",
        "ExecutableScore::tempo",
        "ExecutableScore::with_tempo",
    },
    # Transition allowlist for Phase 1 follow-up / Phase 2.
    "player/pkg.generated.mbti": {
        "AdmissionError",
    },
    "render/pkg.generated.mbti": {
        "AdmissionError",
    },
    "mini/pkg.generated.mbti": {
        "Draft::prepare_playback",
    },
}


def check_naming_text(file_key: str, text: str) -> list[str]:
    violations: list[str] = []
    allowed = ALLOWLISTED_IDENTIFIERS.get(file_key, set())
    for line in text.splitlines():
        stripped = line.strip()
        if not stripped or stripped.startswith("//"):
            continue
        for match in IDENT_RE.finditer(stripped):
            ident = match.group(0)
            if BANNED_VAGUE_RE.search(ident):
                violations.append(
                    f"{file_key} (banned vague noun `{ident}`): {stripped}"
                )
            elif DISCOURAGED_PLUMBING_RE.search(ident):
                if ident not in allowed:
                    violations.append(
                        f"{file_key} (plumbing name `{ident}`): {stripped}"
                    )
    return violations


def run_self_tests() -> None:
    # Regression tests for naming rules and per-identifier allowlisting.
    must_reject = [
        ("player/pkg.generated.mbti", "pub fn prepare() -> Unit"),
        ("player/pkg.generated.mbti", "pub type Data"),
        ("player/pkg.generated.mbti", "pub struct AudioData {}"),
        ("player/pkg.generated.mbti", "pub fn prepare_song() -> Unit"),
        ("player/pkg.generated.mbti", "pub type SoundManager"),
        ("player/pkg.generated.mbti", "pub type NoteHelper"),
        # Allowlisted identifier on the same line must NOT allow another banned name:
        ("player/pkg.generated.mbti", "pub fn prepare_song() -> AdmissionError"),
        ("player/pkg.generated.mbti", "pub fn prepare() -> AdmissionError"),
        ("scheduler/pkg.generated.mbti", "pub fn ExecutableScore::prepare_extra(Self) -> Unit"),
        ("voice/pkg.generated.mbti", "pub fn VoicePool::prepare_other(Self) -> PreparedPatch"),
    ]
    for file_key, snippet in must_reject:
        found = check_naming_text(file_key, snippet)
        if not found:
            raise AssertionError(
                f"self-test failed: expected rejection for {file_key}: {snippet}"
            )

    must_allow = [
        ("player/pkg.generated.mbti", "pub suberror AdmissionError {"),
        ("scheduler/pkg.generated.mbti", "pub fn ExecutableScore::prepare(Self, between? : () -> Unit) -> Exchange"),
        ("voice/pkg.generated.mbti", "pub fn[K : Eq] VoicePool::prepare_patch(Self[K], @graph.Patch[K]) -> PreparedPatch[K]"),
        ("song/pkg.generated.mbti", "  CompiledSize"),
        ("mini/pkg.generated.mbti", "pub fn Draft::prepare_playback(Self) -> Result[PlaybackInput, DraftDiagnostic]"),
        ("player/pkg.generated.mbti", "// pub fn prepare() -> Data"),
    ]
    for file_key, snippet in must_allow:
        found = check_naming_text(file_key, snippet)
        if found:
            raise AssertionError(
                f"self-test failed: unexpected rejection for {file_key}: {snippet} -> {found}"
            )


run_self_tests()

# Check 1: No public Array[Node] entries.
patch_violations: list[str] = []
for file_key in PATCH_BOUNDARY_FILES:
    path = Path(file_key)
    if not path.exists():
        continue
    for line in path.read_text().splitlines():
        if ARRAY_NODE_RE.search(line):
            patch_violations.append(f"{file_key}: {line}")

if patch_violations:
    print("ERROR: public Array[Node] entries; take a Patch instead:")
    for item in patch_violations:
        print(f"  {item}")
    sys.exit(1)

# Check 2: Per-identifier tiered public-API naming rules (#825).
naming_violations: list[str] = []
for file_key in PUBLIC_MBTI_FILES:
    path = Path(file_key)
    if not path.exists():
        continue
    naming_violations.extend(check_naming_text(file_key, path.read_text()))

if naming_violations:
    print("ERROR: disallowed public API names in .mbti (#825):")
    for item in naming_violations:
        print(f"  {item}")
    sys.exit(1)

print("OK: public .mbti boundaries and naming rules match.")
EOF
