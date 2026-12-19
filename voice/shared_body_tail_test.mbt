// #649: Characterize shared post-voice body tail behavior under voice mute,
// voice stealing, live pickup changes, voice patch swaps and explicit reset.

///|
#derive(Eq)
priv enum TailKey {
  Gate
  Gain
  Pickup
}

///|
fn tail_context() -> @dsp.DspContext raise {
  @dsp.DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=128)
}

///|
fn dry_exciter_patch() -> @graph.Patch[TailKey] raise {
  @graph.Patch::build(b => {
    let env = b.adsr(
      gate=b.gate(Gate),
      attack=0.001,
      decay=0.015,
      sustain=0.0,
      release=0.005,
    )
    b.sine(b.constant(220.0)).shaped_by(env, level=1.0) *
    b.param(Gain, default=1.0)
  })
}

///|
fn shared_resonator_body() -> @graph.Patch[TailKey] raise {
  @graph.Patch::build_stereo(b => {
    let pickup = b.param(Pickup, default=0.5)
    b
    .stereo_input()
    .delay(max_delay_s=0.05, delay_s=0.004, feedback=0.88)
    .shaped_by(pickup, level=1.0)
  })
}

///|
fn per_voice_resonator_patch() -> @graph.Patch[TailKey] raise {
  @graph.Patch::build(b => {
    let env = b.adsr(
      gate=b.gate(Gate),
      attack=0.001,
      decay=0.015,
      sustain=0.0,
      release=0.005,
    )
    (b.sine(b.constant(220.0)).shaped_by(env, level=1.0) *
    b.param(Gain, default=1.0))
    .delay(max_delay_s=0.05, delay_s=0.004, feedback=0.88)
    .shaped_by(b.constant(0.5), level=1.0)
  })
}

///|
fn trigger_gain(
  pool : @voice.VoicePool[TailKey],
  gain : Double,
) -> @voice.VoiceHandle raise {
  match
    pool.note_on(gain, value=(g, key) => {
      if key is Gain {
        @control.ControlValue(g)
      } else {
        @control.ControlValue::absent()
      }
    }) {
    Started(handle) => handle
    PatchRejected => fail("expected note_on to start")
  }
}

///|
fn peak_mono(buf : @dsp.AudioBuffer) -> Double {
  let mut peak = 0.0
  for i in 0..<buf.length() {
    peak = peak.max(buf.get(i).to_double().abs())
  }
  peak
}

///|
fn process_blocks(pool : @voice.VoicePool[TailKey], blocks : Int32) -> Double {
  let output = @dsp.StereoBuffer::filled(128)
  let mut last_peak = 0.0
  for _ in 0..<blocks {
    output.left().fill(0.0)
    output.right().fill(0.0)
    pool.process(output=output.mut_view())
    last_peak = peak_mono(output.left())
  }
  last_peak
}

///|
test "#649: muting a voice silences per-voice resonator immediately but shared body keeps ringing" {
  let ctx = tail_context()
  let shared = @voice.VoicePool(
    dry_exciter_patch(),
    ctx,
    max_voices=2,
    gate_key=Gate,
    body=shared_resonator_body(),
  )
  let per_voice = @voice.VoicePool(
    per_voice_resonator_patch(),
    ctx,
    max_voices=2,
    gate_key=Gate,
  )
  let sv = trigger_gain(shared, 1.0)
  let pv = trigger_gain(per_voice, 1.0)
  // Excite both pools for 6 blocks (~16 ms) so the delay line is charged.
  ignore(process_blocks(shared, 6))
  ignore(process_blocks(per_voice, 6))

  // Mute (silence) the only active voice in each pool.
  assert_true(shared.silence_voice(sv) is Applied)
  assert_true(per_voice.silence_voice(pv) is Applied)
  assert_eq(shared.active_voice_count(), 0)
  assert_eq(per_voice.active_voice_count(), 0)

  // After muting the voice, the per-voice resonator drops to exact zero,
  // while the persistent shared body continues ringing out its tail.
  let shared_tail = process_blocks(shared, 4)
  let per_voice_tail = process_blocks(per_voice, 4)
  assert_true(shared_tail > 0.05)
  assert_eq(per_voice_tail, 0.0)
}

