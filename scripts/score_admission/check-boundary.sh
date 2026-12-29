#!/usr/bin/env bash
set -euo pipefail

moon run browser/warmup_note --target js --release | moonfmt - |
  diff -u internal/score_program/internal/core/warmup_note.generated.mbt -

for target in wasm wasm-gc js; do
  moon check --target "$target" --quiet
  python3 scripts/score_admission/check-imports.py "_build/$target/debug/check/packages.json"
done

if grep -nE "internal/score_program|@(core|build|read)\.(Program|ScoreMatch)" {mini,scheduler,player}/pkg.generated.mbti; then
  echo "score implementation escaped its facade" >&2
  exit 1
fi

# Test the compiler's actual visibility rules in a disposable module.
mkdir -p .amp/in/orb-backup
root=$(mktemp -d "$PWD/.amp/in/orb-backup/score-boundary.XXXXXXXX")
trap 'rm -rf "$root"' EXIT
mkdir -p "$root/client/probe"
cp -R moon.mod moon.pkg ./*.mbt internal control dsp engine rhythm graph identity instrument mini pattern pitch player random scheduler score song sound_bank sounds time transport trig voice harmony codec render step_score "$root/client/"
ln -s "$PWD/.mooncakes" "$root/client/.mooncakes"
cat > "$root/client/probe/moon.pkg" <<'PKG'
import {
  "dowdiness/moondsp/player",
  "dowdiness/moondsp/scheduler",
  "dowdiness/moondsp/transport",
  "dowdiness/moondsp/internal/score_program/session/local" @compiler,
  "dowdiness/moondsp/internal/score_program/session",
  "dowdiness/moondsp/mini",
}
PKG
probe() {
  cat > "$root/client/probe/probe.mbt" <<MBT
pub fn probe(player : @player.Player, cue : @player.Cue, play : @scheduler.ExecutableScore, fast : @transport.Tempo, owner : @scheduler.PatternScheduler, input : @mini.PreparedScore, session : @session.Session) -> Unit raise {
  ignore(player); ignore(cue); ignore(play); ignore(fast); ignore(session)
  let (score, _, _) = @compiler.compile(owner, input, sounds=[])
  ignore(score.at(fast, places=@scheduler.no_places))
  $1
}
MBT
  if moon -C "$root/client" check probe > "$root/result" 2>&1; then
    [[ $# == 1 ]] || { echo "Unexpected access: $1" >&2; exit 1; }
  else
    [[ $# == 2 ]] && grep -Eq "$2" "$root/result" || { cat "$root/result" >&2; exit 1; }
  fi
}
probe 'cue.start(); play.with_tempo(fast).prepare().start()'
probe 'ignore(@compiler.compile(owner, input, x => x, sounds=[]))' 'requires 2 positional arguments'
probe 'ignore(score.0)' 'wanted +: tuple'
probe 'ignore(@session.profile(@session.destination(owner, session)))' 'Value profile not found'
probe 'ignore(@session.bind(@session.destination(owner, session), score, input))' 'Value bind not found'
probe 'ignore(@scheduler.destination(owner))' 'requires 2 arguments'
probe 'ignore(player.cue(cue.score()))' 'no method cue'
probe 'ignore(cue.start(player))' 'requires 1 argument|requires 0 argument'
probe 'ignore({ ..play, tempo: fast })' 'Cannot create values|private field'
probe 'ignore(play.source)' 'no field source|private field|not accessible|not visible'
probe 'play.restart(fast)' 'requires 1 argument|requires 0 argument'
probe 'cue.score().restart()' 'no method restart'
probe 'ignore(player.scheduler)' 'abstract type'
probe 'ignore(@player.Selected(playback=play))' 'not found|private|cannot be created|not visible|read-only'
mkdir -p "$root/internal" "$root/scheduler"
cp -R internal/score_program "$root/internal/"
rm -r "$root/internal/score_program/"{exercise,session}
cp -R internal/clock_grid "$root/internal/"
cp -R control random time transport trig "$root/"
# The fixture compiles production packages only, without the test dependency.
find "$root" -name moon.pkg -exec sed -i '/moonbitlang\/quickcheck/d' {} +
printf 'name = "dowdiness/moondsp"\nversion = "0.1.0"\n' > "$root/moon.mod"
cd "$root"
base=dowdiness/moondsp/internal/score_program
printf 'import { "%s/build", "%s/read" }\n' "$base" "$base" > scheduler/moon.pkg
echo 'pub fn pass(p : @build.Program) -> Double { @read.tempo(p).bpm() }' > scheduler/probe.mbt
moon check scheduler

refuse() {
  printf '%s\n' "$1" > scheduler/probe.mbt
  if moon check scheduler >diagnostic 2>&1; then
    echo "unexpected access: $1" >&2
    exit 1
  fi
  grep -Eq "$2" diagnostic || { cat diagnostic >&2; exit 1; }
}
printf 'import { "%s/read" }\n' "$base" > scheduler/moon.pkg
refuse 'pub fn forge() -> @read.Program { { image: [], prefix: 0 } }' 'no record definition|not a struct|Cannot create values'
refuse 'pub fn leak(p : @read.Program) -> FixedArray[Int] { p.image }' 'no field image|not a struct'
refuse 'pub fn build() -> @read.Program { @read.seal([], 0) }' 'Value seal not found'
refuse 'pub fn compare(p : @read.Program) -> Unit { ignore(@read.compare_scores(p, p)) }' 'Value compare_scores not found'
refuse 'pub fn extract(f : @read.Follower) -> @read.Material { @read.material(f, 0) }' 'Type Mismatch'
refuse 'pub fn leak(f : @read.Follower) -> FixedArray[Int] { f.image }' 'no field image|not a struct'
refuse 'pub fn install(r : @read.Performance, p : @read.Program) -> Unit { @read.restart(r,p) }' 'Value restart not found'
refuse 'pub fn widen(r : @read.Performance) -> Unit { ignore(@read.begin_window(r,129)) }' 'requires 1 positional argument'
refuse 'pub fn widen(r : @read.Performance) -> Unit { ignore(@read.begin_window(r,up_to=129)) }' 'Type Mismatch'
refuse 'pub fn cursor() -> Unit { ignore(@read.cursor()) }' 'Value cursor not found'
printf 'import { "%s/internal/core" }\n' "$base" > scheduler/moon.pkg
refuse 'pub fn leak(p : @core.Program) -> Double { @core.tempo(p) }' 'internal visibility rules'
