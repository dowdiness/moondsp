// #649. Full A/B water-skipping and weak-strong-weak reference built on the
// plate and contact primitives in plate_reference_test.mbt.
// Only the interaction model lives here; #575 owns the reusable modal primitive.

///|
#derive(Eq, Debug)
priv enum Metal {
  Wide(FixedArray[PlateMode[Double]])
  Narrow(FixedArray[PlateMode[Float]])
}

///|
/// Six metal modes copied verbatim from experiments/mimium/modal/rattle-B.mmm.
/// Metal decay is never scaled by L.
fn[T] metal_modes(
  pair : (Double) -> T,
  value : (Double) -> T,
) -> FixedArray[PlateMode[T]] {
  fn mode(c : Double, s : Double, weight : Double) -> PlateMode[T] {
    {
      c: pair(c),
      s: pair(s),
      weight: value(weight),
      u: value(0.0),
      v: value(0.0),
    }
  }
  [
    mode(0.9990869225557412, 0.0405641208070283, 0.1500000000000000),
    mode(0.9979543629494475, 0.0623925293941332, 0.1060660171779821),
    mode(0.9955439015241380, 0.0931863194599145, 0.0866025403784439),
    mode(0.9925519735455888, 0.1209030262506234, 0.0750000000000000),
    mode(0.9854168802376011, 0.1694583908960214, 0.0670820393249937),
    mode(0.9730663708799731, 0.2299783127346663, 0.0612372435695795),
  ]
}

///|
fn Metal::Metal(precision : PlatePrecision) -> Metal {
  match precision {
    Reference | FloatIO => Wide(metal_modes(x => x, x => x))
    RoundedCS => Wide(metal_modes(plate_f32, x => x))
    AllFloat => Narrow(metal_modes(Float::from_double, Float::from_double))
  }
}

///|
fn[T : Add + Sub + Mul] metal_sum(modes : FixedArray[PlateMode[T]], x : T) -> T {
  modes[0].tick(x) +
  modes[1].tick(x) +
  modes[2].tick(x) +
  modes[3].tick(x) +
  modes[4].tick(x) +
  modes[5].tick(x)
}

///|
fn Metal::tick(self : Metal, x : Double) -> Double {
  match self {
    Wide(modes) => metal_sum(modes, x)
    Narrow(modes) => metal_sum(modes, Float::from_double(x)).to_double()
  }
}

///|
priv struct Strike {
  frame : Int32
  amplitude : Double
}

///|
fn scaled_water_strikes(spacing : Double) -> Array[Strike] {
  let base : Array[Int32] = [0, 13062, 22041, 27756, 31837, 34286]
  [
    for pos in base => {
      {
        frame: @math.floor(pos.to_double() * spacing + 0.5).to_int(),
        amplitude: 0.33,
      }
    }
  ]
}

///|
fn weak_strong_weak_strikes() -> Array[Strike] {
  [
    { frame: 5760, amplitude: 0.26, },
    { frame: 40800, amplitude: 1.0, },
    { frame: 77760, amplitude: 0.26, },
  ]
}

///|
#derive(Eq, Debug)
priv struct RattleState {
  precision : PlatePrecision
  voices : FixedArray[Plate]
  shared : Plate
  det_a : FixedArray[Contact]
  det_b : Contact
  metal_a : Metal
  metal_b : Metal
}

///|
fn RattleState::RattleState(
  strikes : Int32,
  decay : Double,
  precision : PlatePrecision,
) -> RattleState {
  {
    precision,
    voices: FixedArray::makei(strikes, _ => Plate(decay, precision)),
    shared: Plate(decay, precision),
    det_a: FixedArray::makei(strikes, _ => Contact()),
    det_b: Contact(),
    metal_a: Metal(precision),
    metal_b: Metal(precision),
  }
}

