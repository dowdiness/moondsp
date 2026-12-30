// #396. The derived operations against the shipped and direct ones, and
// against references indexed by absolute frame.
// See ../docs/development/2026-12-22-dsp-derived-temporal.md.

///|
test "one update is a low-pass, a target follower and a decay, by what it reads and when" {
  let x = trial_input(4099)
  let pole = Pole(0.02)
  let leak = Leak::over(960.0)
  check_clock_audio(
    x.map(v => pole.tick(v))[:],
    x.map(v => leak.tick(v))[:],
    "low-pass",
  )
  // Follow a held 1 and let go of 1. The first counts this frame's target,
  // the second plays its start first, so it is one frame behind 1 - follow.
  let follow = Leak::over(960.0)
  let release = Leak::over(960.0)
  Curve::begin(release, 1.0F, 0)
  assert_eq(Curve::next(release, 0), 1.0F)
  for n in 1..<=9600 {
    let rising = follow.tick(1.0F).to_double()
    let falling = Curve::next(release, 0).to_double()
    let exact = @math.exp(-n.to_double() / 960.0)
    guard (falling - exact).abs() < 2.0e-5 &&
      (1.0 - rising - exact).abs() < 5.0e-5 else {
      fail(
        "frame \{n}: expected \{exact}, fell to \{falling}, rose to \{rising}",
      )
    }
  }
}

///|
/// Glide 440 to 880 Hz. The Float recurrence runs until its value stops
/// changing. Returns its frames, its distance from the target in cents, and
/// the frames `StepSmoother` takes to land.
fn glide_rest(seconds : Double) -> (Int32, Double, Int32) raise {
  let from = step(440.0)
  let to = step(880.0)
  let leak = Leak::over(seconds * RATE_HZ)
  leak.value = Float::from_double(from.turns())
  let target = Float::from_double(to.turns())
  let limit = (40.0 * seconds * RATE_HZ).to_int()
  let mut rest = 0
  while rest < limit {
    let before = leak.value
    if leak.tick(target) == before {
      break
    }
    rest += 1
  }
  let shipped = @dsp.StepSmoother(
    from,
    smoothing=@dsp.SmoothingTime::seconds(seconds, rate48()),
  )
  shipped.set_target(to)
  let mut landed = 0
  while landed < limit && shipped.current() != to {
    ignore(shipped.tick())
    landed += 1
  }
  assert_true(rest < limit && shipped.current() == to)
  let ratio = leak.value.to_double() / target.to_double()
  (rest, 1200.0 * @math.log2(ratio), landed)
}

///|
test "a Float follower stops short of its target, where StepSmoother lands on it" {
  for
    (seconds, frames, lands, low, high) in [
      (0.02, 8754, 17344, -0.14, -0.13),
      (1.0, 248959, 867123, -7.1, -7.0),
    ] {
    let (rest, cents, landed) = glide_rest(seconds)
    assert_eq(rest, frames)
    guard cents > low && cents < high else {
      fail("\{seconds} s: rested \{cents} cents from the target")
    }
    assert_eq(landed, lands)
  }
}

///|
test "a decay without a length never ends: it holds a subnormal" {
  let tail = Leak::over(960.0)
  tail.value = 1.0
  let mut frames = 0
  while frames < 200000 {
    let before = tail.value
    if tail.tick(0.0F) == before {
      break
    }
    frames += 1
  }
  assert_eq(frames, 93110)
  assert_eq(tail.value.reinterpret_as_uint(), 480U)
}

///|
test "time constant, 60 dB time and length are three different numbers" {
  let level = (leak : Leak, frames : Int32) => {
    leak.value = 1.0
    for _ in 0..<frames {
      leak.pull(0.0F)
    }
    leak.value.to_double()
  }
  assert_true((level(Leak::over(960.0), 960) - @math.exp(-1.0)).abs() < 1.0e-5)
  assert_true((level(Leak::t60(4800.0), 4800) - 0.001).abs() < 1.0e-7)
  // The drum's lengths are 8 time constants: its last step to zero is about
  // -69 dB below the peak, not silence reached by the curve.
  let cut = level(Leak::over(960.0), 7679)
  assert_true((20.0 * @math.log10(cut) + 69.5).abs() < 0.1)
}

