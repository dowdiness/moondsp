///|
/// What a bank gives after one push of 1, for so many samples.
fn rung(bank : @dsp.ModalBank, count : Int32) -> Array[Double] {
  Array::makei(count, i => bank.tick(if i == 0 { 1.0 } else { 0.0 }).to_double())
}

///|
/// The greatest difference.
fn farthest(one : Array[Double], other : Array[Double]) -> Double {
  one
  .iter()
  .zip(other.iter())
  .fold(init=0.0, (most, pair) => most.max((pair.0 - pair.1).abs()))
}

///|
test "a mode rings as a sine that falls by 60 dB in its decay" {
  for hz in [48000.0, 22050.0] {
    let rate = @dsp.SampleRate(hz)
    for
      each in [
        (55.0, 30.0, 2.0e-3),
        (91.0, 2.0, 2.0e-4),
        (440.0, 5.0, 4.0e-4),
        (3000.0, 0.5, 4.0e-5),
        (10000.0, 0.02, 4.0e-6),
      ] {
      let (pitch, decay, tolerance) = each
      let bank = @dsp.ModalBank([ModeStep(hz=pitch, decay_seconds=decay, rate)])
      let count = (hz * decay.min(2.0) * 1.5).to_int()
      let wanted = Array::makei(count, n => {
        let seconds = n.to_double() / hz
        @math.pow(0.001, seconds / decay) *
        @math.sin(2.0 * @math.PI * pitch * seconds)
      })
      let error = farthest(rung(bank, count), wanted)
      assert_true(error < tolerance)
    }
  }
}

///|
let rate : @dsp.SampleRate = try! @dsp.SampleRate(48000.0)

///|
/// Three modes that are far apart.
fn bell() -> @dsp.ModalBank raise {
  ModalBank([
    ModeStep(hz=311.0, decay_seconds=1.0, rate),
    ModeStep(hz=1234.0, decay_seconds=0.6, rate),
    ModeStep(hz=5021.0, decay_seconds=0.3, rate),
  ])
}

///|
fn samples_of(bank : @dsp.ModalBank, count : Int32) -> Array[Double] {
  Array::makei(count, _ => bank.tick(0.0).to_double())
}

///|
test "a bank is the sum of its modes, each with what it takes and what is heard of it" {
  let steps = [
    @dsp.ModeStep(hz=311.0, decay_seconds=1.0, rate),
    ModeStep(hz=1234.0, decay_seconds=0.6, rate),
  ]
  let both = @dsp.ModalBank(steps)
  let alone = steps.map(step => @dsp.ModalBank([step]))
  // 0.5 * 0.5 and 2 * 0.25.
  both.set_strike(0, 0.5)
  both.set_pickup(0, 0.5)
  both.set_strike(1, 2.0)
  both.set_pickup(1, 0.25)
  let (first, second) = (rung(alone[0], 3000), rung(alone[1], 3000))
  let wanted = Array::makei(3000, i => 0.25 * first[i] + 0.5 * second[i])
  assert_true(farthest(rung(both, 3000), wanted) < 1.0e-6)
}

///|
test "another place to strike does not change what rings already, another pickup does" {
  let (bank, same) = (bell(), bell())
  ignore(rung(bank, 500))
  ignore(rung(same, 500))
  for mode in 0..<3 {
    bank.set_strike(mode, 0.1)
  }
  let tail = samples_of(same, 500)
  assert_eq(samples_of(bank, 500), tail)
  // Half as much of all is heard, and nothing else has changed.
  for mode in 0..<3 {
    bank.set_pickup(mode, 0.5)
  }
  assert_eq(samples_of(bank, 500), samples_of(same, 500).map(x => x / 2.0))
  for mode in 0..<3 {
    bank.set_pickup(mode, 1.0)
  }
  assert_eq(samples_of(bank, 500), samples_of(same, 500))
}

///|
test "a second strike adds to what rings" {
  let bank = bell()
  let first = rung(bank, 1300)
  let both = rung(bank, 1000)
  let (rests, alone) = (rung(bell(), 2300), rung(bell(), 1000))
  assert_true(first[1299] != 0.0)
  let wanted = Array::makei(1000, i => rests[1300 + i] + alone[i])
  assert_true(farthest(both, wanted) < 1.0e-5)
}

///|
test "a mode that is tuned while it rings goes on without a jump" {
  let bank = @dsp.ModalBank([ModeStep(hz=200.0, decay_seconds=2.0, rate)])
  let heard = rung(bank, 4000)
  let mut last = heard[3999]
  bank.set_step(0, ModeStep(hz=400.0, decay_seconds=2.0, rate))
  let mut crossings = 0
  let mut peak = 0.0
  for _ in 0..<4800 {
    let next = bank.tick(0.0).to_double()
    // A sine of 400 Hz moves by 0.0524 in a sample at most.
    assert_true((next - last).abs() < 0.0525)
    if last <= 0.0 && next > 0.0 {
      crossings += 1
    }
    last = next
    peak = peak.max(next.abs())
  }
  // It has fallen by 60 dB in 2 s, for the 4,000 samples before.
  assert_true((peak - @math.pow(0.001, 4000.0 / 96000.0)).abs() < 0.01)
  // 400 Hz for a tenth of a second.
  assert_true((crossings - 40).abs() <= 1)
}