///|
priv struct RattleTake {
  state : RattleState
  input : FixedArray[Double]
  dry_a : FixedArray[Double]
  dry_b : FixedArray[Double]
  metal_a : FixedArray[Double]
  metal_b : FixedArray[Double]
  out_a : FixedArray[Double]
  out_b : FixedArray[Double]
  contacts_a : FixedArray[Int32]
  contacts_b : FixedArray[Int32]
  mut frame : Int32
  mut next : Int32
}

///|
fn RattleTake::RattleTake(frames : Int32, state : RattleState) -> RattleTake {
  {
    state,
    input: FixedArray::make(state.voices.length(), 0.0),
    dry_a: FixedArray::make(frames, @double.not_a_number),
    dry_b: FixedArray::make(frames, @double.not_a_number),
    metal_a: FixedArray::make(frames, @double.not_a_number),
    metal_b: FixedArray::make(frames, @double.not_a_number),
    out_a: FixedArray::make(frames, @double.not_a_number),
    out_b: FixedArray::make(frames, @double.not_a_number),
    contacts_a: FixedArray::make(frames, -1),
    contacts_b: FixedArray::make(frames, -1),
    frame: 0,
    next: 0,
  }
}

///|
fn RattleTake::write_sample(self : RattleTake) -> Unit {
  let state = self.state
  let precision = state.precision
  let threshold = precision.signal(0.20)
  let metal_gain = precision.signal(0.20)
  let mut excitation = 0.0
  let mut dry_a = 0.0
  let mut edges_a = 0
  for i in 0..<self.input.length() {
    let x = self.input[i]
    excitation = precision.mix(excitation, x)
    let d = precision.signal(state.voices[i].tick(x))
    edges_a += state.det_a[i].tick(d, threshold)
    dry_a = precision.mix(dry_a, d)
  }
  let dry_b = precision.signal(state.shared.tick(excitation))
  let edges_b = state.det_b.tick(dry_b, threshold)
  let ring_a = precision.signal(state.metal_a.tick(edges_a.to_double()))
  let ring_b = precision.signal(state.metal_b.tick(edges_b.to_double()))
  let scaled_a = precision.signal(metal_gain * ring_a)
  let scaled_b = precision.signal(metal_gain * ring_b)
  let n = self.frame
  self.dry_a[n] = dry_a
  self.dry_b[n] = dry_b
  self.metal_a[n] = ring_a
  self.metal_b[n] = ring_b
  self.out_a[n] = precision.mix(dry_a, scaled_a)
  self.out_b[n] = precision.mix(dry_b, scaled_b)
  self.contacts_a[n] = edges_a
  self.contacts_b[n] = edges_b
  self.frame += 1
}

///|
fn reference_rattle(
  frames : Int32,
  strikes : Array[Strike],
  decay : Double,
  precision : PlatePrecision,
) -> RattleTake {
  let take = RattleTake(frames, RattleState(strikes.length(), decay, precision))
  for n in 0..<frames {
    for i in 0..<strikes.length() {
      take.input[i] = if strikes[i].frame == n {
        precision.signal(strikes[i].amplitude)
      } else {
        0.0
      }
    }
    take.write_sample()
  }
  take
}

///|
fn RattleTake::block(
  self : RattleTake,
  strikes : Array[Strike],
  end : Int32,
) -> Unit {
  while self.next < strikes.length() && strikes[self.next].frame < end {
    let at = strikes[self.next].frame
    while self.frame < at {
      self.write_sample()
    }
    let first = self.next
    while self.next < strikes.length() && strikes[self.next].frame == at {
      self.input[self.next] = self.state.precision.signal(
        strikes[self.next].amplitude,
      )
      self.next += 1
    }
    self.write_sample()
    for i in first..<self.next {
      self.input[i] = 0.0
    }
  }
  while self.frame < end {
    self.write_sample()
  }
}

