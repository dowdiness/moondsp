#!/usr/bin/env bash
#
# Audits moondsp package imports and public facade boundaries against the
# architectural dependency rules.
#
# This is intentionally explicit: MoonBit package manifests and generated public
# interfaces are the enforceable boundary. Additions to the package graph or
# public facade update this script.
#
# See docs/decisions/0015-graph-internal-boundaries-and-maintainability.md.

set -euo pipefail

violations=()

# Regenerate public interfaces before checking facade-level re-export rules.
moon info --quiet

repo_import_re='^dowdiness/moondsp(-[a-z]+)?($|/)'

# Prints "mode import_path" rows for moondsp imports in a moon.pkg file.
# Mode is prod/test/wbtest. The parser is deliberately small and matches the
# import-block shape used in this repo; if package syntax changes, update the
# script rather than falling back to auto-discovery.
manifest_imports() {
  local manifest=$1
  if [[ ! -f "$manifest" ]]; then
    return 0
  fi
  awk '
    function reset_block() {
      delete imports
      import_count = 0
      in_import = 0
      block_mode = "prod"
    }
    BEGIN { reset_block() }
    /^[[:space:]]*import[[:space:]]*\{/ {
      in_import = 1
      block_mode = "prod"
      next
    }
    in_import {
      line = $0
      while (match(line, /"[^"]+"/)) {
        value = substr(line, RSTART + 1, RLENGTH - 2)
        imports[++import_count] = value
        line = substr(line, RSTART + RLENGTH)
      }
      if ($0 ~ /\}/) {
        if ($0 ~ /for[[:space:]]+"test"/) {
          block_mode = "test"
        } else if ($0 ~ /for[[:space:]]+"wbtest"/) {
          block_mode = "wbtest"
        }
        for (i = 1; i <= import_count; i++) {
          print block_mode " " imports[i]
        }
        reset_block()
      }
    }
  ' "$manifest" | while read -r mode import_path; do
    if [[ "$import_path" =~ $repo_import_re ]]; then
      printf '%s %s\n' "$mode" "$import_path"
    fi
  done
}

check_manifest() {
  local manifest=$1
  local prod_allowed_re=$2
  local test_allowed_re=${3:-$prod_allowed_re}
  local wbtest_allowed_re=${4:-$test_allowed_re}
  local json_manifest="${manifest}.json"
  if [[ ! -f "$manifest" ]]; then
    if [[ -f "$json_manifest" ]]; then
      violations+=("$json_manifest exists, but this architecture check only parses moon.pkg; add a moon.pkg manifest or extend scripts/check-architecture-boundaries.sh")
    fi
    return 0
  fi
  if [[ -f "$json_manifest" ]]; then
    violations+=("$manifest and $json_manifest both exist; architecture boundary checks require one manifest format per package")
  fi
  while read -r mode import_path; do
    if [[ -z "${import_path:-}" ]]; then
      continue
    fi
    local allowed_re=$prod_allowed_re
    case "$mode" in
      test) allowed_re=$test_allowed_re ;;
      wbtest) allowed_re=$wbtest_allowed_re ;;
    esac
    if ! [[ "$import_path" =~ $allowed_re ]]; then
      violations+=("$manifest ($mode) imports $import_path")
    fi
  done < <(manifest_imports "$manifest")
}

# Public package dependency rules. These reflect the current layered package
# architecture plus the facade exceptions documented in ADR-0001 and ADR-0015.
# `control` is the closed control vocabulary (ADR-0020): a leaf that pattern,
# Mini, voice, and scheduler share; graph stays generic over its keys.
# `palette` holds sound vocabulary without pattern machinery; `score`
# builds events with controls using those sound types.
# `trig` is allocation-free scalar trigonometry (ADR-0027): a leaf below both
# dsp and Mini, so Mini's signals share the kernel without the DSP layers.
# `harmony` is pure musical vocabulary (pitch classes, chords, keys, voicings):
# below pattern, so chord notation and structural callers share it.
check_manifest \
  "moon.pkg" \
  '^(dowdiness/moondsp/(control|dsp|graph|identity|pitch|voice|engine))$' \
  '^(dowdiness/moondsp/(mini|pattern|render|score|song|time))$'
