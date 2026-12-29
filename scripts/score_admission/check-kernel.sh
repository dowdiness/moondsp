#!/usr/bin/env bash
set -euo pipefail
mkdir -p .amp/in/orb-backup
work=$(mktemp -d "$PWD/.amp/in/orb-backup/score-kernel.XXXXXXXX")
fixture=$(mktemp --suffix=_wbtest.mbt mini/score_kernel_XXXXXXXX)
trap 'rm -rf "$work"; rm -f "$fixture"' EXIT
mkdir -p "$work/internal" "$work/internal/score_program/play"
cp -R internal/score_program internal/clock_grid "$work/internal/"
rm -r "$work/internal/score_program/"{exercise,session}
cp -R control random time transport trig "$work/"
find "$work" -name moon.pkg -exec sed -i '/moonbitlang\/quickcheck/d' {} +
printf 'name = "dowdiness/moondsp"\nversion = "0.1.0"\n' > "$work/moon.mod"
# Exercise the real writer without exposing its private output in Mini's API.
cat > "$fixture" <<'MBT'
///|
test "export kernel fixture" {
  for (name, source) in [("a", "note(\"60\").fadeIn(2).rev()"), ("b", "note(\"62\").gain(\"0.5 1\")"), ("split", "note(\"60 64\").ply(64).rev()")] {
    let s = finish_score(PlaybackInput::text(source))
    let words = [for x in s.words => x.to_string()].join(",")
    println("let \{name} : @build.Program = @build.seal([\{words}],\{@read.executable_words(s.program)})")
  }
}
MBT
moon test "$fixture" > "$work/data" || { cat "$work/data"; exit 1; }
grep '^let ' "$work/data" > "$work/internal/score_program/play/scores.mbt"
core="$work/internal/score_program/internal/core"
rm "$core"/*_wbtest.mbt
sed '/^let split /d; s/@build\.//g' "$work/internal/score_program/play/scores.mbt" > "$core/relocation_wbtest.mbt"
cat >> "$core/relocation_wbtest.mbt" <<'MBT'
test "relocated rows and retained routes match local images" {
  let clock = @transport.Clock::at_start(try! @transport.Tempo(120.0), try! @transport.SampleRate(48000.0))
  let frames = try! @transport.BlockFrames(128)
  let reference = performance(clock, frames)
  let shared = performance(clock, frames)
  let memory = FixedArray::make(2 * SLOT_WORDS + HEADER_WORDS, -1)
  let slots = FixedArray::makei(2, i => slot(HEADER_WORDS + i * SLOT_WORDS, j => memory[j]))
  let x = rows(reference)
  let y = rows(shared)
  let left = span()
  let right = span()
  let f = follower()
  let g = follower()
  let bus = bus_reader()
  let onset_controls = Controls()
  let follow_controls = Controls()
  for i in 0..<6 {
    let p = if i % 3 == 0 { b } else { a }
    let dest = slots[i % 2]
    assert_eq(copy_image(memory, i % 2 + 1, p), image_words(p))
    bind_slot(dest, image_words(p), executable_words(p))
    restart(reference, p)
    restart(shared, dest)
    for j in 0..<15 {
      guard begin_window(reference) is Completed && begin_window(shared) is Completed else { abort("clock") }
      while next_entry(reference) {
        assert_true(next_entry(shared))
        assert_eq(source_epoch(x), source_epoch(y))
        assert_eq(row_count(x), row_count(y))
        for k in 0..<row_count(x) {
          guard project_span(x,k,left) is Completed && project_span(y,k,right) is Completed else { abort("span") }
          assert_eq(start_tick(left), start_tick(right))
          assert_eq(finish_tick(left), finish_tick(right))
          assert_eq(source_atom(x,k), source_atom(y,k))
          assert_eq(source_frame(x,k), source_frame(y,k))
          assert_eq(source_start(x,k), source_start(y,k))
          let read_gain = (q : ScoreQuery) => {
            onset_controls.read_onset(bus, q, k)
            onset_controls[Gain].unwrap_or(-1.0)
          }
          assert_eq(read_gain(x), read_gain(y))
          if j == 0 {
            bind_follower(f,x,k,[Gain])
            bind_follower(g,y,k,[Gain])
          }
        }
      }
      assert_false(next_entry(shared))
      ignore(clock.advance(8192U))
      let f_gain = if follow_controls.read_follow(f, bus, clock) { follow_controls[Gain].unwrap_or(-1.0) } else { -1.0 }
      let g_gain = if follow_controls.read_follow(g, bus, clock) { follow_controls[Gain].unwrap_or(-1.0) } else { -1.0 }
      assert_eq(f_gain, g_gain)
    }
    retire(f)
    retire(g)
  }
}
MBT
moon -C "$work" test internal/score_program/internal/core/relocation_wbtest.mbt --target wasm-gc
cat > "$work/internal/score_program/play/moon.pkg" <<'PKG'
import {
  "dowdiness/moondsp/internal/score_program/build",
  "dowdiness/moondsp/internal/score_program/internal/core",
  "dowdiness/moondsp/internal/score_program/read",
  "dowdiness/moondsp/control",
  "dowdiness/moondsp/transport",
}
pkgtype(kind: "foreign_library")
PKG
cat > "$work/internal/score_program/play/probe.mbt" <<'MBT'
let clock : @transport.Clock = @transport.Clock::at_start(try! @transport.Tempo(120.0),try! @transport.SampleRate(48000.0))
let run : @read.Performance = @core.performance(clock,try! @transport.BlockFrames(128))
let ab : @read.ScoreMatch = @build.compare_scores(a,b)
let ba : @read.ScoreMatch = @build.compare_scores(b,a)
let q : @read.ScoreQuery = @read.rows(run)
let span : @read.Span = @read.span()
let bus : @read.BusReader = @read.bus_reader()
let onset_controls : @read.Controls = @read.Controls()
let follow_controls : @read.Controls = @read.Controls()
let carry : @read.Follower = @read.follower()
let voice : @read.Follower = @read.follower()
let keys : ReadOnlyArray[@control.Control] = [Gain,Pan]
let pool : @read.Reservation = @read.reservation(128)

/// Rows of one block after another of notes that are split.
#export_name("split_notes")
pub fn split_notes(n : Int) -> Int {
  clock.reset()
  @core.restart(run,split)
  let mut total = 0
  for _ in 0..<n {
    if @read.begin_window(run) is Exhausted { abort("clock exhausted") }
    while @read.next_entry(run) { total += @read.row_count(q) }
    ignore(clock.advance(128U))
  }
  total
}

#export_name("exercise")
pub fn exercise(n : Int) -> Double {
  @core.restart(run,a)
  let mut total = 0.0
  for i in 0..<n {
    clock.reset()
    ignore(clock.advance(96000U))
    if !@core.replace(run, if i%2 == 0 { ab } else { ba }) { abort("unexpected refusal") }
    if @read.begin_window(run) is Exhausted { abort("clock exhausted") }
    while @read.next_entry(run) {
      if !@read.is_onset(q,0) { abort("missing onset") }
      if @read.project_span(q,0,span) is Exhausted || @read.start_tick(span) != 11520000000L || @read.finish_tick(span) != 23040000000L { abort("incorrect span") }
      @read.bind_follower(carry,q,0,keys)
      onset_controls.read_onset(bus,q,0)
      total += onset_controls[Gain].unwrap_or(-1.0)
    }
    @read.transfer(carry,voice)
    @read.reserve_future(pool,0)
    @read.reserve_follower(pool,voice)
    total += @read.reserved_work(pool).to_double()
    ignore(clock.advance(48000U))
    ignore(follow_controls.read_follow(voice,bus,clock))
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
