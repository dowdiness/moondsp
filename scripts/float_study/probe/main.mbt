// Main package for docs/performance/float-study/voice-codegen.py: it drives
// proto/float_voice on every backend, so the generated wasm-gc and JS for
// each candidate can be read. It prints one sum, so the work is kept.

///|
fn main {
  try {
    let rate = @float_voice.SampleRate(48000.0)
    let tuning = (hz : Double, drop : Double) => {
      @study.HitTuning(
        step_turns=hz / 48000.0,
        ratio=1.5,
        peak_turns=0.5,
        decay_s=0.3,
        depth_decay_share=0.3,
        pitch_drop_ratio=drop,
        pitch_drop_decay_s=0.035,
        drive=1.5,
        sample_rate=rate,
      )
    }
    let kick = tuning(55.0, 2.0)
    let snare = tuning(180.0, 1.0)
    let voice = @study.HitVoice(attack_s=0.003, sample_rate=rate, tuning=kick)
    let smoothing = @float_voice.Smoothing::of_seconds(0.02, rate)
    let low = @float_voice.StepQ32::from_turns(220.0 / 48000.0)
    let high = @float_voice.StepQ32::from_turns(440.0 / 48000.0)
    let fixed = @float_voice.OscQ32()
    let glide = @float_voice.StepSmoother(low, smoothing~)
    let ticks = @float_voice.Ticks::of_count
    let ramp = @float_voice.Ramp(0.0, length=ticks(144))
    let env = @float_voice.Envelope(
      attack=ticks(144),
      decay=ticks(4800),
      sustain=@float_voice.SustainLevel(0.5),
      release=ticks(960),
    )
    let float_osc = @study.OscFloat()
    let float_adsr = @study.AdsrFloat(
      attack=0.003,
      decay=0.3,
      sustain=0.5,
      release=0.1,
    )
    float_adsr.gate_on()
    let mut float_sum : Float = 0.0
    for _ in 0..<128 {
      float_sum = float_sum +
        float_osc.tick_sine(step=220.0 / 48000.0) +
        float_adsr.tick()
    }
    float_adsr.gate_off()
    float_sum = float_sum + float_adsr.tick()
    let block = FixedArray::make(128, (0.0 : Float))
    let mut sum : Float = 0.0
    for b in 0..<200 {
      voice.strike(if b % 2 == 0 { kick } else { snare })
      voice.render(block)
      glide.set_target(if b % 2 == 0 { high } else { low })
      ramp.set_target(if b % 2 == 0 { 1.0 } else { -1.0 })
      if b % 20 == 0 {
        env.gate_on()
      } else if b % 20 == 10 {
        env.gate_off()
      }
      for i in 0..<128 {
        sum = sum +
          fixed.tick_sine_offset(step=glide.tick(), phase_offset_turns=block[i]) +
          ramp.tick() +
          env.tick()
      }
    }
    println(sum + float_sum)
  } catch {
    _ => abort("a probe setting was refused")
  }
}