check_manifest "trig/moon.pkg" '^$'
check_manifest "pitch/moon.pkg" '^$'
check_manifest "dsp/moon.pkg" '^(dowdiness/moondsp/(pitch|trig))$'
check_manifest "identity/moon.pkg" '^$'
check_manifest "harmony/moon.pkg" '^(dowdiness/moondsp/pitch)$'
check_manifest "codec/wav/moon.pkg" '^$'
# The fixture generator for codec/wav's ffmpeg tests (ADR-0036) imports no
# moondsp package, so its expected values do not come from the code under test.
check_manifest "scripts/gen_wav_fixtures/moon.pkg" '^$'
check_manifest "codec/flac/moon.pkg" '^$'
# Likewise the generator of codec/flac's reference-encoder tests (ADR-0041).
check_manifest "scripts/gen_flac_fixtures/moon.pkg" '^$'
check_manifest "control/value/moon.pkg" '^$'
check_manifest "control/moon.pkg" '^(dowdiness/moondsp/control/value)$'
# `time` holds exact `Rational` musical time: a leaf below both `pattern` and
# `transport` so `transport` does not depend on `pattern`.
check_manifest "time/moon.pkg" '^$'
check_manifest "internal/clock_grid/moon.pkg" '^$'
check_manifest "internal/query_metrics/moon.pkg" '^(dowdiness/moondsp/time)$'
check_manifest "rhythm/moon.pkg" '^$'
check_manifest "random/moon.pkg" '^$'
check_manifest "meter/moon.pkg" '^dowdiness/moondsp/(internal/clock_grid|time)$'
# What stands where in a compiled score, for `song`, which writes it, and `core`, which
# plays it. It knows no time and no sound.
check_manifest "internal/score_program/layout/moon.pkg" '^dowdiness/moondsp/control$'
check_manifest "internal/score_program/internal/core/moon.pkg" '^dowdiness/moondsp/(control|internal/clock_grid|internal/score_program/layout|meter|random|time|trig)$'
check_manifest "internal/score_program/build/moon.pkg" '^dowdiness/moondsp/(control|internal/clock_grid|internal/score_program/internal/core|internal/score_program/layout|time)$'
# `read` wraps `core`'s `Controls`/`Schema` in `#valtype` facades whose method
# signatures name `@control.Control`, `@control.ControlValue`, and
# `@transport.Clock` (all already imported by `core`, adding no transitive edges).
check_manifest "internal/score_program/read/moon.pkg" '^dowdiness/moondsp/(control|internal/score_program/internal/core)$'
check_manifest \
  "pattern/moon.pkg" \
  '^(dowdiness/moondsp/(control|identity|internal/clock_grid|internal/query_metrics|random|rhythm|time))$'
check_manifest "palette/moon.pkg" '^(dowdiness/moondsp/(control|pitch))$'
# `score` imports leaf `rhythm` for `PatternExprKind::Euclid` and leaf `identity`
# so `PatternExpr` compiles and evaluates via `ScoreVM` without `mini`.
check_manifest "score/moon.pkg" '^(dowdiness/moondsp/(control|identity|internal/clock_grid|palette|pattern|random|rhythm|time))$' '' '^(dowdiness/moondsp/internal/query_metrics)$'
check_manifest \
  "timeline/moon.pkg" \
  '^(dowdiness/moondsp/(identity|pattern|score|time))$' \
  '^(dowdiness/moondsp/(identity|palette|pattern|score|time))$'
check_manifest \
  "song/moon.pkg" \
  '^(dowdiness/moondsp/(control|identity|internal/compiled_score|internal/score_program/(build|layout)|meter|palette|pattern|rhythm|score|time|timeline))$' \
  '' \
  '^(dowdiness/moondsp/internal/score_program/read)$'
check_manifest "internal/compiled_score/moon.pkg" '^dowdiness/moondsp/(control|identity|internal/score_program/build|palette|pattern)$'
check_manifest "mini/moon.pkg" '^(dowdiness/moondsp/(control|harmony|identity|meter|palette|pattern|pitch|rhythm|score|song|time|timeline))$' \
  '^(dowdiness/moondsp/(control|harmony|identity|internal/compiled_score|meter|palette|pattern|pitch|rhythm|score|song|time|timeline))$' \
  '^(dowdiness/moondsp/(internal/clock_grid|internal/compiled_score|internal/score_program/(build|fixture|layout|read)|transport))$'
check_manifest "graph/moon.pkg" '^(dowdiness/moondsp/(dsp|identity|pitch|graph/vocab|graph/internal/(model|template|runtime|staging)))$' \
  '^(dowdiness/moondsp/(dsp|identity|pitch|graph/vocab|graph/internal/(model|template|runtime|staging)))$'
