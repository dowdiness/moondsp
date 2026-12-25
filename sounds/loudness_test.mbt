///|
struct LevelStats {
  peak : Double
  rms : Double
}

///|
fn measure_template_levels(
  template : @moondsp.Patch[@moondsp.Control],
  note_hz : Double?,
) -> LevelStats raise {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  let pool = @moondsp.VoicePool(
    template,
    ctx,
    max_voices=2,
    gate_key=@moondsp.Control::Gate,
    mix=@moondsp.VoiceMixKeys(
      gain=@moondsp.Control::Gain,
      pan=@moondsp.Control::Pan,
      reverb_send=@moondsp.Control::ReverbSend,
      delay_send=@moondsp.Control::DelaySend,
      duck=@moondsp.Control::Duck,
    ),
  )
  let output = @moondsp.StereoBuffer::filled(128)
  let controls : Map[@moondsp.Control, Double] = Map([
    (@moondsp.Control::Gain, 1.0),
    (@moondsp.Control::Pan, 0.0),
  ])
  match note_hz {
    Some(hz) => controls[@moondsp.Control::Note] = hz
    None => ()
  }
  assert_true(pool.note_on(controls, value=map_control_value).is_started())
  let mut peak = 0.0
  let mut sum_sq = 0.0
  let blocks = 188 // ~0.5 s at 48 kHz (one quarter note at 120 BPM)
  let total_samples = (blocks * 128).to_double()
  for _ in 0..<blocks {
    output.fill(0.0)
    pool.process(output=output.mut_view())
    let left = output.left()
    for i in 0..<128 {
      let v = left.get(i).to_double()
      let a = v.abs()
      if a > peak {
        peak = a
      }
      sum_sq += v * v
    }
  }
  { peak, rms: (sum_sq / total_samples).sqrt(), }
}

///|
fn to_db(linear : Double) -> Double {
  20.0 * @math.log10(linear)
}

///|
test "drum templates are calibrated in both peak and RMS without clipping" {
  let sounds = @sounds.standard()
  let bd = measure_template_levels(
    sounds.instrument(@sound.Catalog::standard().find("bd").unwrap()).patch(),
    None,
  )
  let sd = measure_template_levels(
    sounds.instrument(@sound.Catalog::standard().find("sd").unwrap()).patch(),
    None,
  )
  let hh = measure_template_levels(
    sounds.instrument(@sound.Catalog::standard().find("hh").unwrap()).patch(),
    None,
  )
  let oh = measure_template_levels(
    sounds.instrument(@sound.Catalog::standard().find("oh").unwrap()).patch(),
    None,
  )
  let cp = measure_template_levels(
    sounds.instrument(@sound.Catalog::standard().find("cp").unwrap()).patch(),
    None,
  )
  for s in [bd, sd, hh, oh, cp] {
    // No clipping at unity gain; all drum peaks stay above -18 dBFS
    assert_true(s.peak <= 1.0)
    assert_true(to_db(s.peak) >= -18.0)
    // All drum RMS stay above -40 dBFS (no buried percussion like legacy -52 dB cp)
    assert_true(to_db(s.rms) >= -40.0)
  }
  // Clap sits within 12 dB RMS and 6 dB peak of kick
  assert_true(to_db(cp.peak) >= to_db(bd.peak) - 6.0)
  assert_true(to_db(cp.rms) >= to_db(bd.rms) - 12.0)
}

///|
test "instrument templates and sampler voice are calibrated in peak and RMS" {
  let sounds = @sounds.standard()
  let tri = measure_template_levels(
    sounds.instrument(@sound.triangle).patch(),
    Some(261.63),
  )
  let bass = measure_template_levels(
    sounds.instrument(@sound.bass).patch(),
    Some(65.41),
  )
  let pad = measure_template_levels(
    sounds.instrument(@sound.pad).patch(),
    Some(261.63),
  )
  let pluck = measure_template_levels(
    sounds.instrument(@sound.pluck).patch(),
    Some(261.63),
  )
  let saw = measure_template_levels(
    sounds.instrument(@sound.sawtooth).patch(),
    Some(261.63),
  )
  for s in [tri, bass, pad, pluck, saw] {
    assert_true(s.peak <= 1.0)
    assert_true(to_db(s.rms) >= -36.0)
    assert_true(to_db(s.rms) <= -10.0)
  }
  // Pluck and sawtooth sit within 4 dB RMS of triangle
  assert_true((to_db(pluck.rms) - to_db(tri.rms)).abs() <= 4.0)
  assert_true((to_db(saw.rms) - to_db(tri.rms)).abs() <= 4.0)
  // Sampler patch builds cleanly through the shared voice chain
  let sampler = sounds.sampler()
  assert_true(sampler.voices() > 0)
}