///|
test "reset silences a bank, which is then as new, and leaves another alone" {
  let (bank, other) = (bell(), bell())
  bank.set_pickup(1, 0.3)
  bank.set_strike(2, 0.2)
  let first = rung(bank, 800)
  ignore(rung(other, 800))
  let rest = rung(bell(), 1600)[800:].to_owned()
  bank.reset()
  assert_true(samples_of(bank, 100).all(x => x == 0.0))
  assert_eq(rung(bank, 800), first)
  assert_eq(samples_of(other, 800), rest)
}

///|
test "a bank sounds the same in every block size" {
  let input = Array::makei(6000, i => if i % 1700 == 3 { 0.7 } else { 0.0 })
  let whole = {
    let bank = bell()
    input.map(x => bank.tick(Float::from_double(x)))
  }
  for sizes in [[6000], [64], [128], [1, 31, 512]] {
    let bank = bell()
    let out = @dsp.AudioBuffer::filled(6000)
    for i, x in input {
      out.set(i, Float::from_double(x))
    }
    for at = 0, block = 0; at < 6000; {
      let end = (at + sizes[block % sizes.length()]).min(6000)
      bank.process_in_place(out.mut_view(start=at, end~))
      continue end, block + 1
    }
    assert_eq(Array::makei(6000, i => out.get(i)), whole)
  }
}

///|
test "a mode outside its range is refused" {
  let refused = (hz : Double, decay_seconds : Double, rate : Double) => {
    try {
      ignore(@dsp.ModeStep(hz~, decay_seconds~, @dsp.SampleRate(rate)))
      false
    } catch {
      InvalidMode(_, _) => true
      _ => false
    }
  }
  for hz in [0.0, -1.0, 24000.0, @double.not_a_number, @double.infinity] {
    assert_true(refused(hz, 1.0, 48000.0))
  }
  for decay in [0.0, -1.0, 30.01, @double.not_a_number] {
    assert_true(refused(440.0, decay, 48000.0))
  }
  assert_false(refused(1.0, 30.0, 48000.0) || refused(23999.0, 1.0e-6, 48000.0))
  // In `Float` it would not get any quieter.
  assert_true(refused(440.0, 30.0, 1.0e9))
}

///|
test "a push that is not a number leaves a bank silent, not broken" {
  for bad in [@double.not_a_number, @double.infinity, 3.4e38] {
    let bank = bell()
    for mode in 0..<3 {
      bank.set_strike(mode, 4.0)
    }
    for _ in 0..<1000 {
      assert_true(bank.tick(Float::from_double(bad)).is_finite())
    }
    for mode in 0..<3 {
      bank.set_strike(mode, 1.0)
    }
    // It started again from silence by itself, or does so with the next sample.
    ignore(bank.tick(0.0))
    assert_eq(rung(bank, 500), rung(bell(), 500))
  }
}

///|
test "a weight that is not a number is ignored" {
  let bank = bell()
  for bad in [@double.not_a_number, @double.infinity, @double.neg_infinity] {
    bank.set_strike(1, Float::from_double(bad))
    bank.set_pickup(2, Float::from_double(bad))
  }
  assert_eq(rung(bank, 500), rung(bell(), 500))
}

///|
test "a mode falls to silence, and does not stay at the smallest numbers" {
  let bank = @dsp.ModalBank([ModeStep(hz=440.0, decay_seconds=0.01, rate)])
  // 60 dB in 480 samples: 1.0e-45 after 7,200.
  ignore(rung(bank, 8000))
  assert_true(samples_of(bank, 100).all(x => x == 0.0))
}

///|
/// The plate of rattle-B.mmm, whose modes ring `longer` times as long.
fn plate_bank(longer : Double) -> @dsp.ModalBank raise {
  let pairs = [
    (0.9996721207938687, 0.0119085297394783, 0.34),
    (0.9992619899883827, 0.0310102811584266, 0.17),
    (0.9982397163154870, 0.0548053915545113, 0.1133333333333333),
  ]
  let bank = @dsp.ModalBank(
    [
      for pair in pairs => {
        let (c, s, _) = pair
        let radius = @math.hypot(c, s)
        @dsp.ModeStep(
          hz=@math.atan2(s, c) / (2.0 * @math.PI) * 48000.0,
          decay_seconds=longer * @math.ln(0.001) / (@math.ln(radius) * 48000.0),
          rate,
        )
      }
    ],
  )
  for i, pair in pairs {
    bank.set_pickup(i, Float::from_double(pair.2))
  }
  bank
}

///|
test "six strikes on one plate touch the metal where the reference does, or a frame beside (#649)" {
  let strikes = [0, 13062, 22041, 27756, 31837, 34286]
  let bank = plate_bank(4.0)
  let reference = Plate(4.0, Reference)
  let (touched, wanted) = ([], [])
  let mut error = 0.0
  let mut previous = (0.0, 0.0)
  for frame in 0..<120000 {
    let push = if strikes.contains(frame) { 0.33 } else { 0.0 }
    let heard = bank.tick(Float::from_double(push)).to_double()
    let exact = reference.tick(push)
    error = error.max((heard - exact).abs())
    if previous.0 <= 0.2 && heard > 0.2 {
      touched.push(frame)
    }
    if previous.1 <= 0.2 && exact > 0.2 {
      wanted.push(frame)
    }
    previous = (heard, exact)
  }
  assert_eq(wanted, [22696, 27972, 28448, 28998, 30043, 30621, 31653, 34301])
  // At frame 30042 the exact plate is 2e-6 below the threshold, which is less than `Float`
  // can tell after so many samples.
  assert_eq(touched, [22696, 27972, 28448, 28998, 30042, 30621, 31653, 34301])
  assert_true(error < 5.0e-5)
}
