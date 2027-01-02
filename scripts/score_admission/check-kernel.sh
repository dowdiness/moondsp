#!/usr/bin/env bash
set -euo pipefail
mkdir -p .amp/in/orb-backup
work=$(mktemp -d "$PWD/.amp/in/orb-backup/score-kernel.XXXXXXXX")
fixture=$(mktemp --suffix=_wbtest.mbt mini/score_kernel_XXXXXXXX)
trap 'rm -rf "$work"; rm -f "$fixture"' EXIT
mkdir -p "$work/internal" "$work/internal/score_program/play"
cp -R internal/score_program internal/clock_grid "$work/internal/"
rm -r "$work/internal/score_program/"{exercise,session}
cp -R control meter random time trig "$work/"
find "$work" -name moon.pkg -exec sed -i '/moonbitlang\/quickcheck/d' {} +
printf 'name = "dowdiness/moondsp"\nversion = "0.1.0"\n' > "$work/moon.mod"
# Exercise the real writer without exposing its private output in Mini's API.
cat > "$fixture" <<'MBT'
///|
test "export kernel fixture" {
  for (name, source) in [("a", "note(\"60\").fadeIn(2).rev()"), ("b", "note(\"62\").gain(\"0.5 1\")"), ("split", "note(\"60 64\").ply(64).rev()")] {
    let s = finish_score(PlaybackInput::text(source))
    let words = [for x in s.words => x.to_string()].join(",")
    println("let \{name} : @build.Program = @build.seal([\{words}],\{@read.playable_words(s.program)})")
  }
}
MBT
moon test "$fixture" > "$work/data" || { cat "$work/data"; exit 1; }
grep '^let ' "$work/data" > "$work/internal/score_program/play/scores.mbt"
rm "$work"/internal/score_program/internal/core/*_wbtest.mbt
cat > "$work/internal/score_program/play/moon.pkg" <<'PKG'
import {
  "dowdiness/moondsp/internal/score_program/build",
  "dowdiness/moondsp/internal/score_program/internal/core",
  "dowdiness/moondsp/internal/score_program/read",
  "dowdiness/moondsp/control",
  "dowdiness/moondsp/meter",
}
pkgtype(kind: "foreign_library")
PKG
cat > "$work/internal/score_program/play/probe.mbt" <<'MBT'
let tempo : @meter.Tempo = try! @meter.Tempo(120.0)
let grid : @meter.TickGrid = @meter.TickGrid(try! @meter.SampleRate(48000.0))
let run : @read.Performance = @core.performance(grid,try! @meter.BlockFrames(128))
let step_ticks : Int64 = grid.block_ticks(try! @meter.BlockFrames(128), tempo)
let ab : @read.ScoreMatch = @build.compare_scores(a,b)
let ba : @read.ScoreMatch = @build.compare_scores(b,a)
let q : @read.ScoreQuery = @read.notes(run)
let span : @read.Span = @read.span()
let reader : @read.ControlReader = @read.control_reader()
let onset_controls : @read.Controls = @read.Controls()
let follow_controls : @read.Controls = @read.Controls()
let carry : @read.Follower = @read.follower()
let voice : @read.Follower = @read.follower()
let keys : ReadOnlyArray[@control.Control] = [Gain,Pan]
let pool : @read.Reservation = @read.reservation(128)

/// The first time that a score is the largest yet, it is given room.
#export_name("make_room")
pub fn make_room() -> Unit {
  for score in [a, b, split] { @core.restart(run,score) }
}

/// Rows of one block after another of notes that are split.
#export_name("split_notes")
pub fn split_notes(n : Int) -> Int {
  let mut tick = 0L
  @core.restart(run,split)
  let mut total = 0
  for _ in 0..<n {
    if @read.begin_block(run, tick, tempo) is Exhausted { abort("clock exhausted") }
    while @read.next_member(run) { total += @read.note_count(q) }
    tick += step_ticks
  }
  total
}

#export_name("exercise")
pub fn exercise(n : Int) -> Double {
  @core.restart(run,a)
  let mut total = 0.0
  for i in 0..<n {
    let tick96k = 96000L * tempo.milli_bpm().to_int64()
    if !@core.replace(run, if i%2 == 0 { ab } else { ba }, tick96k) { abort("unexpected refusal") }
    if @read.begin_block(run, tick96k, tempo) is Exhausted { abort("clock exhausted") }
    while @read.next_member(run) {
      if !@read.is_onset(q,0) { abort("missing onset") }
      if @read.project_span(q,0,span) is Exhausted || @read.start_tick(span) != 11520000000L || @read.finish_tick(span) != 23040000000L { abort("incorrect span") }
      @read.follow_note(carry,q,0,keys)
      onset_controls.read_onset(reader,q,0)
      total += onset_controls[Gain].unwrap_or(-1.0)
    }
    @read.transfer(carry,voice)
    @read.reserve_future(pool,0)
    @read.reserve_follower(pool,voice)
    total += @read.reserved_reads(pool).to_double()
    let tick144k = 144000L * tempo.milli_bpm().to_int64()
    ignore(follow_controls.read_follow(voice,reader,tick144k))
    total += follow_controls[Gain].unwrap_or(-1.0)
    @read.retire(voice)
  }
  total
}
MBT
(cd "$work" && moon build internal/score_program/play --target wasm-gc --release)
wasm="$work/_build/wasm-gc/release/build/internal/score_program/play/play.wasm"
moon-wasm-opt --all-features -S "$wasm" -o "$work/base.wat" 2>/dev/null
python3 scripts/instrument-wasm-allocations.py "$work/base.wat" "$work/count.wat"
moon-wasm-opt --all-features "$work/count.wat" -o "$work/count.wasm" 2>/dev/null
node --experimental-wasm-custom-descriptors --input-type=module - "$wasm" "$work/count.wasm" <<'JS'
import fs from 'node:fs';
import assert from 'node:assert/strict';
const results = [];
for (const path of process.argv.slice(2)) {
  const {instance:{exports:e}} = await WebAssembly.instantiate(fs.readFileSync(path), {spectest:{print_char(){}}});
  const counters = Object.entries(e).filter(([k])=>k.startsWith('alloc:'));
  if (results.length) assert.ok(counters.length > 0);
  e.make_room();
  // Else the counters would not see an allocation either.
  if (results.length) assert.ok(counters.some(([,c])=>c.value));
  for (const [,counter] of counters) counter.value = 0n;
  results.push(e.exercise(1000));
  // Per pair: steps cost 4, gain 0.5 then 1; reflected ramp costs 3,
  // gain 0 then 0.25. Each swap restarts age at the nonzero cut.
  assert.equal(results.at(-1), 500 * (4 + 0.5 + 1 + 3 + 0.25));
  // 750 blocks are one cycle. Of the 127 boundaries between its 128 copies,
  // only the middle one falls between two blocks. Each other adds a row.
  assert.equal(e.split_notes(750), 750 + 126);
  const sites = counters.filter(([,c])=>c.value).map(([k,c])=>[k,Number(c.value)]);
  assert.deepEqual(sites, []);
}
console.log('1000 packed swaps, split notes, queries, transfers and follower reads: zero Wasm-GC constructions');
JS

sed -i 's/foreign_library/executable/' "$work/internal/score_program/play/moon.pkg"
sed -i '/^#export_name/d' "$work/internal/score_program/play/probe.mbt"
echo 'fn main { println(exercise(1000)) }' >> "$work/internal/score_program/play/probe.mbt"
moon -C "$work" build internal/score_program/play --target native --release
native="$work/_build/native/release/build/internal/score_program/play/play"
test "$("$native.exe")" = 4375
scripts/check-native-render-allocations.py --score-kernel "$native.c"