///|
test "generated samples ping and burst are calibrated in peak and active RMS" {
  let hz = 48000.0
  let store = generated_store(hz)
  let window = 24000 // 0.5 s active window at 48 kHz
  for name in ["ping", "burst"] {
    let samples = read(store, sample(name), window)
    let mut peak = 0.0
    let mut sum_sq = 0.0
    for v in samples {
      let a = v.abs()
      if a > peak {
        peak = a
      }
      sum_sq += v * v
    }
    let rms = (sum_sq / window.to_double()).sqrt()
    // Peak stays below unity; active 0.5 s RMS stays in a balanced percussive/tonal band
    assert_true(peak <= 1.0)
    assert_true(to_db(peak) >= -6.0)
    assert_true(to_db(rms) >= -26.0)
  }
}

///|
fn measure_template_with_controls(
  template : @moondsp.Patch[@moondsp.Control],
  extra : Array[(@moondsp.Control, Double)],
) -> LevelStats raise {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  let pool = @moondsp.VoicePool(
    template,
    ctx,
    max_voices=2,
    gate_key=@moondsp.Control::Gate,
    mix=@moondsp.VoiceMixKeys(
      gain=@moondsp.Control::Gain,
      pan=@moondsp.Control::Pan,
      reverb_send=@moondsp.Control::ReverbSend,
      delay_send=@moondsp.Control::DelaySend,
      duck=@moondsp.Control::Duck,
    ),
  )
  let output = @moondsp.StereoBuffer::filled(128)
  let controls : Map[@moondsp.Control, Double] = Map([
    (@moondsp.Control::Gain, 1.0),
    (@moondsp.Control::Pan, 0.0),
  ])
  for pair in extra {
    controls[pair.0] = pair.1
  }
  assert_true(pool.note_on(controls, value=map_control_value).is_started())
  let mut peak = 0.0
  let mut sum_sq = 0.0
  let blocks = 188
  let total_samples = (blocks * 128).to_double()
  for _ in 0..<blocks {
    output.fill(0.0)
    pool.process(output=output.mut_view())
    let left = output.left()
    for i in 0..<128 {
      let v = left.get(i).to_double()
      let a = v.abs()
      if a > peak {
        peak = a
      }
      sum_sq += v * v
    }
  }
  { peak, rms: (sum_sq / total_samples).sqrt(), }
}

///|
test "drum patches respond to shared filter and envelope controls" {
  let sounds = @sounds.standard()
  // Low-pass heavily attenuates bright hi-hat (>7 kHz noise)
  let hh_patch = sounds
    .instrument(@sound.Catalog::standard().find("hh").unwrap())
    .patch()
  let hh_dry = measure_template_with_controls(hh_patch, [])
  let hh_lpf = measure_template_with_controls(hh_patch, [
    (@moondsp.Control::LowpassCutoff, 400.0),
  ])
  assert_true(to_db(hh_lpf.rms) < to_db(hh_dry.rms) - 18.0)

  // High-pass heavily attenuates low kick body (60-240 Hz)
  let bd_patch = sounds
    .instrument(@sound.Catalog::standard().find("bd").unwrap())
    .patch()
  let bd_dry = measure_template_with_controls(bd_patch, [])
  let bd_hpf = measure_template_with_controls(bd_patch, [
    (@moondsp.Control::HighpassCutoff, 2000.0),
  ])
  assert_true(to_db(bd_hpf.rms) < to_db(bd_dry.rms) - 18.0)

  // Longer decay increases snare energy
  let sd_patch = sounds
    .instrument(@sound.Catalog::standard().find("sd").unwrap())
    .patch()
  let sd_dry = measure_template_with_controls(sd_patch, [])
  let sd_long = measure_template_with_controls(sd_patch, [
    (@moondsp.Control::Decay, 0.35),
  ])
  assert_true(to_db(sd_long.rms) > to_db(sd_dry.rms) + 3.0)
}

///|
fn map_control_value(
  controls : Map[@moondsp.Control, Double],
  key : @moondsp.Control,
) -> @moondsp.ControlValue {
  match controls.get(key) {
    Some(v) => @moondsp.ControlValue(v)
    None => @moondsp.ControlValue::absent()
  }
}

///|
test "every built-in instrument is about as loud as the others" {
  let sounds = @sounds.standard()
  for sound in @sound.standard_instruments {
    let hz = 440.0 * @math.pow(2.0, (sound.root.midi() - 69.0) / 12.0)
    let level = measure_template_levels(
      sounds.instrument(sound).patch(),
      Some(hz),
    )
    let name = sound.name()
    assert_true(level.peak <= 1.0, msg="\{name}: \{level.peak}")
    let peak = to_db(level.peak)
    let rms = to_db(level.rms)
    assert_true(peak >= -24.0, msg="\{name}: \{peak}")
    assert_true(rms >= -40.0 && rms <= -10.0, msg="\{name}: \{rms}")
  }
}
