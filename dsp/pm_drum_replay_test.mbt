///|
test "a burst plays exactly its requested number of samples and retriggers from its peak" {
  for length in [0, 1, 5] {
    let env = Burst(2, length)
    assert_eq(env.tick(), 0.0F)
    env.start(0.5)
    env.start(1.0)
    let mut expected = 1.0F
    for n in 0..<(length + 2) {
      assert_eq(env.tick(), if n < length { expected } else { 0.0F })
      expected *= Float::from_double(@math.exp(-0.5))
    }
    assert_eq(env.left, 0)
    env.start(0.5)
    assert_eq(env.tick(), if length > 0 { 0.5F } else { 0.0F })
  }
}

///|
/// All steps and offsets in this fixture are less than half a turn.
/// Quantize through Double and index the phases without either oscillator.
fn drum_units(turns : Float) -> UInt32 {
  (turns.to_double() * 4294967296.0).to_int().reinterpret_as_uint()
}

///|
fn[T : DrumTone] check_strike(tone : T) -> Unit raise {
  let drum = PmDrum(tone)
  assert_eq(drum.tick(), 0.0F)
  drum.strike(0.25)
  for _ in 0..<128 {
    ignore(drum.tick())
  }
  drum.strike(0.5)
  drum.strike(1.0)
  let mut mod_phase = 0U
  let mut carrier_phase = 0U
  let mut level = 0.75F
  let mut index = 0.44F
  let mut pitch = 192.0F / 48000.0F
  let a = Float::from_double(@math.exp(-1.0 / 960.0))
  let b = Float::from_double(@math.exp(-1.0 / 384.0))
  let c = Float::from_double(@math.exp(-1.0 / 576.0))
  let expected = FixedArray::make(7700, 0.0F)
  let actual = FixedArray::make(7700, @float.not_a_number)
  for n in 0..<7700 {
    if n < 7680 {
      let turns = 144.0F / 48000.0F + (if n < 4608 { pitch } else { 0.0F })
      let offset = if n < 3072 {
        index * @trig.sine_of_q32(mod_phase)
      } else {
        0.0F
      }
      expected[n] = level *
        @trig.sine_of_q32(carrier_phase + drum_units(offset))
      mod_phase += drum_units(3.125F * turns)
      carrier_phase += drum_units(turns)
      level *= a
      index *= b
      pitch *= c
    }
    actual[n] = drum.tick()
  }
  check_clock_audio(
    expected[:],
    actual[:],
    "retrigger 0.5 then 1, unmodulated phase accumulators",
  )
  drum.strike(1.0)
  assert_eq(drum.tick(), 0.0F)
  assert_not_eq(drum.tick(), 0.0F)
  drum.strike(0.0)
  assert_eq(drum.tick(), 0.0F)
  drum.strike(1.0)
  for n in 0..<128 {
    assert_eq(drum.tick(), expected[n])
  }
}

///|
test "PM offsets affect only the read, with three independent finite time constants" {
  check_strike(StraightPM())
  check_strike(SerialPM())
}

