///|
test "sound_bank authors voice and body controls without player or mini" {
  let lead = @synth_only.warm_lead()
  // Verify pure sound_bank::Envelope / Filter / NoteVoice also build cleanly.
  let pad = @sound_bank.NoteVoice::{
    waveform: Saw,
    envelope: @sound_bank.Envelope(
      attack=0.02,
      decay=0.2,
      sustain=0.7,
      release=0.1,
    ),
    lowpass: @sound_bank.Filter(cutoff_hz=2000.0),
    level: 0.4,
    voices: 4,
  }.to_patch()
  assert_eq(lead.voices(), 4)
  assert_eq(pad.voices(), 4)
}

///|
test "sound_bank VoicePatch renders finite non-zero stereo audio directly through VoicePool" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  let lead = @synth_only.warm_lead()
  let pool = @moondsp.VoicePool(
    lead.patch(),
    ctx,
    max_voices=lead.voices(),
    gate_key=Gate,
  )
  let started = pool.note_on(60.0, value=(midi, key) => {
    match key {
      Note => @moondsp.ControlValue(midi)
      _ => @moondsp.ControlValue::absent()
    }
  })
  guard started is Started(handle) else { fail("expected note_on to start") }
  let out = @moondsp.StereoBuffer::filled(ctx.block_size)
  pool.process(output=out.mut_view())
  let mut energy = 0.0
  for i in 0..<ctx.block_size {
    let l = out.left.get(i).to_double()
    let r = out.right.get(i).to_double()
    assert_false(l.is_nan() || l.is_inf())
    assert_false(r.is_nan() || r.is_inf())
    energy += l * l + r * r
  }
  assert_true(energy > 0.0)
  ignore(pool.note_off(handle))
  for _ in 0..<128 {
    pool.process(output=out.mut_view())
  }
  assert_eq(pool.active_voice_count(), 0)
}

///|
test "direct VoicePool synthesis renders finite non-zero stereo audio without mini or scheduler" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  let patch = @synth_only.direct_synth_patch()
  assert_false(patch.takes_shape(hold=Gate, parts=[Note]))
  let pool = @moondsp.VoicePool(patch, ctx, max_voices=4, gate_key=Gate)
  let started = pool.note_on(60.0, value=(midi, key) => {
    match key {
      Note => @moondsp.ControlValue(midi)
      Brightness => @moondsp.ControlValue(1800.0)
      Gate => @moondsp.ControlValue::absent()
    }
  })
  guard started is Started(handle) else { fail("expected note_on to start") }
  let out = @moondsp.StereoBuffer::filled(ctx.block_size)
  pool.process(output=out.mut_view())
  let mut energy = 0.0
  for i in 0..<ctx.block_size {
    let l = out.left.get(i).to_double()
    let r = out.right.get(i).to_double()
    assert_false(l.is_nan() || l.is_inf())
    assert_false(r.is_nan() || r.is_inf())
    energy += l * l + r * r
  }
  assert_true(energy > 0.0)
  ignore(pool.note_off(handle))
  for _ in 0..<64 {
    pool.process(output=out.mut_view())
  }
  assert_eq(pool.active_voice_count(), 0)
}
