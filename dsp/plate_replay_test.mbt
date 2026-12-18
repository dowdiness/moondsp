///|
const PLATE_FRAMES : Int32 = 120000 // 2.5 s at 48 kHz

///|
fn partitioned_plate(
  frames : Int32,
  strikes : Array[Int32],
  decay : Double,
  precision : PlatePrecision,
  sizes : Array[Int32],
) -> PlateTake raise {
  guard sizes.all(n => n >= 0) && sizes.any(n => n > 0) else {
    fail("expected nonnegative block sizes with forward progress")
  }
  let mut earliest = 0
  for at in strikes {
    guard at >= earliest else {
      fail("expected strike >= \{earliest}, got \{at}")
    }
    earliest = at
  }
  let take = PlateTake(frames, PlateState(strikes.length(), decay, precision))
  for i = 0; take.frame < frames; i = (i + 1) % sizes.length() {
    take.block(strikes, (take.frame + sizes[i]).min(frames))
  }
  take
}

///|
/// Expand impulses only after rendering. Two contacts can share a frame in A.
fn contact_frames(samples : FixedArray[Int32]) -> Array[Int32] raise {
  let frames = []
  for n in 0..<samples.length() {
    guard samples[n] >= 0 else { fail("missing contact sample at \{n}") }
    for _ in 0..<samples[n] {
      frames.push(n)
    }
  }
  frames
}

///|
fn check_plate_take(
  expected : PlateTake,
  actual : PlateTake,
  context : String,
) -> Unit raise {
  assert_eq(actual.frame, expected.frame)
  for n in 0..<expected.frame {
    guard expected.shared[n].reinterpret_as_uint64() ==
      actual.shared[n].reinterpret_as_uint64() &&
      expected.summed[n].reinterpret_as_uint64() ==
      actual.summed[n].reinterpret_as_uint64() else {
      fail(
        "\{context} frame \{n}, dry B/C expected \{expected.shared[n]}/\{expected.summed[n]}, got \{actual.shared[n]}/\{actual.summed[n]}",
      )
    }
    guard expected.a[n] == actual.a[n] &&
      expected.b[n] == actual.b[n] &&
      expected.c[n] == actual.c[n] else {
      fail(
        "\{context} frame \{n}, A/B/C expected \{expected.a[n]}/\{expected.b[n]}/\{expected.c[n]}, got \{actual.a[n]}/\{actual.b[n]}/\{actual.c[n]}",
      )
    }
  }
  assert_eq(actual.state, expected.state)
}

///|
/// #395 can supply another block implementation without changing the oracle.
fn check_plate_partitions(
  decay : Double,
  precision : PlatePrecision,
  render~ : (Int32, Array[Int32], Double, PlatePrecision, Array[Int32]) -> PlateTake raise = partitioned_plate,
) -> PlateTake raise {
  let strikes = [0, 13062, 22041, 27756, 31837, 34286]
  let expected = reference_plate(PLATE_FRAMES, strikes, decay, precision)
  assert_eq(expected.frame, PLATE_FRAMES)
  // The last schedule starts one block on a rising edge and the next
  // while the signal is still high. An empty call must preserve history.
  let schedules = [
    [1],
    [64],
    [128],
    [480],
    [31, 512, 79, 1, 131],
    [22696, 0, 1, 1, 128],
  ]
  for sizes in schedules {
    let actual = render(PLATE_FRAMES, strikes, decay, precision, sizes)
    assert_eq(actual.next, strikes.length())
    check_plate_take(
      expected,
      actual,
      "L=\{decay} \{repr(precision)} blocks \{repr(sizes)}",
    )
  }
  expected
}

///|
fn check_plate_displacements(take : PlateTake) -> Double raise {
  let threshold = take.state.precision.signal(0.20)
  let mut peak = 0.0
  let mut margin = @double.infinity
  for n in 0..<take.frame {
    let b = take.shared[n]
    let c = take.summed[n]
    guard b.is_finite() && c.is_finite() else {
      fail("non-finite displacement at \{n}: B=\{b}, C=\{c}")
    }
    peak = peak.max((b - c).abs())
    margin = margin.min((b - threshold).abs())
  }
  // On this score even the closest approach stays farther from the
  // threshold than the largest B/C discrepancy. Edges are checked exactly.
  guard peak < margin else {
    fail(
      "\{repr(take.state.precision)} max dry error \{peak}, closest margin \{margin}",
    )
  }
  peak
}