///|
fn drum_run(base : Double, gain : Double) -> DrumTake raise {
  let direct = DrumTake(base, gain)
  let typed = DrumTake(base, gain)
  // Both renderers use the same constructor. Check the published score separately.
  let score : FixedArray[Float] = [
    1, 0, 0.45, 0, 0.75, 0.40, 0, 0.55, 1, 0, 0, 0.32, 0.72, 0, 0.50, 0.38,
  ]
  assert_eq(direct.pattern, score)
  assert_eq(typed.pattern, score)
  let first = PmDrum(StraightPM())
  let second = PmDrum(SerialPM())
  let blocks = [31, 0, 512, 79, 1, 131]
  let context = "PM base \{base}, gain \{gain}, single vs \{repr(blocks)}"
  for n in 0..<DRUM_FRAMES {
    // A one-frame rate error can leave every integer crossing unchanged.
    // Check the advance itself against the value active before observing n.
    let starting = direct.phase
    let active = direct.speed
    direct.block(first, n + 1)
    let previous = if starting >= 48000.0 {
      starting - 48000.0
    } else {
      starting
    }
    let expected = previous + active
    guard direct.phase == expected else {
      fail(
        "\{context} frame \{n}, speed \{active}: expected phase \{expected}, got \{direct.phase}",
      )
    }
  }
  for i = 0; typed.frame < DRUM_FRAMES; i = (i + 1) % blocks.length() {
    typed.block(second, (typed.frame + blocks[i]).min(DRUM_FRAMES))
  }
  check_clock_audio(direct.audio[:], typed.audio[:], context)
  assert_eq(direct.steps, typed.steps)
  assert_eq(direct.phase, typed.phase)
  assert_eq(direct.speed, typed.speed)
  // Independent unwrapped integral of the rates from each completed window.
  let mut time = 0.0
  let mut speed = base
  let mut cell = 0
  for w in 0..<direct.rates.length() {
    guard speed.is_finite() &&
      direct.rates[w] == speed &&
      typed.rates[w] == speed else {
      fail(
        "\{context} frame \{48*w}, expected speed \{speed}, got \{direct.rates[w]}/\{typed.rates[w]}",
      )
    }
    let mut sum = 0.0
    for n in (w * 48)..<((w + 1) * 48) {
      if time >= cell.to_double() * 48000.0 {
        guard direct.cells[cell] == n && typed.cells[cell] == n else {
          fail(
            "\{context} cell \{cell}, expected frame \{n}, got \{direct.cells[cell]}/\{typed.cells[cell]}",
          )
        }
        cell += 1
      }
      time += speed
      sum += direct.audio[n].to_double().abs()
    }
    speed = base + gain * (sum / 48.0)
  }
  assert_eq(cell, direct.steps)
  assert_eq(direct.speed, speed)
  direct
}

///|
/// The cell trace includes rests. Select sounded steps after rendering.
fn DrumTake::hit_frames(self : DrumTake) -> Array[Int32] {
  let hits = []
  for i in 0..<self.steps {
    if self.pattern[i % self.pattern.length()] > 0.0F {
      hits.push(self.cells[i])
    }
  }
  hits
}

///|
test "the level return moves the rhythm even against a constant clock with matched mean speed" {
  let fixed = drum_run(8.0, 0.0)
  let coupled = drum_run(8.0, 20.0)
  let matched = drum_run(coupled.mean_rate(), 0.0)
  assert_eq(fixed.steps, 96)
  let fixed_hits = fixed.hit_frames()
  let coupled_hits = coupled.hit_frames()
  let matched_hits = matched.hit_frames()
  assert_eq(fixed_hits.length(), 60)
  assert_eq(coupled_hits.length(), 65)
  assert_eq(matched_hits.length(), 65)
  assert_eq(coupled_hits[0], 0)
  assert_eq(matched_hits[0], 0)
  assert_eq(fixed_hits[1], 12000)
  assert_eq(coupled_hits[1], 10862)
  assert_eq(matched_hits[1], 11127)
  // Swapping the rest in cell 10 with cell 11 moves this hit by 6000 frames.
  assert_eq(coupled_hits[6], 61260)
  let mut earliest = 0
  let mut latest = 0
  for i in 1..<coupled_hits.length() {
    let shift = coupled_hits[i] - matched_hits[i]
    guard shift != 0 else {
      fail("hit \{i + 1} did not move from frame \{matched_hits[i]}")
    }
    earliest = earliest.min(shift)
    latest = latest.max(shift)
  }
  assert_eq(earliest, -328)
  assert_eq(latest, 408)
  assert_eq(coupled.rates[0], fixed.rates[0])
  assert_true(coupled.rates[1] > fixed.rates[1])
  assert_true((coupled.mean_rate() - matched.mean_rate()).abs() < 1.0e-11)
  assert_eq(coupled.steps, matched.steps)
  // The second sounded step is cell 2. Its phase-zero first sample is silent.
  for other in [fixed, matched] {
    check_clock_audio(
      coupled.audio[:],
      other.audio[:],
      "level return vs fixed \{other.base}",
      first=coupled_hits[1] + 1,
    )
  }
}
