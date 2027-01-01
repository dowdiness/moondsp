///|
/// Stretches of a sine in both channels, each of some seconds at a peak in dB. It starts
/// `phase` turns in.
fn tones(
  hz~ : Double = 1000.0,
  phase~ : Double = 0.0,
  stretches : Array[(Double, Double)],
) -> FixedArray[Float] {
  let gains : Array[Double] = []
  for stretch in stretches {
    let (seconds, db) = stretch
    let gain = @math.pow(10.0, db / 20.0)
    for _ in 0..<(seconds * RATE.to_double()).to_int() {
      gains.push(gain)
    }
  }
  FixedArray::makei(gains.length() * 2, i => {
    let turns = phase + (i / 2).to_double() * hz / RATE.to_double()
    Float::from_double(gains[i / 2] * @math.sin(2.0 * @math.PI * turns))
  })
}

///|
fn assert_within(
  found : Double?,
  wanted : Double,
  tolerance : Double,
) -> Unit raise {
  guard found is Some(found) && (found - wanted).abs() <= tolerance else {
    fail("expected \{wanted}, got \{@debug.to_string(found)}")
  }
}

///|
/// Stretches of some seconds that are as many LUFS each, as `hop_powers` gives them.
fn passages(stretches : Array[(Int32, Double)]) -> Array[Double] {
  let hops = []
  for stretch in stretches {
    let (seconds, loudness) = stretch
    for _ in 0..<(seconds * 10) {
      hops.push(@math.pow(10.0, (loudness + 0.691) / 10.0))
    }
  }
  hops
}

///|
test "loudness of steady and changing passages (EBU Tech 3341, cases 1 to 4)" {
  let loudness = stretches => integrated(passages(stretches))
  assert_within(loudness([(20, -23.0)]), -23.0, 0.001)
  // What is 10 LU below the rest does not count,
  assert_within(loudness([(10, -36.0), (60, -23.0), (10, -36.0)]), -23.0, 0.1)
  // nor what is below -70 LUFS,
  assert_within(
    loudness([(10, -72.0), (10, -36.0), (60, -23.0), (10, -36.0), (10, -72.0)]),
    -23.0,
    0.1,
  )
  assert_within(loudness([(10, -65.0)]), -65.0, 0.001)
  assert_eq(loudness([(10, -71.0)]), None)
  // which does not lower the gate for the rest either: that would let -36 LUFS count.
  assert_within(loudness([(90, -80.0), (10, -20.0), (10, -36.0)]), -20.0, 0.2)
  // 9 LU below the rest counts: 10 log10 of (60 + 10 * 10^-0.92) / 70 is -0.58.
  assert_within(loudness([(60, -20.0), (10, -29.2)]), -20.58, 0.1)
  // Two halves that both count: 10 log10 of the mean of 10^-2 and 10^-2.6 is -22.04.
  assert_within(loudness([(20, -20.0), (20, -26.0)]), -22.04, 0.1)
}

///|
test "loudness follows the ear: less of the low, more of the high" {
  let loudness = hz => integrated(hop_powers(tones(hz~, [(6.0, -20.0)])[:]))
  // As FFmpeg 6.1.1 measures the same tones with its filter `ebur128`.
  assert_within(loudness(50.0), -24.6, 0.1)
  assert_within(loudness(100.0), -21.8, 0.1)
  assert_within(loudness(1000.0), -20.0, 0.1)
  assert_within(loudness(8000.0), -16.7, 0.1)
}