///|
test "DuckEnvelope is the same decay with a level floor instead of a length" {
  let duck = @dsp.DuckEnvelope(rate48(), release_seconds=0.01)
  let shipped = @dsp.AudioBuffer::filled(8000)
  duck.trigger()
  duck.fill(shipped.mut_view())
  let expected = FixedArray::makei(8000, i => shipped.get(i))
  let mut length = 0
  while expected[length] > 0.0F {
    length += 1
  }
  // ln(1e6) * 480 = 6631.4
  assert_eq(length, 6632)
  let decay = Decay(Leak::over(480.0), length)
  decay.start(1.0F)
  let actual = FixedArray::makei(8000, _ => decay.tick())
  check_clock_audio(expected[:], actual[:], "duck")
}

///|
/// One tick a frame. Strikes on a frame apply in the order given.
fn[C : Curve] play_decay(
  decay : Decay[C],
  strikes : Array[(Int32, Float)],
  frames : Int32,
) -> FixedArray[Float] {
  FixedArray::makei(frames, n => {
    for (at, peak) in strikes {
      if at == n {
        decay.start(peak)
      }
    }
    decay.tick()
  })
}

///|
test "a leaking decay is Burst, for lengths 0, 1 and longer, restrikes and stops" {
  // A later strike on the same frame wins. A zero strike stops the decay.
  let strikes = [
    (3, 0.5F),
    (3, 1.0F),
    (40, 0.25F),
    (90, -0.75F),
    (95, 0.0F),
    (127, 1.0F),
  ]
  for length in [0, 1, 2, 48, 200] {
    let burst = Burst(20, length)
    let expected = FixedArray::makei(128, n => {
      for (at, peak) in strikes {
        if at == n {
          burst.start(peak)
        }
      }
      burst.tick()
    })
    let actual = play_decay(Decay(Leak::over(20.0), length), strikes, 128)
    check_clock_audio(expected[:], actual[:], "length \{length}")
    assert_eq(actual[3], if length > 0 { 1.0F } else { 0.0F })
    assert_eq(actual[127], if length > 0 { 1.0F } else { 0.0F })
    assert_eq(actual[96], 0.0F)
  }
}

///|
test "a negative decay that underflows ends in +0, where Burst ends in -0" {
  let burst = Burst(1, 200)
  let decay = Decay(Leak::over(1.0), 200)
  burst.start(-1.0F)
  decay.start(-1.0F)
  for n in 0..<200 {
    let expected = burst.tick()
    let actual = decay.tick()
    assert_eq(actual, expected)
    assert_eq(
      actual.reinterpret_as_uint() == expected.reinterpret_as_uint(),
      n < 104,
    )
  }
}

///|
test "a line is Adsr's decay read before its tick, so Adsr's own output is one frame ahead" {
  for length in [1, 2, 3, 48, 4800] {
    let line = Decay(Line(), length)
    line.start(1.0F)
    let derived = FixedArray::makei(length + 3, _ => line.tick())
    let early = envelope(0, length, 0.0, 0)
    let shipped = envelope(0, length, 0.0, 0)
    early.gate_on()
    shipped.gate_on()
    let levels = FixedArray::makei(length + 3, _ => {
      let level = early.level()
      ignore(early.tick())
      level
    })
    let ticks = FixedArray::makei(length + 2, _ => shipped.tick())
    check_clock_audio(derived[:], levels[:], "level, length \{length}")
    check_clock_audio(derived[1:], ticks[:], "tick, length \{length}")
    assert_eq(derived[0], 1.0F)
    assert_eq(derived[length - 1] > 0.0F, true)
    assert_eq(derived[length], 0.0F)
    // Adsr spends its last frame on the exact zero.
    assert_eq(ticks[length - 1], 0.0F)
  }
}

///|
test "a restrike jumps to its peak, where an Adsr attack continues from its level" {
  let decay = Decay(Line(), 100)
  decay.start(1.0F)
  let env = envelope(10, 100, 0.0, 0)
  env.gate_on()
  for _ in 0..<60 {
    ignore(decay.tick())
    ignore(env.tick())
  }
  let low = decay.tick()
  assert_eq(low, 40.0F * (1.0F / 100.0F))
  decay.start(1.0F)
  assert_eq(decay.tick(), 1.0F)
  let mut previous = env.level()
  assert_eq(previous, 0.5F)
  env.gate_on()
  assert_eq(env.level(), previous)
  for _ in 0..<5 {
    let y = env.tick()
    assert_true(y > previous && y - previous < 0.1001F)
    previous = y
  }
  assert_eq(previous, 1.0F)
}