# The graph vocabulary types, defined once and re-exported by the graph facade.
check_manifest "graph/vocab/moon.pkg" '^$'
check_manifest \
  "voice/moon.pkg" \
  '^(dowdiness/moondsp/(control/value|dsp|graph))$' \
  '^(dowdiness/moondsp/(control|control/value|dsp|graph|pitch))$'
# Shared lifecycle and primitive browser adapter; see docs/engine-architecture.md.
check_manifest "engine/moon.pkg" '^(dowdiness/moondsp/(dsp|graph|engine/lifecycle))$'
check_manifest "engine/lifecycle/moon.pkg" '^(dowdiness/moondsp/dsp)$'
# The musical transport: one clock and its sample conversions, and a step
# sequencer on it that needs no graph, voice pool, pattern, or scheduler. Above
# `time` (for `Rational`), below the scheduler and every embedded instrument.
check_manifest "transport/moon.pkg" '^dowdiness/moondsp/(internal/clock_grid|meter|time)$'
# Step grids reuse the clock and sound vocabulary; only conversion reads Mini.
check_manifest "step_score/moon.pkg" '^(dowdiness/moondsp/(meter|palette|time))$' '^(dowdiness/moondsp/(meter|palette|time|transport))$'
check_manifest "step_score/mini/moon.pkg" '^(dowdiness/moondsp/(control|meter|mini|palette|pattern|song|step_score|time))$' '^(dowdiness/moondsp/(control|meter|mini|palette|pattern|song|step_score|time|transport))$'
check_manifest "scheduler/moon.pkg" '^(dowdiness/moondsp|dowdiness/moondsp/(control|graph|identity|internal/port|internal/score_program/(session|read)|meter|palette|pattern|time|transport|voice))$' '^(dowdiness/moondsp|dowdiness/moondsp/(control|graph|identity|internal/port|internal/score_program/(session|read)|meter|palette|pattern|rhythm|time|transport|voice))$'
# The platform-free player (ADR-0029): prepares, accepts and renders scores for
# the browser host and offline renderers. It knows no browser or CLAP detail.
# `identity` names the source atom of each signal value it reports.
check_manifest "internal/master/moon.pkg" '^dowdiness/moondsp$'
check_manifest "internal/cuts/moon.pkg" '^dowdiness/moondsp/(meter|time)$' '^dowdiness/moondsp/(meter|time|transport)$'
# Pure sound/patch authoring extracted from `player/` (#825 Phase 0A).
# `sound_bank` owns the public sound/patch authoring types directly and marks
# score-text / player plumbing `#internal(sound_bank)` (warning externally,
# error under `--deny-warn`) so external modules can import and use `sound_bank`
# types directly without `internal/` alias errors.
check_manifest "sound_bank/moon.pkg" '^(dowdiness/moondsp|dowdiness/moondsp/(graph|palette))$'
check_manifest \
  "player/moon.pkg" \
  '^(dowdiness/moondsp|dowdiness/moondsp/(internal/cuts|internal/master|internal/port|internal/score_program/session/local|meter|palette|pattern|scheduler|song|sound_bank|time|transport))$' \
  '^(dowdiness/moondsp|dowdiness/moondsp/(identity|internal/cuts|internal/master|internal/port|internal/score_program/session/local|meter|mini|palette|pattern|scheduler|score|song|sound_bank|time|timeline|transport))$'
# ADR-0045: presets owns default store limits and installs PCM. Only the offline asset adapter decodes recordings.
check_manifest "presets/moon.pkg" '^(dowdiness/moondsp|dowdiness/moondsp/(instrument|palette|sound_bank))$'
# Sounds written above a score (ADR-0053, ADR-0056). It gives the sound bank
# patches, and names `control` for the range of a resonance, `palette` for
# the inputs that a score sets, `dsp` for a time without an end, and `pitch`
# for the note number of a pitch in hertz. Mini and player are not in
# production imports.
check_manifest \
  "instrument/moon.pkg" \
  '^(dowdiness/moondsp|dowdiness/moondsp/(control|dsp|palette|pitch|sound_bank))$' \
  '^(dowdiness/moondsp|dowdiness/moondsp/(control|dsp|mini|palette|pitch|player|presets|render|sound_bank))$'
# Reads such a text for Mini. All hosts share it.
check_manifest \
  "instrument/text/moon.pkg" \
  '^dowdiness/moondsp/(instrument|mini|palette|sound_bank)$' \
  '^(dowdiness/moondsp|dowdiness/moondsp/(instrument|mini|palette|pattern|presets|sound_bank|time))$'
