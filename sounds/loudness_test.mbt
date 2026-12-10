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
  let pool = @moondsp.VoicePool(template, ctx, max_voices=2)
  let output = @moondsp.StereoBuffer::filled(128)
  let controls : Map[@moondsp.Control, Double] = Map([
    (@moondsp.Control::Gain, 1.0),
    (@moondsp.Control::Pan, 0.0),
  ])
  match note_hz {
    Some(hz) => controls[@moondsp.Control::Note] = hz
    None => ()
  }
  let started = @moondsp.StartedNote()
  assert_true(pool.start_note(controls, into=started) is Applied)
  let mut peak = 0.0
  let mut sum_sq = 0.0
  let blocks = 188 // ~0.5 s at 48 kHz (one quarter note at 120 BPM)
  let total_samples = (blocks * 128).to_double()
  for _ in 0..<blocks {
    output.fill(0.0)
    pool.process(ctx, output~)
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
    (sounds.drum)(@sound.Drum::parse("bd").unwrap()),
    None,
  )
  let sd = measure_template_levels(
    (sounds.drum)(@sound.Drum::parse("sd").unwrap()),
    None,
  )
  let hh = measure_template_levels(
    (sounds.drum)(@sound.Drum::parse("hh").unwrap()),
    None,
  )
  let oh = measure_template_levels(
    (sounds.drum)(@sound.Drum::parse("oh").unwrap()),
    None,
  )
  let cp = measure_template_levels(
    (sounds.drum)(@sound.Drum::parse("cp").unwrap()),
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
    (sounds.instrument)(@sound.Instrument::parse("triangle").unwrap()).template,
    Some(261.63),
  )
  let bass = measure_template_levels(
    (sounds.instrument)(@sound.Instrument::parse("bass").unwrap()).template,
    Some(65.41),
  )
  let pad = measure_template_levels(
    (sounds.instrument)(@sound.Instrument::parse("pad").unwrap()).template,
    Some(261.63),
  )
  let pluck = measure_template_levels(
    (sounds.instrument)(@sound.Instrument::parse("pluck").unwrap()).template,
    Some(261.63),
  )
  let saw = measure_template_levels(
    (sounds.instrument)(@sound.Instrument::parse("sawtooth").unwrap()).template,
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
  // Sampler voice stays at or below unity so full-scale external samples never clip
  assert_true(sounds.sampler.amount > 0.0 && sounds.sampler.amount <= 1.0)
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