///|
/// The fifth crossing characterizes this exact arithmetic. A different
/// implementation has to account for its own rounding before comparing edges.
fn check_six_strikes(
  precision : PlatePrecision,
  fifth~ : Int32,
) -> Double raise {
  let control = check_plate_partitions(1.0, precision)
  let take = check_plate_partitions(4.0, precision)
  for run in [control, take] {
    let peak = check_plate_displacements(run)
    if precision is Reference {
      guard peak < 5.0e-14 else { fail("max dry error \{peak}") }
    }
    assert_eq(contact_frames(run.a), [])
  }
  assert_eq(contact_frames(control.b), [])
  assert_eq(contact_frames(control.c), [])
  let threshold = precision.signal(0.20)
  for n in 30041..<=30043 {
    assert_eq(take.shared[n], precision.signal(take.shared[n]))
    let b = take.shared[n] - threshold
    let c = take.summed[n] - threshold
    guard (b > 0.0) == (n >= fifth) && (c > 0.0) == (n >= fifth) else {
      fail(
        "\{repr(precision)} frame \{n}, expected crossing \{fifth}, B/C margins \{b}/\{c}",
      )
    }
  }
  let expected = [22696, 27972, 28448, 28998, fifth, 30621, 31653, 34301]
  assert_eq(contact_frames(take.b), expected)
  assert_eq(contact_frames(take.c), expected)
  take.shared[30042]
}

///|
test "six strikes: summing linear displacements commutes, summing contacts does not" {
  ignore(check_six_strikes(Reference, fifth=30043))
}

///|
test "six strikes: isolate signal rounding from rounding the rotation coefficients" {
  let all = check_six_strikes(AllFloat, fifth=30042)
  let io = check_six_strikes(FloatIO, fifth=30043)
  let pair = check_six_strikes(RoundedCS, fifth=30042)
  // Coefficient rounding alone moves the edge. Keeping the recurrence in
  // Double still gives a different displacement from the all-Float case.
  assert_true(io < pair)
  assert_not_eq(all, pair)
}

///|
test "RoundedCS narrows only the scaled rotation pair and preserves Double weights" {
  guard Plate(4.0, FloatIO) is Wide(original) else {
    fail("expected Double state")
  }
  guard Plate(4.0, RoundedCS) is Wide(rounded) else {
    fail("expected Double state")
  }
  for i in 0..<original.length() {
    let mode = original[i]
    assert_eq(rounded[i].c, Float::from_double(mode.c).to_double())
    assert_eq(rounded[i].s, Float::from_double(mode.s).to_double())
    assert_eq(rounded[i].weight, mode.weight)
    assert_not_eq(mode.weight, Float::from_double(mode.weight).to_double())
  }
}

///|
test "Float signals round each mix and count only a strict crossing of 0.20F" {
  // Half a Float step above 1 rounds back to 1 before the next addition.
  let half_step = 0x1.0p-24
  assert_eq(PlatePrecision::Reference.mix(1.0, half_step), 1.0 + half_step)
  let threshold = 0.20F.to_double()
  assert_true(threshold > 0.20)
  for precision in [AllFloat, FloatIO, RoundedCS] {
    assert_eq(precision.mix(1.0, half_step), 1.0)
    // Two pulses chosen so the actual plate lands exactly on 0.20F at 16.
    let take = PlateTake(18, PlateState(1, 1.0, precision))
    let first = if precision is FloatIO { 0.74542791F } else { 0.74542809F }
    take.input[0] = first.to_double()
    take.write_sample()
    take.input[0] = 0.125
    take.write_sample()
    take.input[0] = 0.0
    take.block([], 18)
    assert_true(take.shared[15] < threshold)
    assert_eq(take.shared[16], threshold)
    assert_true(take.shared[17] > threshold)
    assert_eq(contact_frames(take.a), [17])
    assert_eq(contact_frames(take.b), [17])
    assert_eq(contact_frames(take.c), [17])
  }
}