///|
test "loudness range (EBU Tech 3342, cases 1 to 4)" {
  let range = stretches => loudness_range(passages(stretches))
  assert_within(range([(20, -20.0), (20, -30.0)]), 10.0, 1.0)
  assert_within(range([(20, -20.0), (20, -15.0)]), 5.0, 1.0)
  assert_within(range([(20, -40.0), (20, -20.0)]), 20.0, 1.0)
  assert_within(
    range([(20, -50.0), (20, -35.0), (20, -20.0), (20, -35.0), (20, -50.0)]),
    15.0,
    1.0,
  )
  // The loudest twentieth does not count: here the 4 s at -10 LUFS and what is next to them.
  assert_within(range([(200, -30.0), (10, -20.0), (4, -10.0)]), 10.0, 0.1)
  // The quietest tenth does not count either, but an eighth does.
  assert_within(range([(200, -20.0), (30, -30.0)]), 10.0, 0.1)
  // What does not change has a range, and it is 0.
  assert_within(range([(10, -20.0)]), 0.0, 0.001)
}

///|
test "a true peak lies between the samples" {
  let true_peak = sound => dbfs(Loudness(sound).true_peak)
  // At a quarter of the rate and an eighth of a turn in, every sample is 3 dB below the peak.
  let sound = tones(hz=12000.0, phase=0.125, [(1.0, -6.0)])
  assert_within(dbfs(Sound(sound[:], None).peak), -9.01, 0.01)
  assert_within(true_peak(sound[:]), -6.0, 0.2)
  // The same with the peaks a quarter of the way to the next sample, and to the one before.
  for phase in [0.1875, 0.0625] {
    let sound = tones(hz=12000.0, phase~, [(1.0, -6.0)])
    assert_within(true_peak(sound[:]), -6.0, 0.2)
  }
  // A high tone is not made louder by where the samples around a point are cut off. Hann's
  // shape, as the cut of a tone that starts at once is a peak of its own.
  let high = tones(hz=18000.0, [(0.1, -6.0)]).mapi((i, x) => {
    let turns = (i / 2).to_double() / 4800.0
    x * Float::from_double(0.5 - 0.5 * @math.cos(2.0 * @math.PI * turns))
  })
  assert_within(true_peak(high[:]), -6.0, 0.2)
  // It is never below a sample.
  let click = FixedArray::make(RATE * 2, Float::from_double(0.0))
  click[RATE] = Float::from_double(-0.5)
  assert_within(true_peak(click[:]), -6.02, 0.01)
  // Nor is it missed in one channel only.
  let right = FixedArray::make(8, Float::from_double(0.0))
  right[7] = Float::from_double(1.0)
  assert_within(true_peak(right[:]), 0.0, 0.01)
  // A sound that starts or ends at once has its peak next to silence, before its first sample
  // or after its last.
  let burst = (starts : Bool) => {
    FixedArray::makei(200, i => {
      let at = if starts { i / 2 } else { 99 - i / 2 }
      let gain = 0.5 - at.to_double() / 200.0
      Float::from_double(if at % 2 == 0 { gain } else { -gain })
    })
  }
  guard true_peak(burst(true)[:]) is Some(at_start) else { fail("silent") }
  assert_true(at_start > -5.0)
  assert_within(true_peak(burst(false)[:]), at_start, 1.0e-9)
}

///|
test "too little sound has no loudness, which is not a loudness of 0" {
  for frames in [0, RATE * 4] {
    let silence = Loudness(
      FixedArray::make(frames * 2, Float::from_double(0.0))[:],
    )
    assert_eq(silence.integrated, None)
    assert_eq(silence.range, None)
    assert_eq(silence.true_peak, 0.0)
  }
  // Shorter than one stretch of 0.4 s, and than two of 3 s.
  let short = Loudness(tones([(0.39, -20.0)])[:])
  assert_eq(short.integrated, None)
  assert_eq(loudness_range(passages([(3, -20.0)])), None)
  assert_within(loudness_range(Array::make(31, 0.01)), 0.0, 0.001)
  assert_eq(
    short.to_text(),
    "It is too short or too quiet for a loudness, with a true peak of -20.0 dBTP.",
  )
  assert_eq(
    Loudness(tones([(0.5, -20.0)])[:]).to_text(),
    "Its loudness is -20.0 LUFS, with a true peak of -20.0 dBTP. It is too short or too quiet for a range.",
  )
  // Quieter than what anybody counts.
  assert_eq(loudness_range(passages([(10, -71.0)])), None)
}
