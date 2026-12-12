// The precomputed Double Adsr against `dsp`'s, and the accumulated Float one.

///|
fn stage_time(samples : Double) -> @dsp.StageTime {
  @dsp.StageTime::from_valid(samples / RATE, rate48())
}

///|
/// The samples `StageTime` holds for `samples`.
fn held(samples : Double) -> Double {
  samples / RATE * RATE
}

///|
fn stage_samples(bits : UInt32) -> Double {
  match bits % 4 {
    0 => 0.0
    1 => (bits / 4 % 1000).reinterpret_as_int().to_double() / 1000.0
    2 => (bits / 4 % 64).reinterpret_as_int().to_double()
    _ => (bits / 4 % 96000).reinterpret_as_int().to_double() / 1.5
  }
}

///|
fn sustain_of(bits : UInt32) -> Double {
  match bits % 5 {
    0 => 0.0
    1 => 1.0
    _ => (bits / 5 % 1001).reinterpret_as_int().to_double() / 1000.0
  }
}

///|
test "precomputing the Adsr increments leaves every level the same bits" {
  @qc.quick_check_fn((input : (UInt32, UInt32, UInt32, UInt32, Array[UInt32])) => {
    let (a, d, s, r, events) = input
    let configure = (
      bits : UInt32,
      production : @dsp.Adsr,
      variant : @study.AdsrDouble,
    ) => {
      let (attack, decay, sustain, release) = (
        stage_samples(bits / 8),
        stage_samples(bits / 3),
        sustain_of(bits / 5),
        stage_samples(bits / 7),
      )
      production.configure(
        attack=stage_time(attack),
        decay=stage_time(decay),
        sustain=@dsp.SustainLevel::from_valid(sustain),
        release=stage_time(release),
      )
      variant.configure(
        attack=held(attack),
        decay=held(decay),
        sustain~,
        release=held(release),
      )
    }
    let production = @dsp.Adsr(
      attack=stage_time(stage_samples(a)),
      decay=stage_time(stage_samples(d)),
      sustain=@dsp.SustainLevel::from_valid(sustain_of(s)),
      release=stage_time(stage_samples(r)),
    )
    let variant = @study.AdsrDouble(
      attack=held(stage_samples(a)),
      decay=held(stage_samples(d)),
      sustain=sustain_of(s),
      release=held(stage_samples(r)),
    )
    let mut same = true
    for event in events {
      match event % 9 {
        0 => {
          production.gate_on()
          variant.gate_on()
        }
        1 => {
          production.gate_off()
          variant.gate_off()
        }
        2 => configure(event, production, variant)
        3 => {
          production.reset()
          variant.reset()
        }
        4 => {
          // Copy from a pair with other lengths, struck and ticked apart.
          let other_production = @dsp.Adsr(
            attack=stage_time(stage_samples(event >> 4)),
            decay=stage_time(stage_samples(event >> 8)),
            sustain=@dsp.SustainLevel::from_valid(sustain_of(event >> 12)),
            release=stage_time(stage_samples(event >> 16)),
          )
          let other_variant = @study.AdsrDouble(
            attack=held(stage_samples(event >> 4)),
            decay=held(stage_samples(event >> 8)),
            sustain=sustain_of(event >> 12),
            release=held(stage_samples(event >> 16)),
          )
          other_production.gate_on()
          other_variant.gate_on()
          for _ in 0..<(event >> 20).reinterpret_as_int() {
            ignore(other_production.tick())
            ignore(other_variant.tick())
          }
          if event % 2 == 0 {
            other_production.gate_off()
            other_variant.gate_off()
            ignore(other_production.tick())
            ignore(other_variant.tick())
          }
          production.copy_state_from(other_production)
          variant.copy_state_from(other_variant)
        }
        _ =>
          for _ in 0..<(event / 9 % 3000).reinterpret_as_int() {
            same = same &&
              production.tick().reinterpret_as_uint() ==
              variant.tick().reinterpret_as_uint() &&
              production.level().reinterpret_as_uint64() ==
              variant.level().reinterpret_as_uint64()
          }
      }
    }
    same
  })
}

///|
test "measured: a 60 s decay at 32 kHz in ticks, accumulated in Double (dsp) and in Float" {
  let rate = @dsp.SampleRate(32000.0) catch { _ => panic() }
  let production = @dsp.Adsr(
    attack=@dsp.StageTime::from_valid(0.0, rate),
    decay=@dsp.StageTime::from_valid(60.0, rate),
    sustain=@dsp.SustainLevel::from_valid(0.0),
    release=@dsp.StageTime::from_valid(0.0, rate),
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