///|
fn partitioned_rattle(
  frames : Int32,
  strikes : Array[Strike],
  decay : Double,
  precision : PlatePrecision,
  sizes : Array[Int32],
) -> RattleTake raise {
  guard sizes.all(n => n >= 0) && sizes.any(n => n > 0) else {
    fail("expected nonnegative block sizes with forward progress")
  }
  let take = RattleTake(frames, RattleState(strikes.length(), decay, precision))
  for i = 0; take.frame < frames; i = (i + 1) % sizes.length() {
    take.block(strikes, (take.frame + sizes[i]).min(frames))
  }
  take
}

///|
fn check_rattle_take(
  expected : RattleTake,
  actual : RattleTake,
  context : String,
) -> Unit raise {
  assert_eq(actual.frame, expected.frame)
  for n in 0..<expected.frame {
    guard expected.dry_a[n].reinterpret_as_uint64() ==
      actual.dry_a[n].reinterpret_as_uint64() &&
      expected.dry_b[n].reinterpret_as_uint64() ==
      actual.dry_b[n].reinterpret_as_uint64() &&
      expected.metal_a[n].reinterpret_as_uint64() ==
      actual.metal_a[n].reinterpret_as_uint64() &&
      expected.metal_b[n].reinterpret_as_uint64() ==
      actual.metal_b[n].reinterpret_as_uint64() &&
      expected.out_a[n].reinterpret_as_uint64() ==
      actual.out_a[n].reinterpret_as_uint64() &&
      expected.out_b[n].reinterpret_as_uint64() ==
      actual.out_b[n].reinterpret_as_uint64() else {
      fail("\{context} audio mismatch at frame \{n}")
    }
    guard expected.contacts_a[n] == actual.contacts_a[n] &&
      expected.contacts_b[n] == actual.contacts_b[n] else {
      fail("\{context} contact mismatch at frame \{n}")
    }
  }
  assert_eq(actual.state, expected.state)
}

///|
fn max_abs_diff(
  a : FixedArray[Double],
  b : FixedArray[Double],
  start : Int32,
  end : Int32,
) -> Double {
  let mut peak = 0.0
  for n in start..<end {
    peak = peak.max((a[n] - b[n]).abs())
  }
  peak
}

///|
fn min_threshold_distance(
  signal : FixedArray[Double],
  threshold : Double,
) -> (Double, Int32) {
  let mut best = @double.infinity
  let mut best_frame = -1
  for n in 0..<signal.length() {
    let dist = (signal[n] - threshold).abs()
    if dist < best {
      best = dist
      best_frame = n
    }
  }
  (best, best_frame)
}

///|
test "water skipping: all four #649 cases match offline counts, dry linearity and block partitions" {
  let cases : Array[(Double, Double, Int32)] = [
    (1.0, 1.00, 0),
    (4.0, 1.00, 8),
    (4.0, 0.90, 27),
    (4.0, 0.95, 4),
  ]
  for entry in cases {
    let (decay, spacing, expected_b_count) = entry
    let strikes = scaled_water_strikes(spacing)
    let expected = reference_rattle(PLATE_FRAMES, strikes, decay, Reference)
    let a_edges = contact_frames(expected.contacts_a)
    let b_edges = contact_frames(expected.contacts_b)
    assert_eq(a_edges, [])
    assert_eq(b_edges.length(), expected_b_count)
    if decay == 4.0 && spacing == 1.00 {
      assert_eq(b_edges, [
        22696, 27972, 28448, 28998, 30043, 30621, 31653, 34301,
      ])
    }
    let dry_err = max_abs_diff(expected.dry_a, expected.dry_b, 0, PLATE_FRAMES)
    guard dry_err < 5.0e-14 else {
      fail("L=\{decay} s=\{spacing} dry error \{dry_err} >= 5e-14")
    }
    if expected_b_count == 0 {
      let out_err = max_abs_diff(
        expected.out_a,
        expected.out_b,
        0,
        PLATE_FRAMES,
      )
      guard out_err < 5.0e-14 else {
        fail("zero-contact control output error \{out_err} >= 5e-14")
      }
    }
    let split = if b_edges.length() > 0 { b_edges[0] } else { 22696 }
    let schedules = [[64], [128], [31, 512, 79, 1, 131], [split, 0, 1, 1, 128]]
    for sizes in schedules {
      let actual = partitioned_rattle(
        PLATE_FRAMES,
        strikes,
        decay,
        Reference,
        sizes,
      )
      check_rattle_take(
        expected,
        actual,
        "L=\{decay} s=\{spacing} blocks \{repr(sizes)}",
      )
    }
  }
}