///|
test "plate reads both old components and emits the new weighted displacement" {
  let plate = Plate(1.0, Reference)
  assert_eq(plate.tick(0.33), 0.0)
  let second = 0.34 * (0.0119085297394783 * 0.33) +
    0.17 * (0.0310102811584266 * 0.33) +
    0.1133333333333333 * (0.0548053915545113 * 0.33)
  assert_eq(plate.tick(0.0), second)
}

///|
test "one excited plate, an independent silent plate and a passive detector" {
  let take = reference_plate(128, [0, 128], 4.0, Reference)
  let bare = Plate(4.0, Reference)
  for n in 0..<128 {
    let d = bare.tick(if n == 0 { 0.33 } else { 0.0 })
    assert_eq(take.shared[n], d)
    assert_eq(take.summed[n], d)
  }
  assert_eq(take.state.shared, bare)
  assert_eq(take.state.voices[0], bare)
  assert_eq(take.state.voices[1], Plate(4.0, Reference))
  assert_eq(take.state.a[1].previous, 0.0)
}

///|
test "simultaneous strikes at a boundary advance once and cross at the next block start" {
  let strikes = [1, 1]
  let expected = reference_plate(40, strikes, 1.0, Reference)
  let actual = PlateTake(40, PlateState(2, 1.0, Reference))
  actual.block(strikes, 1)
  assert_eq(actual.next, 0)
  actual.block(strikes, 24)
  assert_eq(actual.next, 2)
  assert_true(actual.shared[23] <= 0.20)
  actual.block(strikes, 24)
  actual.block(strikes, 25)
  assert_true(actual.shared[24] > 0.20)
  assert_eq(actual.b[24], 1)
  actual.block(strikes, 40)
  check_plate_take(expected, actual, "two strikes at 1")
  assert_eq(contact_frames(actual.a), [])
  assert_eq(contact_frames(actual.b), [24])
  assert_eq(contact_frames(actual.c), [24])
}

///|
test "resetting only the shared plate distinguishes B's detector from C's" {
  // B and C agree on all six-strike edges, so that score alone cannot
  // detect a C detector wired to B. Interrupt only B just before a crossing.
  let take = PlateTake(24, PlateState(2, 1.0, Reference))
  let strikes = [0, 0]
  take.block(strikes, 23)
  take.state.shared.reset()
  take.block(strikes, 24)
  assert_eq(take.shared[23], 0.0)
  assert_true(take.summed[23] > 0.20)
  assert_eq(contact_frames(take.a), [])
  assert_eq(contact_frames(take.b), [])
  assert_eq(contact_frames(take.c), [23])
}

///|
test "reset clears ringing and independent histories even after two simultaneous contacts" {
  for precision in [Reference, AllFloat, FloatIO, RoundedCS] {
    let state = PlateState(2, 1.0, precision)
    let loud = PlateTake(24, state)
    loud.input.fill(precision.signal(0.66))
    loud.write_sample()
    loud.input.fill(0.0)
    loud.block([], 24)
    assert_eq(loud.a[23], 2)
    assert_true(state.b.previous > 0.20 && state.c.previous > 0.20)
    state.reset()
    assert_eq(state, PlateState(2, 1.0, precision))
    let replay = PlateTake(64, state)
    replay.block([0, 0], 64)
    check_plate_take(
      reference_plate(64, [0, 0], 1.0, precision),
      replay,
      "after reset",
    )
  }
}

///|
test "contact requires an upward crossing, with equality on the low side" {
  let detector = Contact()
  assert_eq(detector.previous, 0.0)
  let input = [0.21, 0.22, 0.20, 0.20, 0.21, 0.19, 0.20, 0.23]
  let edges = [ for d in input => detector.tick(d, 0.20) ]
  assert_eq(edges, [1, 0, 0, 0, 1, 0, 0, 1])
}
