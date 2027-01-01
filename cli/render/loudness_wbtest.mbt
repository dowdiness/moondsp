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
  // nor what is below -70 LUFS, which must not lower the gate for the rest either.
  assert_within(
    loudness([(10, -72.0), (10, -36.0), (60, -23.0), (10, -36.0), (10, -72.0)]),
    -23.0,
    0.1,
  )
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
  // What does not change has a range, and it is 0.
  assert_within(range([(10, -20.0)]), 0.0, 0.001)
}

///|
test "a true peak lies between the samples" {
  // At a quarter of the rate and an eighth of a turn in, every sample is 3 dB below the peak.
  let sound = tones(hz=12000.0, phase=0.125, [(1.0, -6.0)])
  assert_within(dbfs(Sound(sound[:], None).peak), -9.01, 0.01)
  assert_within(Loudness(sound[:]).true_peak, -6.0, 0.2)
  // It is never below a sample.
  let click = FixedArray::make(RATE * 2, Float::from_double(0.0))
  click[RATE] = Float::from_double(-0.5)
  assert_within(Loudness(click[:]).true_peak, -6.02, 0.01)
  // Nor is it missed at either end, or in one channel only.
  let ends = FixedArray::make(8, Float::from_double(0.0))
  ends[7] = Float::from_double(1.0)
  assert_within(Loudness(ends[:]).true_peak, 0.0, 0.01)
}

///|
test "too little sound has no loudness, which is not a loudness of 0" {
  for frames in [0, RATE * 4] {
    let silence = Loudness(
      FixedArray::make(frames * 2, Float::from_double(0.0))[:],
    )
    assert_eq(silence.integrated, None)
    assert_eq(silence.range, None)
    assert_eq(silence.true_peak, None)
  }
  // Shorter than one stretch of 0.4 s, and than two of 3 s.
  let short = Loudness(tones([(0.39, -20.0)])[:])
  assert_eq(short.integrated, None)
  assert_eq(loudness_range(passages([(3, -20.0)])), None)
  assert_eq(
    short.to_text(),
    "It is too short or too quiet for a loudness, with a true peak of -20.0 dBTP.",
  )
  assert_eq(
    Loudness(tones([(0.5, -20.0)])[:]).to_text(),
    "Its loudness is -20.0 LUFS, with a true peak of -20.0 dBTP. It is too short for a range.",
  )
  // Quieter than what anybody counts.
  assert_eq(integrated(passages([(10, -71.0)])), None)
  assert_eq(loudness_range(passages([(10, -71.0)])), None)
}