# Any recording as PCM at the rate of its host, and the manifest of a project (ADR-0045).
# The channel choice belongs to the catalog. The decoder imports the
# vocabulary, keeping the catalog and manifest independent of the codecs.
check_manifest "codec/pcm/moon.pkg" '^dowdiness/moondsp/(codec/(flac|wav)|dsp|palette)$' '^(dowdiness/moondsp|dowdiness/moondsp/(codec/(flac|wav)|dsp|palette|presets))$'
check_manifest "sample_files/moon.pkg" '^dowdiness/moondsp/palette$' '^dowdiness/moondsp/(codec/wav|mini|palette|render)$'
check_manifest \
  "render/moon.pkg" \
  '^(dowdiness/moondsp|dowdiness/moondsp/(codec/(pcm|wav)|internal/cuts|meter|palette|player|presets|presets/recordings|scheduler|song|sound_bank|time))$' \
  '^(dowdiness/moondsp|dowdiness/moondsp/(meter|mini|palette|pattern|pitch|player|presets|scheduler|score|song|sound_bank|time|timeline|transport))$'
check_manifest \
  "browser/moon.pkg" \
  '^(dowdiness/moondsp|dowdiness/moondsp/(engine/lifecycle|graph|instrument/text|mini|palette|player|presets|sound_bank))$' \
  '^(dowdiness/moondsp|dowdiness/moondsp/(engine/lifecycle|graph|instrument/text|mini|palette|player|presets|render|sound_bank|time))$'
check_manifest "browser/probes/moon.pkg" '^(dowdiness/moondsp)$'
# The allocation probes render graphs and start notes on a voice pool from a
# control source (`voice_onsets`), so they reach control and voice as well,
# and sequence the graph-free step-hits demo on the transport.
check_manifest "scripts/render_allocations/moon.pkg" '^(dowdiness/moondsp/(control|dsp|rhythm|examples/step_hits|graph|meter|pitch|random|transport|voice))$'
# The graph-free step-hits demo: a transport sequencer driving one DSP voice.
check_manifest "examples/step_hits/moon.pkg" '^(dowdiness/moondsp/(dsp|meter|transport))$'
# Synth-only consumer verification (#825 Phase 0A): custom voice authoring and
# rendering with zero imports of `mini`, `player`, or `scheduler`.
check_manifest "examples/synth_only/moon.pkg" '^(dowdiness/moondsp|dowdiness/moondsp/(dsp|graph|palette|sound_bank|voice))$'
# Headless score/pattern event export verification (#825 Phase 0B): zero synth,
# DSP, sound_bank, presets, player, mini, or mutable transport imports.
check_manifest "examples/phrase_export/moon.pkg" '^(dowdiness/moondsp/(control|meter|palette|pattern|pitch|score|time))$'
# Mini-free playback & WAV rendering verification (#825 Phase 0C): programmatic
# Pattern/Timeline -> song -> player/render with zero mini or internal imports.
check_manifest "examples/playback/moon.pkg" '^(dowdiness/moondsp/(palette|pitch|player|render|score|song|timeline))$'
# The native probe of the transport and DSP hot-path operations, and of the
# #458 voice measured from `dsp`'s parts. Its bass line is made of
# `pitch`'s notes (#883).
check_manifest "scripts/native_render_allocations/moon.pkg" '^(dowdiness/moondsp/(dsp|meter|pattern|pitch|rhythm|random|score|scripts/float_study/hit_voice|time|transport))$'
# The #458 measurements' voice (docs/performance/float-study): `dsp` and no
# other moondsp package, so a board bench can copy it beside a copy of `dsp`.
check_manifest "scripts/float_study/hit_voice/moon.pkg" '^(dowdiness/moondsp/dsp)$'
# Its probes. The Sapling bench parts take the rest from stand-ins for
# Sapling's packages.
check_manifest "scripts/float_study/probe/moon.pkg" '^(dowdiness/moondsp/(dsp|scripts/float_study/hit_voice))$'
check_manifest "scripts/float_study/render_gap/moon.pkg" '^(dowdiness/moondsp/(dsp|scripts/float_study/hit_voice))$'
check_manifest "scripts/float_study/m33_count/moon.pkg" '^(dowdiness/moondsp/(dsp|scripts/float_study/hit_voice))$'
check_manifest \
  "scripts/float_study/sapling_parts/moon.pkg" \
  '^(dowdiness/moondsp/(dsp|scripts/float_study/(hit_voice|sapling_stub/(dsp|strike_voice))))$'
