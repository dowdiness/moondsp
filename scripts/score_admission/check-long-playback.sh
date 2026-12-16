#!/usr/bin/env bash
set -euo pipefail

# Optional end-to-end check for #569. Keep the billion-frame render out
# of the regular suite and avoid adding a test-only seek to the player.
test_file=$(mktemp --suffix=_wbtest.mbt player/long_playback_XXXXXXXX)
trap 'rm -f "$test_file"' EXIT
cat > "$test_file" <<'MBT'
///|
test "continuous playback through onset 10259 at fractional tempo" {
  let player = test_player(sample_rate=48000.0, block_size=128)
  let hits = FixedArray::make(10260, -1L)
  let mut count = 0
  player.observe_onsets(Some((sample, _) => {
    if count < hits.length() {
      hits[count] = sample
    }
    count += 1
  }))
  ignore(tracked(player, "bpm(120.001); note(\"0\").fast(0.9999997)").start())
  // End just after sample 984856089, well before the next attack.
  for i in 0..<7694200 {
    if player.process() is Some(_) {
      fail("fault at block \{i}")
    }
  }
  assert_eq(count, hits.length())
  assert_eq(hits[10249], 983896097L)
  // The independent oracle is ceil(k * samples_per_cycle / rate).
  // Divide before multiplying by k, so every intermediate fits Int64.
  let n = 48000L * 240000L * 10000000L
  let d = 120001L * 9999997L
  for i, at in hits {
    let k = i.to_int64()
    let expected = k * (n / d) + (k * (n % d) + d - 1L) / d
    assert_eq(at, expected)
  }
  assert_eq(player.rejected_notes(), 0)
}
MBT
NEW_MOON_MOD=0 moon test "$test_file" --target native --release --deny-warn
