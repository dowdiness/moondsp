// Main package for docs/performance/float-study/voice-m33-count.py. It runs
// Sapling's own calibration parts (float_mul_add, float_sin_poly,
// osc_q32_f_poly, timed in the same firmware image as the voice) and the
// HitVoice built from `dsp`'s parts, with a marker call between runs so an emulator can
// count the Cortex-M33 instructions each executes. Blocks 0-5 strike every
// block, alternating STRIKE's Kick and Snare as the board's
// `fv_strike_voice_struck` does; blocks 6-7 render a voice never struck.

///|
extern "c" fn marker(block : Int32) -> Unit = "fv_marker"

///|
/// Sapling's `time_runs` inner loop (dsp_bench_pico2h_backend/main.mbt at
/// 1d61b1d): `calls` calls of `body` through a closure, summed in its type.
fn[T : Add + Default] run_calls(calls : Int32, body : () -> T) -> T {
  let mut sum = Default::default()
  for _ in 0..<calls {
    sum = sum + body()
  }
  sum
}

///|
/// Sapling's `sin_poly_f`, unchanged.
fn sin_poly_f(x : Float) -> Float {
  let pi = Float::from_double(@math.PI)
  let half_pi = pi * 0.5
  let x = if x > half_pi { pi - x } else if x < -half_pi { -pi - x } else { x }
  let x2 = x * x
  x *
  (
    1.0 +
    x2 *
    (
      -0.16666666666666666 +
      x2 *
      (
        0.008333333333333333 +
        x2 * (-1.984126984126984e-4 + x2 * 2.7557319223985893e-6)
      )
    )
  )
}

///|
priv struct FixedPhase {
  mut turns : UInt32
  step : UInt32
}

///|
fn FixedPhase::advance(self : FixedPhase) -> Float {
  self.turns = self.turns + self.step
  Float::from_int(self.turns.reinterpret_as_int()) *
  Float::from_double(2.3283064365386963e-10)
}

///|
fn main {
  try {
    // Calibration: Sapling's parts, called through closures in an array as
    // Sapling's `measure` does.
    let calls = 1024
    let mut x : Float = 0.5
    let pi = Float::from_double(@math.PI)
    let mut poly_phase : Float = 0.0
    let fixed : FixedPhase = { turns: 0, step: 23410256, }
    let parts : Array[() -> Float] = [
      () => 0.0,
      () => {
        x = x * 0.999 + 0.001
        x
      },
      () => {
        poly_phase = if poly_phase >= pi {
          poly_phase - 2.0 * pi
        } else {
          poly_phase + 0.01
        }
        sin_poly_f(poly_phase)
      },
      () => sin_poly_f(fixed.advance() * Float::from_double(6.283185307179586)),
    ]
    let mut keep : Float = 0.0
    for i, part in parts {
      marker(100 + i)
      keep = keep + run_calls(calls, part)
    }
    marker(104)
    // The voice at 32 kHz with STRIKE's Kick and Snare
    // (`strike_patch().voice_spec`, Sapling 38ac873), converted as the
    // board's `float_tuning` converts them.
    let rate = @dsp.SampleRate(32000.0)
    let tuning = (
      hz : Double,
      ratio : Double,
      index_rad : Double,
      decay_s : Double,
      drop_semitones : Double,
    ) => {
      @hit_voice.HitTuning(
        step_turns=hz / 32000.0,
        ratio~,
        peak_turns=index_rad / (2.0 * @math.PI),
        decay_s~,
        depth_decay_share=0.3,
        pitch_drop_ratio=@math.pow(2.0, drop_semitones / 12.0),
        pitch_drop_decay_s=0.035,
        drive=1.0,
        sample_rate=rate,
      )
    }
    let kick = tuning(
      89.34776359918588, 1.05, 0.6000000000000001, 0.5023772863019161, 12.0,
    )
    let snare = tuning(
      252.7136380993477, 2.0, 4.0, 0.28250750892455095, 7.199999999999999,
    )
    let voice = @hit_voice.HitVoice(
      attack_s=0.003,
      sample_rate=rate,
      tuning=kick,
    )
    let render_voice = @hit_voice.HitVoice(
      attack_s=0.003,
      sample_rate=rate,
      tuning=kick,
    )
    let idle = @hit_voice.HitVoice(
      attack_s=0.003,
      sample_rate=rate,
      tuning=kick,
    )
    let idle_render = @hit_voice.HitVoice(
      attack_s=0.003,
      sample_rate=rate,
      tuning=kick,
    )
    let block = FixedArray::make(256, (0.0 : Float))
    // Match Sapling's fv_strike_voice_struck / idle: one tick closure call per
    // sample, with the alternating strike in the first call of each block.
    for b in 0..<6 {
      marker(b)
      let tuning = if b % 2 == 0 { kick } else { snare }
      let mut calls = 0
      keep = keep +
        run_calls(256, () => {
          if calls == 0 {
            voice.strike(tuning)
          }
          calls += 1
          voice.tick()
        })
    }
    for b in 6..<8 {
      marker(b)
      keep = keep + run_calls(256, () => idle.tick())
    }
    // Keep render() as a separate renderer-path comparison. tick() now has
    // multiple call sites, so its closure form is not render-only/inlined.
    for b in 0..<6 {
      marker(20 + b)
      render_voice.strike(if b % 2 == 0 { kick } else { snare })
      render_voice.render(block)
    }
    for b in 6..<8 {
      marker(20 + b)
      idle_render.render(block)
    }
    marker(8)
    marker(Float::to_int(block[0] * 1000.0 + keep))
  } catch {
    _ => abort("a probe setting was refused")
  }
}