check_manifest "scripts/float_study/sapling_stub/dsp/moon.pkg" '^$'
check_manifest "scripts/float_study/sapling_stub/strike_voice/moon.pkg" '^$'
check_manifest "scripts/player_allocations/moon.pkg" '^(dowdiness/moondsp|dowdiness/moondsp/(identity|instrument|mini|pattern|player|presets|score|sound_bank))$'
check_manifest "cli/main/moon.pkg" '^(dowdiness/moondsp-cli)$'
# It reads the range of `--cycles` as a `Span` (ADR-0060).
check_manifest "cli/moon.pkg" '^(dowdiness/moondsp-cli/(check|render)|dowdiness/moondsp/(palette|presets/recordings|sample_files|time))$'
check_manifest "presets/recordings/moon.pkg" '^$'
check_manifest \
  "cli/render/moon.pkg" \
  '^(dowdiness/moondsp|dowdiness/moondsp-cli/(check|render/internal/plan)|dowdiness/moondsp/(codec/(flac|pcm|wav)|identity|meter|mini|palette|pitch|player|presets|render|time))$' \
  '^(dowdiness/moondsp|dowdiness/moondsp-cli/(check|render/internal/plan)|dowdiness/moondsp/(codec/(flac|pcm|wav)|identity|meter|mini|palette|pitch|player|presets|presets/recordings|render|sample_files|time))$'
check_manifest "cli/render/internal/plan/moon.pkg" '^(dowdiness/moondsp/(meter|mini|pattern|render|time|transport))$'
check_manifest "cli/check/moon.pkg" '^(dowdiness/moondsp|dowdiness/moondsp/(instrument/text|meter|mini|palette|player|presets|sample_files|song|scheduler|sound_bank|time))$'

# Future graph internals. Absent manifests are skipped. These rules are the
# migration guardrails: runtime internals must not import graph authoring,
# scheduler, browser, mini, song, pattern, identity, or the root facade.
check_manifest "graph/internal/model/moon.pkg" '^(dowdiness/moondsp/(dsp|graph/vocab))$'
check_manifest "graph/internal/template/moon.pkg" '^(dowdiness/moondsp/(dsp|graph/vocab|graph/internal/model))$'
check_manifest \
  "graph/internal/runtime/moon.pkg" \
  '^(dowdiness/moondsp/(dsp|graph/vocab|graph/internal/(model|template)))$' \
  '^(dowdiness/moondsp/(dsp|pitch|graph/vocab|graph/internal/(model|template)))$'
# The hot-swap crossfade computes its equal-power gains per sample with trig (ADR-0027).
check_manifest "graph/internal/staging/moon.pkg" '^(dowdiness/moondsp/(dsp|trig|graph/vocab|graph/internal/(model|template|runtime)))$'

# Scheduler and browser internals are intentionally looser for now than the
# graph rules. They document the facade-plus-internals direction without
# blocking current production code paths.

# Outside graph/, the vocabulary is reached only through the graph facade,
# which re-exports it, so no package outside graph/ may import graph/vocab.
while IFS= read -r manifest; do
  if manifest_imports "$manifest" | grep -E '^[a-z]+ dowdiness/moondsp/graph/vocab$' >/dev/null; then
    violations+=("$manifest imports dowdiness/moondsp/graph/vocab; import the graph facade instead")
  fi
done < <(find . \( -path './.*' -o -path ./graph -o -name _build -o -name .mooncakes -o -name node_modules \) -prune -o -name moon.pkg -print)

