// The pinned pre-C1 Double Adsr and the accumulated Float one.

///|
/// The samples held by the pre-C1 `StageTime` for this duration.
fn held(samples : Double) -> Double {
  samples / RATE * RATE
}

///|
test "measured: a 60 s decay at 32 kHz in ticks, accumulated in Double and in Float" {
  let production = @study.AdsrDouble(
    attack=0.0,
    decay=1920000.0,
    sustain=0.0,
    release=0.0,
  )
  let accumulating = @study.AdsrFloat(
    attack=0.0,
    decay=1920000.0,
    sustain=0.0,
    release=0.0,
  )
  production.gate_on()
  accumulating.gate_on()
  let mut production_ticks = 0
  while !(production.stage() is Sustain) {
    ignore(production.tick())
    production_ticks += 1
  }
  let mut float_ticks = 0
  while accumulating.stage() != Sustain {
    ignore(accumulating.tick())
    float_ticks += 1
  }
  // The exact count, which the candidate envelope takes, is 1,920,000.
  inspect(
    production_ticks,
    content=(
      #|1920000
    ),
  )
  inspect(
    float_ticks,
    content=(
      #|1904915
    ),
  )
}