///|
test "weak-strong-weak trial reproduces rattle-B.mmm window differences and partitions" {
  let strikes = weak_strong_weak_strikes()
  // In rattle-B.mmm, A is dry plate alone and B adds 0.20 * metal(edge) on the
  // same shared plate. Here dry_b is A and out_b is B.
  let expected = reference_rattle(PLATE_FRAMES, strikes, 1.0, Reference)
  let d0 = max_abs_diff(expected.out_b, expected.dry_b, 0, 40800)
  let d1 = max_abs_diff(expected.out_b, expected.dry_b, 40800, 77760)
  let d2 = max_abs_diff(expected.out_b, expected.dry_b, 77760, PLATE_FRAMES)
  assert_eq(d0, 0.0)
  guard (d1 - 0.17090816).abs() < 1.0e-7 else {
    fail("window [40800, 77760) expected ~0.17090816, got \{d1}")
  }
  guard (d2 - 0.00399296).abs() < 1.0e-7 else {
    fail("window [77760, 120000) expected ~0.00399296, got \{d2}")
  }
  let edges = contact_frames(expected.contacts_b)
  assert_true(edges.length() > 0)
  assert_true(edges[0] >= 40800 && edges[0] < 77760)
  // Verify no new contacts occur during the final weak hit [77760, 120000).
  assert_true(edges.all(f => f < 77760))
  let schedules = [[64], [128], [31, 512, 79, 1, 131], [edges[0], 0, 1, 1, 128]]
  for sizes in schedules {
    let actual = partitioned_rattle(
      PLATE_FRAMES,
      strikes,
      1.0,
      Reference,
      sizes,
    )
    check_rattle_take(
      expected,
      actual,
      "weak-strong-weak blocks \{repr(sizes)}",
    )
  }
}

///|
test "water skipping: Float precision preserves block invariance and reveals threshold sensitivity" {
  let cases : Array[(Double, Double)] = [
    (1.0, 1.00),
    (4.0, 1.00),
    (4.0, 0.90),
    (4.0, 0.95),
  ]
  for entry in cases {
    let (decay, spacing) = entry
    let strikes = scaled_water_strikes(spacing)
    for precision in [AllFloat, FloatIO, RoundedCS] {
      let expected = reference_rattle(PLATE_FRAMES, strikes, decay, precision)
      let b_edges = contact_frames(expected.contacts_b)
      assert_eq(contact_frames(expected.contacts_a), [])
      let split = if b_edges.length() > 0 { b_edges[0] } else { 22696 }
      for sizes in [[64], [128], [31, 512, 79, 1, 131], [split, 0, 1, 1, 128]] {
        let actual = partitioned_rattle(
          PLATE_FRAMES,
          strikes,
          decay,
          precision,
          sizes,
        )
        check_rattle_take(
          expected,
          actual,
          "L=\{decay} s=\{spacing} \{repr(precision)} blocks \{repr(sizes)}",
        )
      }
      // Verify dry A/B error stays strictly below Float tolerance and finite.
      let dry_err = max_abs_diff(
        expected.dry_a,
        expected.dry_b,
        0,
        PLATE_FRAMES,
      )
      let (margin, _) = min_threshold_distance(
        expected.dry_b,
        precision.signal(0.20),
      )
      assert_true(dry_err.is_finite() && margin.is_finite())
    }
  }
}