# Probes and measurement harnesses are evidence, not production: no production
# import outside scripts/ may reach them; tests may.
while IFS= read -r manifest; do
  case "$manifest" in
    ./scripts/*) continue ;;
  esac
  if manifest_imports "$manifest" | grep -E '^prod dowdiness/moondsp/scripts/' >/dev/null; then
    violations+=("$manifest imports a package under scripts/; probes and harnesses are not production code")
  fi
done < <(find . \( -path './.*' -o -name _build -o -name .mooncakes -o -name node_modules \) -prune -o -name moon.pkg -print)

# ADR-0036, ADR-0041, ADR-0045: codecs, sample preparation and rendering are
# offline only. No audio-path package may import them in production code, even
# if one of the allowlists above is later widened; their tests may.
while IFS= read -r manifest; do
  if manifest_imports "$manifest" | grep -E '^prod dowdiness/moondsp/internal/score_program/build$' >/dev/null; then
    violations+=("$manifest imports score_program/build on the playback side")
  fi
  for codec in codec/wav codec/flac codec/pcm presets/recordings sample_files render; do
    # grep without -q reads all its input; with -q and pipefail, the SIGPIPE it
    # sends manifest_imports would hide a match that is not the last import.
    if manifest_imports "$manifest" | grep -x "prod dowdiness/moondsp/$codec" >/dev/null; then
      violations+=("$manifest imports dowdiness/moondsp/$codec, which is offline only")
    fi
  done
# `browser/authoring` runs beside the page and reads sound files there.
done < <(find dsp graph voice scheduler transport engine sound_bank player presets browser clap \
  -path browser/authoring -prune -o -name moon.pkg -print)

# ADR-0048. Where a performance ends is said when it starts, so no public function
# ends the one that a caller plays. The cursor of a recording stays internal too.
for api in render/pkg.generated.mbti player/pkg.generated.mbti scheduler/pkg.generated.mbti; do
  while IFS= read -r line; do
    violations+=("$api exposes an internal recording operation: $line")
  done < <(grep -E '^pub (async )?fn.*(@cuts\.|finish_score)' "$api")
done

# The programs outside the library's module use what it marks `#internal` only to send a
# compiled score from one of their instances to another, which has no public form.
internal_uses=$(git grep -n --untracked -o -E 'alert_[a-z_]+' -- cli browser clap examples ':!*.md' \
  | sed -E 's/:[0-9]+:/ /' | sort -u)
expected_uses='browser/authoring/authoring.mbt alert_two_instances
browser/authoring/authoring_wbtest.mbt alert_score_compilation
browser/authoring/authoring_wbtest.mbt alert_two_instances
browser/authoring/heading.mbt alert_sound_bank
browser/playback_host_wbtest.mbt alert_two_instances
browser/score_host.mbt alert_two_instances'
# `comm` and not `diff`, whose status for a difference would end this script unheard.
while IFS= read -r use; do
  [[ -z "$use" ]] || violations+=("${use% *} allows itself ${use##* }: use the public API, or list it here")
done < <(comm -13 <(echo "$expected_uses" | LC_ALL=C sort) <(echo "$internal_uses" | LC_ALL=C sort))
while IFS= read -r use; do
  [[ -z "$use" ]] || violations+=("${use% *} no longer has ${use##* }: take it off the list")
done < <(comm -23 <(echo "$expected_uses" | LC_ALL=C sort) <(echo "$internal_uses" | LC_ALL=C sort))

# Graph is not a secondary DSP facade. It may expose graph APIs whose signatures
# mention @dsp types, but it must not publicly re-export DSP package types,
# traits, or helper functions. The root dowdiness/moondsp facade remains the
# intended combined public surface.
declare -A dsp_public_values=()
if [[ -f "dsp/pkg.generated.mbti" ]]; then
  while IFS= read -r name; do
    if [[ -n "$name" ]]; then
      dsp_public_values["$name"]=1
    fi
  done < <(
    awk '
      /^\/\/ Values/ { in_values = 1; next }
      /^\/\/ / && in_values { exit }
      in_values && /^pub fn/ {
        line = $0
        sub(/^pub fn(\[[^]]+\])?[[:space:]]+/, "", line)
        sub(/\(.*/, "", line)
        print line
      }
    ' "dsp/pkg.generated.mbti"
  )
fi

if [[ -f "graph/pkg.generated.mbti" ]]; then
  while IFS= read -r line; do
    if [[ "$line" =~ ^pub[[:space:]]using[[:space:]]@dsp ]]; then
      violations+=("graph/pkg.generated.mbti re-exports DSP through graph: $line")
    fi
    if [[ "$line" =~ ^pub[[:space:]]fn ]]; then
      graph_fn=$(echo "$line" | sed -E 's/^pub fn(\[[^]]+\])?[[:space:]]+//; s/\(.*$//')
      if [[ "$graph_fn" != *::* && -n "${dsp_public_values[$graph_fn]:-}" ]]; then
        violations+=("graph/pkg.generated.mbti re-exports DSP helper through graph: $line")
      fi
    fi
  done < "graph/pkg.generated.mbti"
fi

if [[ ${#violations[@]} -gt 0 ]]; then
  echo "ERROR: architecture boundary violations:"
  printf '  %s\n' "${violations[@]}"
  echo ""
  echo "Either remove the dependency/public-surface leak or update this script"
  echo "together with the ADR/design rationale that makes the edge intentional."
  exit 1
fi

echo "OK: architecture boundaries match rules."