///|
/// Each frame indexed from the last strike at or before it.
fn decay_reference(
  strikes : Array[(Int32, Float)],
  frames : Int32,
  length : Int32,
  shape : (Float, Int32) -> Float,
) -> FixedArray[Float] {
  FixedArray::makei(frames, n => {
    let mut start = -1
    let mut peak = 0.0F
    for (at, value) in strikes {
      if at <= n {
        start = at
        peak = value
      }
    }
    if start < 0 || n - start >= length {
      0.0F
    } else {
      shape(peak, n - start)
    }
  })
}

///|
/// Whole uninterrupted runs between strikes and block ends.
fn[C : Curve] split_decay(
  decay : Decay[C],
  strikes : Array[(Int32, Float)],
  frames : Int32,
  sizes : Array[Int32],
) -> FixedArray[Float] {
  let y = FixedArray::make(frames, @float.not_a_number)
  let mut next = 0
  let mut start = 0
  for i = 0; start < frames; i = (i + 1) % sizes.length() {
    let end = (start + sizes[i]).min(frames)
    let mut n = start
    while n < end {
      while next < strikes.length() && strikes[next].0 == n {
        decay.start(strikes[next].1)
        next += 1
      }
      let until = if next < strikes.length() {
        strikes[next].0.min(end)
      } else {
        end
      }
      for k in n..<until {
        y[k] = decay.tick()
      }
      n = until
    }
    start = end
  }
  y
}

///|
test "prop: strikes on any frames sound the same in any blocks, finite, and as indexed by age" {
  @qc.quick_check_fn_error(fn(input : (UInt32, Array[(UInt32, UInt32)])) raise {
    let frames = 400
    let length = (mix(input.0, 0U) % 130U).reinterpret_as_int()
    let strikes : Array[(Int32, Float)] = input.1.map(s => {
      (
        (s.0 % 400U).reinterpret_as_int(),
        Float::from_int((s.1 % 9U).reinterpret_as_int()) / 8.0F,
      )
    })
    // Keep the generated order of strikes that share a frame.
    strikes.mut_view().stable_sort_by((a, b) => a.0.compare(b.0))
    let sizes = [
      1 + (mix(input.0, 1U) % 64U).reinterpret_as_int(),
      0,
      1 + (mix(input.0, 2U) % 200U).reinterpret_as_int(),
    ]
    let retain = Float::from_double(@math.exp(-1.0 / 20.0))
    let leak = decay_reference(strikes, frames, length, (peak, age) => {
      let mut level = peak
      for _ in 0..<age {
        level *= retain
      }
      level
    })
    let line = decay_reference(strikes, frames, length, (peak, age) => {
      if age == 0 {
        peak
      } else {
        Float::from_int(length - age) * (peak / Float::from_int(length))
      }
    })
    for blocks in [[1], [frames], sizes] {
      let context = "length \{length}, strikes \{repr(strikes)}, blocks \{repr(blocks)}"
      let a = split_decay(
        Decay(Leak::over(20.0), length),
        strikes,
        frames,
        blocks,
      )
      let b = split_decay(Decay(Line(), length), strikes, frames, blocks)
      check_clock_audio(leak[:], a[:], "leak, \{context}")
      check_clock_audio(line[:], b[:], "line, \{context}")
    }
  })
}

///|
test "prop: turn_units is PhaseStep's rule for every finite binary32" {
  @qc.quick_check_fn_error(
    fn(bits : UInt32) raise {
      let turns = Float::reinterpret_from_uint(bits)
      guard turns.is_finite() else { return }
      let shipped = @dsp.PhaseStep::from_float_turns(turns).turns() * 0x1.0p32
      assert_eq(turn_units(turns).reinterpret_as_int().to_double(), shipped)
    },
    max_success=2000,
  )
  for
    turns in [0.0F, 0.49999997, 0.5, -0.5, 0.50000006, -0.50000006, 1.0, -7.75] {
    assert_eq(
      turn_units(turns).reinterpret_as_int().to_double(),
      @dsp.PhaseStep::from_float_turns(turns).turns() * 0x1.0p32,
    )
  }
}

