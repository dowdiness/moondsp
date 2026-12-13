///|
fn fractional_delay_tick_fixture(
  capacity : Int32,
  delay_samples : Double,
) -> FractionalDelayLine {
  FractionalDelayLine(
    FractionalDelaySamples::assume_valid(samples=delay_samples, capacity~),
    feedback=FeedbackAmount::assume_valid(0.3),
  )
}

///|
fn warm_fractional_delay_ticks(
  delay : FractionalDelayLine,
  ticks : Int32,
) -> Unit {
  for _ in 0..<ticks {
    ignore(delay.tick(1.0))
  }
}

///|
fn fractional_tick16(delay : FractionalDelayLine) -> Unit {
  for _ in 0..<16 {
    ignore(delay.tick(0.0))
  }
}

///|
fn fractional_mod_tick16(delay : FractionalDelayLine) -> Unit {
  for i in 0..<16 {
    let offset = 2400.25 + i.to_double() * 0.0625
    ignore(delay.tick_with_delay(0.0, offset))
  }
}

///|
/// Compare steady-state integer `DelayLine` against `FractionalDelayLine`
/// (integer offset, fractional offset, and per-sample modulated delay).
test "bench/dsp/fractional_delay_vs_integer" (b : @bench.T) {
  let integer = DelayLine(
    DelaySamples::assume_valid(samples=2400, capacity=4800),
    feedback=FeedbackAmount::assume_valid(0.3),
  )
  let frac_int = fractional_delay_tick_fixture(4800, 2400.0)
  let frac_half = fractional_delay_tick_fixture(4800, 2400.5)
  let frac_mod = fractional_delay_tick_fixture(4800, 2400.5)

  for _ in 0..<9600 {
    ignore(integer.tick(1.0))
  }
  warm_fractional_delay_ticks(frac_int, 9600)
  warm_fractional_delay_ticks(frac_half, 9600)
  warm_fractional_delay_ticks(frac_mod, 9600)

  b.bench(name="integer_tick16_cap_4800", fn() {
    for _ in 0..<16 {
      ignore(integer.tick(0.0))
    }
  })
  b.bench(name="fractional_exact_int_tick16_cap_4800", fn() {
    fractional_tick16(frac_int)
  })
  b.bench(name="fractional_half_tick16_cap_4800", fn() {
    fractional_tick16(frac_half)
  })
  b.bench(name="fractional_modulated_tick16_cap_4800", fn() {
    fractional_mod_tick16(frac_mod)
  })
}