///|
test "#649: voice stealing resets per-voice tail while shared body preserves ringing across steals" {
  let ctx = tail_context()
  let shared = @voice.VoicePool(
    dry_exciter_patch(),
    ctx,
    max_voices=1,
    gate_key=Gate,
    body=shared_resonator_body(),
  )
  let per_voice = @voice.VoicePool(
    per_voice_resonator_patch(),
    ctx,
    max_voices=1,
    gate_key=Gate,
  )
  // Baseline: a single quiet strike (gain=0.05) with no prior tail.
  let quiet_only = @voice.VoicePool(
    dry_exciter_patch(),
    ctx,
    max_voices=1,
    gate_key=Gate,
    body=shared_resonator_body(),
  )
  ignore(trigger_gain(quiet_only, 0.05))
  let quiet_peak = process_blocks(quiet_only, 6)

  // Loud strike into 1-voice pools, charge the resonator for 6 blocks.
  ignore(trigger_gain(shared, 1.0))
  ignore(trigger_gain(per_voice, 1.0))
  ignore(process_blocks(shared, 6))
  ignore(process_blocks(per_voice, 6))

  // Second quiet strike steals the sole voice slot.
  ignore(trigger_gain(shared, 0.05))
  ignore(trigger_gain(per_voice, 0.05))
  let shared_after_steal = process_blocks(shared, 6)
  let per_voice_after_steal = process_blocks(per_voice, 6)

  // Shared body carries the loud ringing tail across the steal;
  // per-voice resonator was reset by the steal and matches the quiet baseline.
  assert_true(shared_after_steal > quiet_peak * 4.0)
  assert_true((per_voice_after_steal - quiet_peak).abs() < 0.02)
}

///|
test "#649: changing pickup live alters an already-ringing shared tail without retriggering" {
  let ctx = tail_context()
  let pool_low = @voice.VoicePool(
    dry_exciter_patch(),
    ctx,
    max_voices=2,
    gate_key=Gate,
    body=shared_resonator_body(),
  )
  let pool_high = @voice.VoicePool(
    dry_exciter_patch(),
    ctx,
    max_voices=2,
    gate_key=Gate,
    body=shared_resonator_body(),
  )
  guard pool_high.body_control(Pickup) is Some(pickup) else {
    fail("expected Pickup handle on shared body")
  }
  ignore(trigger_gain(pool_low, 1.0))
  ignore(trigger_gain(pool_high, 1.0))
  ignore(process_blocks(pool_low, 6))
  ignore(process_blocks(pool_high, 6))

  // Close voice gates so ONLY the shared body tail is ringing.
  pool_low.note_off_all()
  pool_high.note_off_all()
  ignore(process_blocks(pool_low, 4))
  ignore(process_blocks(pool_high, 4))

  // Raise pickup from default 0.5 to 1.0 mid-tail on pool_high only.
  assert_true(pool_high.set_body(pickup, 1.0) is Applied)
  let low_peak = process_blocks(pool_low, 2)
  let high_peak = process_blocks(pool_high, 2)
  assert_true(low_peak > 0.02)
  assert_true((high_peak - low_peak * 2.0).abs() < 1.0e-4)
}

///|
test "#649: explicit reset semantics — note_off_all and set_patch preserve body, silence_all clears it" {
  let ctx = tail_context()
  let pool = @voice.VoicePool(
    dry_exciter_patch(),
    ctx,
    max_voices=2,
    gate_key=Gate,
    body=shared_resonator_body(),
  )
  ignore(trigger_gain(pool, 1.0))
  ignore(process_blocks(pool, 6))

  // note_off_all closes gates but preserves the shared body tail.
  pool.note_off_all()
  let after_note_off = process_blocks(pool, 3)
  assert_true(after_note_off > 0.05)

  // set_patch swaps the voice template for future notes without resetting body.
  pool.set_patch(dry_exciter_patch())
  let after_set_patch = process_blocks(pool, 3)
  assert_true(after_set_patch > 0.03)

  // silence_all explicitly resets both voices and the persistent shared body.
  pool.silence_all()
  let after_silence_all = process_blocks(pool, 2)
  assert_eq(after_silence_all, 0.0)
}