///|
test "prop: an accumulator and an offset read are Oscillator, at either step sign, with an unbent phase" {
  @qc.quick_check_fn_error(fn(seed : UInt32) raise {
    // Steps in (-2, 2) turns and offsets up to 8 turns either way.
    let steps = Float::from_int(mix(seed, 1U).reinterpret_as_int()) * 0x1.0p-30F
    let units = turn_units(steps)
    let step = @dsp.PhaseStep::from_float_turns(steps)
    let turn = Turn()
    let sine = @dsp.Oscillator()
    let triangle = @dsp.Oscillator()
    for n in 0U..<300U {
      let offset = Float::from_int(mix(seed, n + 2U).reinterpret_as_int()) *
        0x1.0p-28F
      // One accumulator, two readers. Neither read may move it.
      let phase = turn.advance(units)
      let read = phase + turn_units(offset)
      let folded = if read < 0x80000000U { read } else { 0U - read }
      let ramp = Float::from_int((folded - 0x40000000U).reinterpret_as_int()) *
        0x1.0p-30F
      assert_eq(
        @trig.sine_of_q32(read),
        sine.tick_sine_offset(step~, phase_offset_turns=offset),
      )
      assert_eq(
        ramp,
        triangle.tick_waveform_offset(
          waveform=Triangle,
          step~,
          phase_offset_turns=offset,
        ),
      )
      assert_eq(turn.phase, (n + 1U) * units)
      assert_eq(turn.phase.to_double() * 0x1.0p-32, sine.phase())
    }
  })
}

///|
test "a non-finite offset is a zero offset here and one NaN sample in Oscillator" {
  let osc = @dsp.Oscillator()
  let offset = @float.not_a_number
  let y = osc.tick_sine_offset(step=step(440.0), phase_offset_turns=offset)
  assert_true(y.is_nan())
  assert_eq(turn_units(offset), 0U)
  assert_eq(turn_units(@float.infinity), 0U)
}

///|
/// Strikes from silence, on top of a tail and twice on one frame, then a
/// zero strike that cuts a tail.
fn hit_velocity(n : Int32) -> Array[Float] {
  match n {
    7 => [1.0]
    2000 => [0.45, 0.75]
    9000 => [0.32]
    12000 => [0.0]
    17500 => [1.0]
    _ => []
  }
}

///|
const HIT_FRAMES : Int32 = 26000

///|
test "the derived hit is the direct PM drum, and changing its modulation curve touches nothing else" {
  let direct = PmDrum(StraightPM())
  let derived = DerivedHit(Decay(Leak::over(384.0), 3072))
  let variant = DerivedHit(Decay(Line(), 3072))
  let expected = FixedArray::make(HIT_FRAMES, @float.not_a_number)
  let actual = expected.copy()
  let changed = expected.copy()
  for n in 0..<HIT_FRAMES {
    for velocity in hit_velocity(n) {
      direct.strike(velocity)
      derived.strike(velocity)
      variant.strike(velocity)
    }
    expected[n] = direct.tick()
    actual[n] = derived.tick()
    changed[n] = variant.tick()
    if n == 12000 {
      // A stop rewinds too, though nothing is heard of it.
      assert_eq(direct.tone.carrier.phase(), 0.0)
      assert_eq(direct.tone.modulator.phase(), 0.0)
      assert_eq(derived.tone.carrier.phase, 0)
      assert_eq(derived.tone.modulator.phase, 0)
    }
    // The voice's clocks, level and pitch do not see the modulation curve.
    assert_eq(derived.tone.carrier.phase, variant.tone.carrier.phase)
    assert_eq(derived.tone.modulator.phase, variant.tone.modulator.phase)
    assert_eq(derived.volume.left, variant.volume.left)
    assert_eq(derived.volume.curve.value, variant.volume.curve.value)
    assert_eq(derived.drop.curve.value, variant.drop.curve.value)
  }
  check_clock_audio(expected[:], actual[:], "direct vs derived hit")
  // At the strike both curves are at the same peak and the modulator is at
  // zero. One frame later the curves have parted and the modulator is not.
  check_clock_audio(expected[:], changed[:], "leak vs line index", first=8)
}
