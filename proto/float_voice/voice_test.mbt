// Composite voice criteria for #458 stage B (fixed before comparing):
// right after a strike the Float/Q0.32 voice matches the Double mirror within
// 1e-4 (-80 dBFS) for 10 ms. Only that short window is compared sample by
// sample: Q0.32 rounds each frequency by up to 5.6 µHz at 48 kHz, so phases
// drift apart slowly and a long comparison would fail on an inaudible
// difference.
//
// With STRIKE's 3 ms attack the criterion fails, and not on precision: the
// Double `Adsr` accumulates 1/144 per tick and reaches 1 one tick late, at
// 145, while `AdsrCount` ends on tick 144. The depth envelope then decays one
// tick apart, and the phase modulation amplifies that. The strict comparison
// therefore uses stage lengths the Double envelope reaches exactly, and the
// stage-timing difference is measured on its own.

///|
/// The largest difference over `count` samples after striking both voices.
fn after_strike(
  voice : @float_voice.HitVoice,
  mirror : DoubleHitVoice,
  hit : Hit,
  count : Int32,
) -> Double {
  voice.strike(hit.tuning(mirror.timing))
  mirror.strike(hit)
  let mut worst = 0.0
  for _ in 0..<count {
    worst = worst.max((voice.tick().to_double() - mirror.tick()).abs())
  }
  worst
}

///|
/// The largest after-strike differences in dBFS from silence, then while
/// ringing with another tuning, then while ringing with the first again.
fn strike_differences(timing : Timing) -> Array[Double] {
  let voice = float_voice(kick(timing), timing)
  let mirror = DoubleHitVoice(kick(timing), timing)
  let from_silence = after_strike(voice, mirror, kick(timing), 480)
  for _ in 0..<1000 {
    ignore(voice.tick())
    ignore(mirror.tick())
  }
  let restruck = after_strike(voice, mirror, snare(timing), 480)
  let back = after_strike(voice, mirror, kick(timing), 480)
  [from_silence, restruck, back].map(peak => 20.0 * @math.log10(peak))
}

///|
test "with exactly reached stage lengths, the Float voice matches the Double mirror within 1e-4 for 10 ms after each strike" {
  assert_true(strike_differences(exact_timing()).all(db => db <= -80.0))
}

///|
test "measured: after-strike differences in dBFS, exact lengths then STRIKE's" {
  inspect(
    strike_differences(exact_timing()).map(one_decimal).join(" "),
    content=(
      #|-119.5 -114.5 -105.2
    ),
  )
  inspect(
    strike_differences(strike_timing()).map(one_decimal).join(" "),
    content=(
      #|-58.5 -64.5 -33.0
    ),
  )
}

///|
test "rendering in blocks of 1, 64 or 256 samples gives the same samples" {
  let timing = strike_timing()
  let render = (block : Int32) => {
    let voice = float_voice(kick(timing), timing)
    let out = FixedArray::make(2048, (0.0 : Float))
    let scratch = FixedArray::make(block, (0.0 : Float))
    voice.strike(kick(timing).tuning(timing))
    for start = 0; start < 2048; start = start + block {
      if start == 1024 {
        voice.strike(snare(timing).tuning(timing))
      }
      voice.render(scratch)
      for i in 0..<block {
        out[start + i] = scratch[i]
      }
    }
    out
  }
  let one = render(1)
  assert_eq(render(64), one)
  assert_eq(render(256), one)
}

///|
test "panic: a hit setting that overflows Float is refused when it is prepared" {
  ignore(
    @float_voice.HitTuning(
      step_turns=0.001,
      ratio=1.0,
      peak_turns=0.5,
      decay_samples=100.0,
      depth_decay_share=0.3,
      pitch_drop_ratio=1.0,
      pitch_drop_decay_samples=10.0,
      drive=1.0e39,
    ),
  )
}
