///|
using @dsp {type DspContext, type Waveform}

///|
using @graph {type PatchRuntime, type Patch}

///|
/// Start a note on `pool`: its handle, or `None` when the pool rejects it.
fn[K : Eq + Hash] start(
  pool : @voice.VoicePool[K],
  controls : Map[K, Double],
) -> @voice.VoiceHandle? {
  match pool.note_on(controls, value=map_value) {
    Started(handle) => Some(handle)
    PatchRejected => None
  }
}

///|
test "voice gain is validated as Double and multiplied with pan as Float" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=1)
  let patch : Patch[@control.Control] = Patch::build(p => p.constant(1.0))
  let pool = @voice.VoicePool(
    patch,
    ctx,
    max_voices=1,
    gate_key=Gate,
    mix=@voice.VoiceMixKeys(gain=Gain, pan=Pan, reverb_send=ReverbSend),
  )
  let handle = start(pool, fixed([(Gain, 0.1)])).unwrap()
  let output = @dsp.StereoBuffer::filled(1)
  let left = output.left
  let right = output.right
  pool.process(output=output.mut_view())
  let centre = @dsp.PanPosition(0.0)
  let centre_gains = centre.gains()
  assert_eq(left.get(0), Float::from_double(0.1) * centre_gains.left)
  assert_eq(right.get(0), Float::from_double(0.1) * centre_gains.right)
  // The two adjacent Double controls straddle Float's overflow midpoint.
  let last_finite = 0x1.fffffefffffffp127
  assert_eq(pool.set(handle, Gain, last_finite), Applied)
  assert_true(pool.set(handle, Gain, 0x1.ffffffp127) is PatchRejected)
  assert_eq(pool.set(handle, Pan, -1.0), Applied)
  left.fill(0.0)
  right.fill(0.0)
  pool.process(output=output.mut_view())
  assert_eq(left.get(0), Float::from_double(last_finite))
  assert_eq(right.get(0), 0.0)
  assert_eq(pool.last_sanitized_count(), 0)
}

///|
test "is_voice_finished returns false during active envelope" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let patch : Patch[@control.Control] = Patch::build(p => {
    let osc = p.oscillator(p.constant(440.0), waveform=Waveform::Sine)
    let env = p.adsr(
      attack=0.005,
      decay=0.005,
      sustain=0.5,
      release=0.05,
      gate=p.gate(Gate),
    )
    osc * env
  })
  let compiled = PatchRuntime(patch, ctx)
  ignore(compiled.set_gate(Gate, true))
  compiled.process()
  assert_true(!compiled.has_finished())
}

///|
test "is_voice_finished returns true after envelope completes release" {
  let ctx = DspContext(sample_rate=SampleRate(1000.0), block_size=8)
  let patch : Patch[@control.Control] = Patch::build(p => {
    let osc = p.oscillator(p.constant(100.0), waveform=Waveform::Sine)
    let env = p.adsr(
      attack=0.0,
      decay=0.0,
      sustain=1.0,
      release=0.001,
      gate=p.gate(Gate),
    )
    osc * env
  })
  let compiled = PatchRuntime(patch, ctx)
  ignore(compiled.set_gate(Gate, true))
  compiled.process()
  ignore(compiled.set_gate(Gate, false))
  for i = 0; i < 10; i = i + 1 {
    compiled.process()
  }
  assert_true(compiled.has_finished())
}

///|
test "is_voice_finished returns true for graph with no ADSR when output is silent" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let patch : Patch[@control.Control] = Patch::build(p => p.constant(0.0))
  let compiled = PatchRuntime(patch, ctx)
  compiled.process()
  assert_true(compiled.has_finished())
}

///|
test "one stereo voice balances dry, room and delay through release and reuse" {
  let store = try! @dsp.SampleStore(
    max_entries=1,
    max_frames=FrameCount(64),
    capacity=ScalarCount(192),
  )
  let pcm = FixedArray::makei(128, i => if i % 2 == 0 { 0.5F } else { -0.25F })
  assert_eq(
    store.register(
      layout=Stereo,
      id=0,
      pcm,
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    None,
  )
  let ctx = DspContext(
    sample_rate=SampleRate(48000),
    block_size=4,
    samples=store,
  )
  let patch : Patch[@control.Control] = Patch::build_stereo(p => {
    let env = p.adsr(
      gate=p.gate(Gate),
      attack=0.0,
      decay=0.0,
      sustain=1.0,
      release=0.001,
    )
    p.sample_player().shaped_by(env)
  })
  let pool = @voice.VoicePool(
    patch,
    ctx,
    max_voices=1,
    gate_key=Gate,
    mix=VoiceMixKeys(
      pan=Pan,
      reverb_send=ReverbSend,
      delay_send=DelaySend,
      duck=Duck,
    ),
  )
  let h = start(
    pool,
    fixed([(ReverbSend, 0.5), (DelaySend, 0.25), (Duck, 0.5)]),
  ).unwrap()
  let dry = ctx.make_stereo_buffer()
  let room = ctx.make_stereo_buffer()
  let delay = ctx.make_stereo_buffer()
  let duck : FixedArray[Float] = [0, 1, 1, 0]
  for
    (pan, l, r) in [
      (0.0, 0.5F, -0.25F),
      (-1.0, 0.5F, 0.0F),
      (1.0, 0.0F, -0.25F),
      (0.5, 0.25F, -0.25F),
    ] {
    assert_eq(pool.set(h, Pan, pan), Applied)
    dry.fill(0)
    room.fill(0)
    delay.fill(0)
    pool.process(
      output=dry.mut_view(),
      reverb_send=room.mut_view(),
      delay_send=delay.mut_view(),
      duck_envelope=duck[:],
    )
    assert_eq(dry.left[0], l)
    assert_eq(dry.right[0], r)
    assert_eq(room.left[1], l * 0.25)
    assert_eq(room.right[1], r * 0.25)
    assert_eq(delay.left[2], l * 0.125)
    assert_eq(delay.right[2], r * 0.125)
  }
  assert_true(pool.note_off(h) is Applied)
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      FixedArray::make(64, 0.5),
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    None,
  )
  store.scan(() => pool.mark_samples())
  assert_eq(
    store.register(
      layout=Stereo,
      id=0,
      pcm,
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    Some(Limit(Memory)),
  )
  dry.fill(0)
  pool.process(output=dry.mut_view())
  assert_true(dry.left[0] > 0 && dry.left[0] == -dry.right[0])
  ignore(start(pool, fixed([])).unwrap())
  dry.fill(0)
  pool.process(output=dry.mut_view())
  assert_eq(dry.left[0], @dsp.PanPosition(0).gains().left * 0.5)
  assert_eq(dry.left[0], dry.right[0])
  store.scan(() => pool.mark_samples())
  assert_eq(
    store.register(
      layout=Stereo,
      id=0,
      pcm,
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    None,
  )
}

///|
test "voice balance works on stereo signals from any source" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let stereo : Patch[@control.Control] = Patch::build_stereo(p => {
    p.constant(0.25).pan(1.0)
  })
  let mono : Patch[@control.Control] = Patch::build(p => p.constant(0.25))
  let pool = @voice.VoicePool(
    mono,
    ctx,
    max_voices=1,
    gate_key=Gate,
    mix=VoiceMixKeys(pan=Pan),
  )
  pool.set_patch(stereo)
  assert_true(start(pool, fixed([(Pan, -0.5)])) is Some(_))
  let output = @dsp.StereoBuffer::filled(4)
  pool.process(output=output.mut_view())
  assert_true(output.left.all(x => x == 0))
  assert_true(output.right.all(x => x == 0.125))
}

///|
test "is_voice_finished returns false when delay tail is audible" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  let patch : Patch[@control.Control] = Patch::build(p => {
    let osc = p.oscillator(p.constant(440.0), waveform=Waveform::Sine)
    let env = p.adsr(
      attack=0.0,
      decay=0.0,
      sustain=1.0,
      release=0.0,
      gate=p.gate(Gate),
    )
    (osc * env).delay(max_delay_s=0.1, delay_s=16.0 / 48000.0, feedback=0.9)
  })
  let compiled = PatchRuntime(patch, ctx)
  ignore(compiled.set_gate(Gate, true))
  compiled.process()
  ignore(compiled.set_gate(Gate, false))
  compiled.process()
  assert_true(!compiled.has_finished())
}

///|
test "drum template sd: noise envelope decays to silence via envelope_gain" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=128)
  @cqc.check(
    (c : SnareDecayCase) => {
      let seed = c.seed.0
      let cutoff_hz = c.cutoff_hz.0
      let patch : Patch[@control.Control] = Patch::build(p => {
        let filter = p
          .noise(seed~)
          .filter(mode=@dsp.FilterMode::BandPass, cutoff_hz~, q=2.0)
        let env = p.adsr(
          attack=0.001,
          decay=0.08,
          sustain=0.0,
          release=0.05,
          gate=p.gate(Gate),
        )
        filter.shaped_by(env, level=1.0)
      })
      let pool = @voice.VoicePool(patch, ctx, max_voices=4, gate_key=Gate)
      let handle = start(pool, fixed([])).unwrap()
      let output1 = @dsp.StereoBuffer::filled(128)
      let left1 = output1.left
      pool.process(output=output1.mut_view())
      let has_nonzero = for i in 0..<128 {
        if left1.get(i).abs() > 0.0001 {
          break true
        }
      } nobreak {
        false
      }
      assert_true(has_nonzero)
      assert_true(pool.note_off(handle) is Applied)
      let output = @dsp.StereoBuffer::filled(128)
      for _ in 0..<50 {
        pool.process(output=output.mut_view())
      }
      assert_true(pool.voice_state(handle) is @voice.VoiceState::Idle)
      true
    },
    count=15,
  )
}

///|
test "followed values reach a releasing voice and end with the voice's slot" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let patch : Patch[@control.Control] = Patch::build(p => {
    let level = p.constant(1.0)
    let env = p.adsr(
      attack=0.00001,
      decay=0.00001,
      sustain=1.0,
      release=1.0,
      gate=p.gate(Gate),
    )
    level.shaped_by(env, level=1.0)
  })
  let pool = @voice.VoicePool(
    patch,
    ctx,
    max_voices=1,
    gate_key=Gate,
    mix=@voice.VoiceMixKeys(gain=Gain, pan=Pan, reverb_send=ReverbSend),
  )
  let output = @dsp.StereoBuffer::filled(4)
  let left = output.left
  let right = output.right
  let level = () => {
    left.fill(0.0)
    right.fill(0.0)
    pool.process(output=output.mut_view())
    left.get(3)
  }
  // gain follows pushed values from `GainRamp`.
  let ramp = GainRamp::{ onset: 1.0, current: 1.0, }
  let first = match
    pool.note_on(ramp, value=GainRamp::value, follows=GainRamp::follows) {
    Started(h) => h
    PatchRejected => abort("expected Started")
  }
  for _ in 0..<100 {
    ignore(level())
  }
  let full = level()
  assert_true(pool.note_off(first) is Applied)
  ramp.current = 0.25
  assert_true(pool.push_follows(first, ramp, value=GainRamp::follow_value))
  let released = level()
  assert_true(pool.voice_state(first) is Releasing)
  // A quarter of the level, less the first samples of a 1 s release.
  assert_true((released / full - 0.25).abs() < 0.001)
  // Stealing the slot starts a voice without the old follower; stale handle returns false.
  ignore(start(pool, fixed([(Gain, 1.0)])).unwrap())
  for _ in 0..<100 {
    ignore(level())
  }
  ramp.current = 0.5
  assert_false(pool.push_follows(first, ramp, value=GainRamp::follow_value))
  pool.push_follows_all(ramp, value=GainRamp::follow_value)
  assert_true((level() / full - 1.0).abs() < 0.000001)
}

///|
fn fixed(
  pairs : Array[(@control.Control, Double)],
) -> Map[@control.Control, Double] {
  Map(pairs)
}

///|
/// Gain `onset` at the onset, then pushed `current` values while the note sounds.
struct GainRamp {
  onset : Double
  mut current : Double
}

///|
fn GainRamp::value(
  self : GainRamp,
  key : @control.Control,
) -> @control.ControlValue {
  match key {
    Gain => @control.ControlValue(self.onset)
    _ => @control.ControlValue::absent()
  }
}

///|
fn GainRamp::follows(_ : GainRamp, key : @control.Control) -> Bool {
  key is Gain
}

///|
fn GainRamp::follow_value(
  self : GainRamp,
  key : @control.Control,
) -> @control.ControlValue {
  match key {
    Gain => @control.ControlValue(self.current)
    _ => @control.ControlValue::absent()
  }
}

///|
/// The first block a voice plays after replaying sample 0 of `store`, which
/// held `first` while an earlier voice played two blocks and now holds
/// `second`. `steal` starts the new note on the sounding slot; otherwise the
/// earlier voice is killed first, so its idle graph is reset and reused.
fn sample_voice_restart(
  steal~ : Bool,
) -> (Array[Double], Double, @dsp.SampleRegistrationError?) raise {
  let first = FixedArray::makei(16, index => {
    Float::from_double(1.0 - index.to_double() / 16.0)
  })
  let second = FixedArray::makei(16, index => {
    Float::from_double(-(index + 1).to_double() / 16.0)
  })
  let store = try! @dsp.SampleStore(
    max_entries=1,
    max_frames=FrameCount(16),
    capacity=ScalarCount(32),
  )
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      first,
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  let ctx = DspContext(
    sample_rate=SampleRate(48000.0),
    block_size=4,
    samples=store,
  )
  let patch : Patch[@control.Control] = Patch::build_stereo(p => {
    p.sample_player(number=p.bind(SampleNumber), pitch=60.0, speed=1.0)
  })
  let pool = @voice.VoicePool(
    patch,
    ctx,
    max_voices=1,
    gate_key=Gate,
    mix=@voice.VoiceMixKeys(gain=Gain, pan=Pan, reverb_send=ReverbSend),
  )
  let play = fixed([(SampleNumber, 0.0)])
  let output = @dsp.StereoBuffer::filled(4)
  let left = output.left
  let right = output.right
  // The pool mixes into its outputs, so each block starts from silence.
  let render = () => {
    left.fill(0.0)
    right.fill(0.0)
    pool.process(output=output.mut_view())
  }
  let earlier = start(pool, play).unwrap()
  render()
  // The pan law's gain on the left channel, from the first sample, 1.0.
  let gain = left.get(0)
  render()
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      second,
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  if !steal {
    assert_true(pool.silence_voice(earlier) is Applied)
  }
  let later = start(pool, play).unwrap()
  render()
  assert_true(pool.voice_state(later) is @voice.VoiceState::Active)
  let expected = Array::makei(4, index => second[index] * gain)
  // No sounding voice plays `first` now, so a scan frees its memory for a
  // third waveform.
  store.scan(() => pool.mark_samples())
  let third = store.register(
    layout=Mono,
    id=0,
    first,
    root_pitch=@pitch.RootPitch::assume_valid(60.0),
  )
  (
    Array::makei(4, index => (left.get(index) - expected[index]).to_double()),
    gain.to_double(),
    third,
  )
}

///|
test "a reused voice plays its sample from the start of the current waveform" {
  for steal in [false, true] {
    let (errors, gain, third) = sample_voice_restart(steal~)
    assert_true(gain > 0.5)
    assert_eq(third, None, msg="steal=\{steal}")
    for error in errors {
      assert_eq(error, 0.0)
    }
  }
}

///|
test "a scan finds the sample of a releasing voice, and not of a finished one" {
  let waveform = FixedArray::make(4800, Float::from_double(0.5))
  let store = try! @dsp.SampleStore(
    max_entries=1,
    max_frames=FrameCount(4800),
    capacity=ScalarCount(9600),
  )
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      waveform,
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  let ctx = DspContext(
    sample_rate=SampleRate(48000.0),
    block_size=4,
    samples=store,
  )
  let patch : Patch[@control.Control] = Patch::build_stereo(p => {
    let sp = p.sample_player(number=p.bind(SampleNumber), pitch=60.0, speed=1.0)
    let env = p.adsr(
      attack=0.0,
      decay=0.0,
      sustain=1.0,
      release=0.001,
      gate=p.gate(Gate),
    )
    sp.shaped_by(env, level=1.0)
  })
  let pool = @voice.VoicePool(patch, ctx, max_voices=2, gate_key=Gate)
  let output = @dsp.StereoBuffer::filled(4)
  let voice = start(pool, fixed([(SampleNumber, 0.0)])).unwrap()
  pool.process(output=output.mut_view())
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      waveform,
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  let scan = () => store.scan(() => pool.mark_samples())
  // The sounding voice plays the first waveform, 4,796 samples from its end,
  // and keeps it through its release.
  assert_true(pool.note_off(voice) is Applied)
  pool.process(output=output.mut_view())
  assert_true(pool.voice_state(voice) is @voice.VoiceState::Releasing)
  scan()
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      waveform,
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    Some(@dsp.SampleRegistrationError::Limit(Memory)),
  )
  for _ in 0..<100 {
    pool.process(output=output.mut_view())
  }
  // Idle, with a free slot beside it, the voice plays nothing.
  assert_true(pool.voice_state(voice) is @voice.VoiceState::Idle)
  scan()
  assert_eq(
    store.register(
      layout=Mono,
      id=0,
      waveform,
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
}

///|
test "one follower sets every target its key binds, each at its scale" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  // Two gains in series, both following LowpassCutoff: the second at twice the value.
  let patch : Patch[@control.Control] = Patch::build(p => {
    let level = p.constant(1.0)
    let env = p.adsr(
      attack=0.00001,
      decay=0.00001,
      sustain=1.0,
      release=1.0,
      gate=p.gate(Gate),
    )
    level
    .shaped_by(env, level=1.0)
    .gain(p.bind(LowpassCutoff, default=1.0))
    .gain(p.bind(LowpassCutoff, default=1.0, scale=2.0))
  })
  let pool = @voice.VoicePool(
    patch,
    ctx,
    max_voices=1,
    gate_key=Gate,
    mix=@voice.VoiceMixKeys(gain=Gain, pan=Pan, reverb_send=ReverbSend),
  )
  assert_eq(pool.bindings(LowpassCutoff).map(b => b.length()), Some(2))
  let output = @dsp.StereoBuffer::filled(4)
  let left = output.left
  let right = output.right
  let level = () => {
    left.fill(0.0)
    right.fill(0.0)
    pool.process(output=output.mut_view())
    left.get(3)
  }
  let lpf = LpfBus::{ reads: 0, }
  let handle = match
    pool.note_on(lpf, value=LpfBus::value, follows=LpfBus::follows) {
    Started(h) => h
    PatchRejected => abort("expected Started")
  }
  for _ in 0..<100 {
    ignore(level())
  }
  let full = level()
  // One follower for the key, however many targets it binds.
  assert_true(pool.has_followers())
  assert_true(pool.push_follows(handle, lpf, value=LpfBus::follow_value))
  assert_eq(lpf.reads, 1)
  // 0.25 × 0.5: only the first target would give 0.25, only the second 0.5.
  assert_true((level() / full - 0.125).abs() < 0.000001)
  // A killed voice follows nothing.
  assert_true(pool.silence_voice(handle) is Applied)
  assert_false(pool.has_followers())
  assert_false(pool.push_follows(handle, lpf, value=LpfBus::follow_value))
  assert_eq(lpf.reads, 1)
}

///|
/// No value at the onset, then LowpassCutoff 0.25 while the note sounds.
struct LpfBus {
  mut reads : Int32
}

///|
fn LpfBus::value(_ : LpfBus, _ : @control.Control) -> @control.ControlValue {
  @control.ControlValue::absent()
}

///|
fn LpfBus::follows(_ : LpfBus, key : @control.Control) -> Bool {
  key is LowpassCutoff
}

///|
fn LpfBus::follow_value(
  self : LpfBus,
  key : @control.Control,
) -> @control.ControlValue {
  match key {
    LowpassCutoff => {
      self.reads += 1
      @control.ControlValue(0.25)
    }
    _ => @control.ControlValue::absent()
  }
}

///|
/// A pool of one voice whose note holds a level of 1 until its gate closes,
/// then falls silent within one block.
fn held_level_pool(
  ctx : DspContext,
) -> (@voice.VoicePool[@control.Control], Patch[@control.Control]) raise {
  let template : Patch[@control.Control] = Patch::build(p => {
    let level = p.param(Gain, default=1.0)
    let env = p.adsr(
      attack=0.0,
      decay=0.0,
      sustain=1.0,
      release=0.001,
      gate=p.gate(Gate),
    )
    level * env
  })
  (@voice.VoicePool(template, ctx, max_voices=1, gate_key=Gate), template)
}

///|
test "VoicePool::control refuses the pool's gate key so staged batches cannot write gates" {
  let ctx = DspContext(sample_rate=SampleRate(1000.0), block_size=8)
  let (pool, _) = held_level_pool(ctx)
  assert_true(pool.control(Gate) is None)
  assert_true(pool.control(Gain) is Some(_))
}

///|
test "a chosen voice that stops sounding before its selection applies is refused, and no chosen voice changes" {
  let ctx = DspContext(sample_rate=SampleRate(1000.0), block_size=8)
  let template : Patch[@control.Control] = Patch::build(p => {
    let level = p.param(Gain, default=1.0)
    let env = p.adsr(
      attack=0.0,
      decay=0.0,
      sustain=1.0,
      release=0.001,
      gate=p.gate(Gate),
    )
    level * env
  })
  let pool = @voice.VoicePool(template, ctx, max_voices=2, gate_key=Gate)
  let kept = start(pool, Map::from_array([(@control.Control::Gain, 1.0)])).unwrap()
  let killed = start(pool, Map::from_array([(@control.Control::Gain, 1.0)])).unwrap()
  let selection = @voice.VoiceSelection(pool)
  assert_true(selection.push(kept) is Applied)
  assert_true(selection.push(killed) is Applied)
  assert_true(selection.push(kept) is Applied)
  @debug.assert_eq(selection.length(), 2)
  assert_true(pool.silence_voice(killed) is Applied)
  let batch = @voice.VoiceControlBatch(capacity=1)
  assert_false(batch.is_full())
  assert_false(batch.is_overflowed())
  batch.set(pool.control(Gain).unwrap(), 0.5)
  assert_true(batch.is_full())
  assert_false(batch.is_overflowed())
  assert_true(selection.apply(batch) is InvalidVoiceHandle)
  @debug.assert_eq(pool.last_rejection(), Some(InvalidVoiceHandle(killed)))
  let output = @dsp.StereoBuffer::filled(8)
  let left = output.left
  pool.process(output=output.mut_view())
  let centre = @dsp.PanPosition(0.0).gains().left
  assert_true(left.all(x => (x - centre).abs() < 0.000001))
  selection.clear()
  @debug.assert_eq(selection.length(), 0)
  assert_true(selection.push(killed) is InvalidVoiceHandle)
  assert_true(selection.push(kept) is Applied)
  assert_true(selection.apply(batch) is Applied)
  left.fill(0.0)
  pool.process(output=output.mut_view())
  assert_true(left.all(x => (x - 0.5 * centre).abs() < 0.000001))
}

///|
test "a note start no note has written names no voice of any pool" {
  let ctx = DspContext(sample_rate=SampleRate(1000.0), block_size=8)
  let pool = held_level_pool(ctx).0
  let unstarted = @voice.VoiceHandle::from_parts(slot=-1, generation=-1)
  assert_true(
    start(pool, Map::from_array([(@control.Control::Gain, 1.0)])) is Some(_),
  )
  assert_true(pool.voice_state(unstarted) is Idle)
  assert_true(pool.note_off(unstarted) is InvalidVoiceHandle)
  assert_true(pool.silence_voice(unstarted) is InvalidVoiceHandle)
  assert_true(@voice.VoiceSelection(pool).push(unstarted) is InvalidVoiceHandle)
  assert_false(
    pool.push_follows(
      unstarted,
      LpfBus::{ reads: 0, },
      value=LpfBus::follow_value,
    ),
  )
  @debug.assert_eq(pool.active_voice_count(), 1)
}

///|
test "VoicePool::process guards oversized block sizes with and without sends" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=8)
  let patch : Patch[@control.Control] = Patch::build(p => p.constant(0.5))
  let pool = @voice.VoicePool(patch, ctx, max_voices=2, gate_key=Gate)
  let handle = start(pool, fixed([])).unwrap()
  let output = @dsp.StereoBuffer::filled(32)
  let left = output.left
  let right = output.right
  let reverb_send = @dsp.StereoBuffer::filled(32)
  let send_left = reverb_send.left
  let send_right = reverb_send.right
  pool.process(output=output.mut_view())
  assert_true(pool.voice_state(handle) is @voice.VoiceState::Active)
  @debug.assert_eq(pool.last_sanitized_count(), 0)
  assert_true(left.all(x => x == 0.0))
  assert_true(right.all(x => x == 0.0))
  pool.process(output=output.mut_view(), reverb_send=reverb_send.mut_view())
  assert_true(pool.voice_state(handle) is @voice.VoiceState::Active)
  @debug.assert_eq(pool.last_sanitized_count(), 0)
  assert_true(left.all(x => x == 0.0))
  assert_true(right.all(x => x == 0.0))
  assert_true(send_left.all(x => x == 0.0))
  assert_true(send_right.all(x => x == 0.0))
  // Subsequent normal-sized block still renders the active voice.
  let normal_output = @dsp.StereoBuffer::filled(8)
  let normal_left = normal_output.left
  pool.process(output=normal_output.mut_view())
  let expected = @dsp.PanPosition(0.0).gains().left * 0.5
  assert_true(normal_left.all(x => (x - expected).abs() < 0.000001))
  assert_true(pool.voice_state(handle) is @voice.VoiceState::Active)
}

///|
test "zero-length block does not reclaim active non-ADSR or delay-tail voices" {
  @cqc.check(
    (c : ZeroBlockCase) => {
      let block_size = c.block_size.0
      let zero_calls = c.zero_calls.0
      let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size~)
      let const_patch : Patch[@control.Control] = Patch::build(p => {
        p.constant(0.5)
      })
      let const_pool = @voice.VoicePool(
        const_patch,
        ctx,
        max_voices=1,
        gate_key=Gate,
      )
      let const_handle = start(const_pool, fixed([])).unwrap()
      let output = @dsp.StereoBuffer::filled(block_size)
      let reverb_send = @dsp.StereoBuffer::filled(block_size)
      for _ in 0..<zero_calls {
        const_pool.process(output=output.mut_view(end=0))
        assert_true(
          const_pool.voice_state(const_handle) is @voice.VoiceState::Active,
        )
        const_pool.process(
          output=output.mut_view(end=0),
          reverb_send=reverb_send.mut_view(end=0),
        )
        assert_true(
          const_pool.voice_state(const_handle) is @voice.VoiceState::Active,
        )
      }
      let delay_patch : Patch[@control.Control] = Patch::build(p => {
        let osc = p.oscillator(p.constant(440.0), waveform=Waveform::Sine)
        let env = p.adsr(
          attack=0.0,
          decay=0.0,
          sustain=1.0,
          release=0.0,
          gate=p.gate(Gate),
        )
        (osc * env).delay(
          max_delay_s=0.1,
          delay_s=block_size.to_double() / 48000.0,
          feedback=0.9,
        )
      })
      let delay_pool = @voice.VoicePool(
        delay_patch,
        ctx,
        max_voices=1,
        gate_key=Gate,
      )
      let delay_handle = start(delay_pool, fixed([])).unwrap()
      delay_pool.process(output=output.mut_view())
      assert_true(delay_pool.note_off(delay_handle) is Applied)
      output.left.fill(0.0)
      output.right.fill(0.0)
      delay_pool.process(output=output.mut_view())
      assert_true(
        delay_pool.voice_state(delay_handle) is @voice.VoiceState::Releasing,
      )
      for _ in 0..<zero_calls {
        delay_pool.process(output=output.mut_view(end=0))
        assert_true(
          delay_pool.voice_state(delay_handle) is @voice.VoiceState::Releasing,
        )
      }
      let compiled = PatchRuntime(delay_patch, ctx)
      ignore(compiled.set_gate(Gate, true))
      compiled.process()
      ignore(compiled.set_gate(Gate, false))
      compiled.process()
      assert_true(!compiled.has_finished())
      assert_false(compiled.process_frames(0))
      assert_true(!compiled.has_finished())
      true
    },
    count=25,
  )
}

///|
test "VoicePool::process scales reverb_send and delay_send independently" {
  let ctx = DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=16)
  let template : Patch[@control.Control] = Patch::build(p => p.constant(0.5))
  let pool = @voice.VoicePool(
    template,
    ctx,
    max_voices=2,
    gate_key=Gate,
    mix=@voice.VoiceMixKeys(
      gain=Gain,
      pan=Pan,
      reverb_send=ReverbSend,
      delay_send=DelaySend,
    ),
  )
  ignore(start(pool, fixed([(ReverbSend, 0.25), (DelaySend, 0.6)])).unwrap())
  let output = @dsp.StereoBuffer::filled(16)
  let left = output.left
  let right = output.right
  let reverb_send = @dsp.StereoBuffer::filled(16)
  let send_left = reverb_send.left
  let send_right = reverb_send.right
  let delay_send = @dsp.StereoBuffer::filled(16)
  let delay_left = delay_send.left
  let delay_right = delay_send.right
  pool.process(
    output=output.mut_view(),
    reverb_send=reverb_send.mut_view(),
    delay_send=delay_send.mut_view(),
  )
  for i in 0..<16 {
    let l = left.get(i).to_double()
    let r = right.get(i).to_double()
    assert_true(l > 0.1)
    assert_true((send_left.get(i).to_double() - l * 0.25).abs() < 1.0e-5)
    assert_true((send_right.get(i).to_double() - r * 0.25).abs() < 1.0e-5)
    assert_true((delay_left.get(i).to_double() - l * 0.6).abs() < 1.0e-5)
    assert_true((delay_right.get(i).to_double() - r * 0.6).abs() < 1.0e-5)
  }
}

///|
test "a voice sending nothing keeps its overflow out of the other voices' sends" {
  let ctx = DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=16)
  let template : Patch[@control.Control] = Patch::build(p => p.constant(10.0))
  let pool = @voice.VoicePool(
    template,
    ctx,
    max_voices=2,
    gate_key=Gate,
    mix=@voice.VoiceMixKeys(
      gain=Gain,
      pan=Pan,
      reverb_send=ReverbSend,
      delay_send=DelaySend,
    ),
  )
  ignore(start(pool, fixed([(Gain, 3.0e38), (Pan, -1.0)])).unwrap())
  ignore(
    start(
      pool,
      fixed([(Gain, 0.1), (Pan, -1.0), (ReverbSend, 0.5), (DelaySend, 0.25)]),
    ).unwrap(),
  )
  let output = ctx.make_stereo_buffer()
  let reverb_send = ctx.make_stereo_buffer()
  let delay_send = ctx.make_stereo_buffer()
  pool.process(
    output=output.mut_view(),
    reverb_send=reverb_send.mut_view(),
    delay_send=delay_send.mut_view(),
  )
  // Only the left dry samples overflow, and they are still counted.
  assert_eq(pool.last_sanitized_count(), 16)
  for i in 0..<16 {
    assert_eq(output.left.get(i), 0.0)
    assert_eq(reverb_send.left.get(i), 0.5)
    assert_eq(delay_send.left.get(i), 0.25)
  }
}

///|
test "observing a voice too loud to represent changes neither the mix nor its count" {
  let counts = [
    for observed in [false, true] => {
      let ctx = DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=16)
      let template : Patch[@control.Control] = Patch::build(p => {
        p.constant(10.0)
      })
      let pool = @voice.VoicePool(
        template,
        ctx,
        max_voices=2,
        gate_key=Gate,
        mix=@voice.VoiceMixKeys(gain=Gain, pan=Pan),
      )
      ignore(start(pool, fixed([(Gain, 3.0e38), (Pan, -1.0)])).unwrap())
      ignore(start(pool, fixed([(Gain, 0.1), (Pan, 1.0)])).unwrap())
      let seen = []
      if observed {
        pool.observe_voices(
          Some(
            (
              @voice.VoiceSlice(ctx),
              slice => {
                for i in 0..<slice.frames {
                  seen.push((slice.slot, slice.left(i), slice.right(i)))
                }
              },
            ),
          ),
        )
      }
      let output = ctx.make_stereo_buffer()
      pool.process(output=output.mut_view())
      if observed {
        assert_eq(seen.length(), 32)
        for i, sample in seen {
          let (slot, left, right) = sample
          assert_eq(slot, i / 16)
          assert_eq(left, 0.0)
          assert_eq(right, if slot == 0 { 0.0 } else { 1.0 })
        }
      }
      assert_eq(output.left.get(0), 0.0)
      assert_eq(output.right.get(0), 1.0)
      pool.last_sanitized_count()
    }
  ]
  assert_eq(counts, [16, 16])
}

///|
test "VoicePool::process writes delay_send even when reverb_send is omitted" {
  let ctx = DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=16)
  let template : Patch[@control.Control] = Patch::build(p => p.constant(0.5))
  let pool = @voice.VoicePool(
    template,
    ctx,
    max_voices=2,
    gate_key=Gate,
    mix=@voice.VoiceMixKeys(gain=Gain, pan=Pan, delay_send=DelaySend),
  )
  ignore(start(pool, fixed([(DelaySend, 0.6)])).unwrap())
  let output = ctx.make_stereo_buffer()
  let delay_send = ctx.make_stereo_buffer()
  pool.process(output=output.mut_view(), delay_send=delay_send.mut_view())
  for i in 0..<16 {
    let l = output.left.get(i).to_double()
    let r = output.right.get(i).to_double()
    assert_true(l > 0.1)
    assert_true((delay_send.left.get(i).to_double() - l * 0.6).abs() < 1.0e-5)
    assert_true((delay_send.right.get(i).to_double() - r * 0.6).abs() < 1.0e-5)
  }
}

///|
test "VoicePool::process scales voice output and sends by sidechain duck_envelope" {
  let ctx = DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=16)
  let template : Patch[@control.Control] = Patch::build(p => p.constant(0.5))
  let dry_pool = @voice.VoicePool(
    template,
    ctx,
    max_voices=2,
    gate_key=Gate,
    mix=@voice.VoiceMixKeys(
      gain=Gain,
      pan=Pan,
      reverb_send=ReverbSend,
      duck=Duck,
    ),
  )
  let ducked_pool = @voice.VoicePool(
    template,
    ctx,
    max_voices=2,
    gate_key=Gate,
    mix=@voice.VoiceMixKeys(
      gain=Gain,
      pan=Pan,
      reverb_send=ReverbSend,
      duck=Duck,
    ),
  )
  let zero_duck_pool = @voice.VoicePool(
    template,
    ctx,
    max_voices=2,
    gate_key=Gate,
    mix=@voice.VoiceMixKeys(
      gain=Gain,
      pan=Pan,
      reverb_send=ReverbSend,
      duck=Duck,
    ),
  )
  ignore(start(dry_pool, fixed([(ReverbSend, 0.5)])).unwrap())
  ignore(start(ducked_pool, fixed([(ReverbSend, 0.5), (Duck, 0.75)])).unwrap())
  ignore(
    start(zero_duck_pool, fixed([(ReverbSend, 0.5), (Duck, 0.0)])).unwrap(),
  )

  let envelope = ctx.make_buffer()
  envelope.fill(0.8)

  let dry_out = ctx.make_stereo_buffer()
  let dry_send = ctx.make_stereo_buffer()
  dry_pool.process(output=dry_out.mut_view(), reverb_send=dry_send.mut_view())

  let ducked_out = ctx.make_stereo_buffer()
  let ducked_send = ctx.make_stereo_buffer()
  ducked_pool.process(
    output=ducked_out.mut_view(),
    reverb_send=ducked_send.mut_view(),
    duck_envelope=envelope.view(),
  )

  let zero_out = ctx.make_stereo_buffer()
  let zero_send = ctx.make_stereo_buffer()
  zero_duck_pool.process(
    output=zero_out.mut_view(),
    reverb_send=zero_send.mut_view(),
    duck_envelope=envelope.view(),
  )

  // Expected gain = 1.0 - 0.75 * 0.8 = 0.4
  for sample_index in 0..<16 {
    let dry_left = dry_out.left.get(sample_index)
    let dry_right = dry_out.right.get(sample_index)
    // Duck depth 0.0 is bit-identical to omitting duck_envelope.
    assert_eq(zero_out.left.get(sample_index), dry_left)
    assert_eq(zero_out.right.get(sample_index), dry_right)
    assert_eq(zero_send.left.get(sample_index), dry_send.left.get(sample_index))
    // Duck depth 0.75 with envelope 0.8 scales both dry output and send by 0.4.
    assert_true(
      (ducked_out.left.get(sample_index).to_double() -
      dry_left.to_double() * 0.4).abs() <
      1.0e-5,
    )
    assert_true(
      (ducked_out.right.get(sample_index).to_double() -
      dry_right.to_double() * 0.4).abs() <
      1.0e-5,
    )
    assert_true(
      (ducked_send.left.get(sample_index).to_double() -
      dry_send.left.get(sample_index).to_double() * 0.4).abs() <
      1.0e-5,
    )
  }
}

///|
test "VoicePool::process clamps out-of-range duck_envelope samples to [0, 1]" {
  let ctx = DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=16)
  let template : Patch[@control.Control] = Patch::build(p => p.constant(0.5))
  let dry_pool = @voice.VoicePool(
    template,
    ctx,
    max_voices=2,
    gate_key=Gate,
    mix=@voice.VoiceMixKeys(gain=Gain, pan=Pan, duck=Duck),
  )
  let ducked_pool = @voice.VoicePool(
    template,
    ctx,
    max_voices=2,
    gate_key=Gate,
    mix=@voice.VoiceMixKeys(gain=Gain, pan=Pan, duck=Duck),
  )
  ignore(start(dry_pool, fixed([])).unwrap())
  ignore(start(ducked_pool, fixed([(Duck, 0.8)])).unwrap())

  let envelope = ctx.make_buffer()
  for sample_index in 0..<8 {
    envelope.set(sample_index, -2.0)
  }
  for sample_index in 8..<16 {
    envelope.set(sample_index, 3.0)
  }
  let dry_out = ctx.make_stereo_buffer()
  let ducked_out = ctx.make_stereo_buffer()
  dry_pool.process(output=dry_out.mut_view())
  ducked_pool.process(
    output=ducked_out.mut_view(),
    duck_envelope=envelope.view(),
  )

  for sample_index in 0..<8 {
    // Negative envelope clamps to 0.0 -> gain 1.0 (no boost).
    assert_eq(ducked_out.left.get(sample_index), dry_out.left.get(sample_index))
  }
  for sample_index in 8..<16 {
    // Envelope > 1.0 clamps to 1.0 -> gain 1.0 - 0.8 = 0.2.
    assert_true(
      (ducked_out.left.get(sample_index).to_double() -
      dry_out.left.get(sample_index).to_double() * 0.2).abs() <
      1.0e-5,
    )
  }
}

///|
#derive(Eq, Hash, Debug)
enum CustomVoiceKey {
  Pitch
  Amp
  Trig
}

///|
test "VoicePool[K] works with a custom key enum, both gated and ungated" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=16)
  // Gated pool with custom key enum
  let gated_patch : Patch[CustomVoiceKey] = Patch::build(p => {
    let osc = p.sine(p.param(Pitch, default=440.0))
    let env = p.adsr(
      attack=0.001,
      decay=0.01,
      sustain=0.8,
      release=0.02,
      gate=p.gate(Trig),
    )
    osc * env
  })
  let gated_pool = @voice.VoicePool(
    gated_patch,
    ctx,
    max_voices=2,
    gate_key=Trig,
    mix=@voice.VoiceMixKeys(gain=Amp),
  )
  assert_true(gated_pool.control(Trig) is None)
  let h = start(gated_pool, Map([(Pitch, 880.0), (Amp, 0.5)])).unwrap()
  assert_true(gated_pool.set(h, Trig, 0.0) is PatchRejected)
  assert_true(
    gated_pool.last_rejection() is Some(Patch(UnknownKey(key=Trig, entry=None))),
  )
  assert_true(gated_pool.note_off(h) is Applied)
  assert_true(gated_pool.voice_state(h) is Releasing)
  // Ungated pool (no ADSR, gate_key omitted)
  let ungated_patch : Patch[CustomVoiceKey] = Patch::build(p => {
    p.constant(1.0).gain(p.bind(Amp, default=1.0))
  })
  let ungated_pool = @voice.VoicePool(ungated_patch, ctx, max_voices=1)
  let uh = start(ungated_pool, Map([(Amp, 0.25)])).unwrap()
  let out = @dsp.StereoBuffer::filled(16)
  ungated_pool.process(output=out.mut_view())
  assert_true(out.left.get(0) > (0.0 : Float))
  assert_true(ungated_pool.silence_voice(uh) is Applied)
}

///|
test "VoiceControlBatch cascade, overflow poisoning, and clear recovery" {
  let ctx = DspContext(sample_rate=SampleRate(1000.0), block_size=8)
  let pool = held_level_pool(ctx).0
  let handle = start(pool, Map::from_array([(@control.Control::Gain, 1.0)])).unwrap()
  let gain = pool.control(Gain).unwrap()
  let batch = @voice.VoiceControlBatch(capacity=1)
  @debug.assert_eq(batch.capacity(), 1)
  @debug.assert_eq(batch.length(), 0)
  assert_false(batch.is_full())
  assert_false(batch.is_overflowed())

  // Staging past capacity poisons the batch until clear
  batch..set(gain, 0.5).set(gain, 0.25)
  @debug.assert_eq(batch.length(), 1)
  assert_true(batch.is_full())
  assert_true(batch.is_overflowed())
  assert_true(pool.apply(handle, batch) is PatchRejected)
  @debug.assert_eq(pool.last_rejection(), Some(CapacityExceeded))

  // Clear lifts the poison and allows a clean cascade apply
  assert_true(pool.apply(handle, batch..clear()..set(gain, 0.5)) is Applied)
  assert_false(batch.is_overflowed())
  assert_true(batch.is_full())
}

///|
fn[K : Eq + Hash] map_value(
  controls : Map[K, Double],
  key : K,
) -> @control.ControlValue {
  match controls.get(key) {
    Some(v) => @control.ControlValue(v)
    None => @control.ControlValue::absent()
  }
}

///|
test "VoiceMixKeys defaults, field access, and equality" {
  let empty : @voice.VoiceMixKeys[@control.Control] = @voice.VoiceMixKeys()
  @debug.assert_eq(empty, @voice.VoiceMixKeys())
  @debug.assert_eq(empty.gain, None)
  @debug.assert_eq(empty.pan, None)
  @debug.assert_eq(empty.reverb_send, None)
  @debug.assert_eq(empty.delay_send, None)
  @debug.assert_eq(empty.duck, None)

  let mix = @voice.VoiceMixKeys(
    gain=@control.Control::Gain,
    pan=@control.Control::Pan,
    duck=@control.Control::Duck,
  )
  @debug.assert_eq(mix.gain, Some(@control.Control::Gain))
  @debug.assert_eq(mix.pan, Some(@control.Control::Pan))
  @debug.assert_eq(mix.reverb_send, None)
  @debug.assert_eq(mix.delay_send, None)
  @debug.assert_eq(mix.duck, Some(@control.Control::Duck))
}

///|
#derive(Debug)
priv struct NonZeroSeed(UInt32)

///|
impl @cqc.Arbitrary for NonZeroSeed with fn arbitrary(size, rs) {
  let raw : UInt32 = @cqc.Arbitrary::arbitrary(size, rs)
  NonZeroSeed(if raw == 0U { 1U } else { raw })
}

///|
impl @cqc.Shrink for NonZeroSeed with fn shrink(self) {
  @cqc.Shrink::shrink(self.0).filter(v => v != 0U).map(v => NonZeroSeed(v))
}

///|
#derive(Debug)
priv struct SnareCutoffHz(Double)

///|
impl @cqc.Arbitrary for SnareCutoffHz with fn arbitrary(size, rs) {
  SnareCutoffHz(
    @cqc.int_range(400, 2399, inclusive=true)
    .map(hz => hz.to_double())
    .run(size, rs),
  )
}

///|
impl @cqc.Shrink for SnareCutoffHz with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 400.0)
  .filter(d => d >= 0.0)
  .map(d => SnareCutoffHz(400.0 + d))
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct SnareDecayCase {
  seed : NonZeroSeed
  cutoff_hz : SnareCutoffHz
}

///|
#derive(Debug)
priv struct VoiceBlockSize(Int32)

///|
impl @cqc.Arbitrary for VoiceBlockSize with fn arbitrary(size, rs) {
  VoiceBlockSize(@cqc.int_range(8, 32, inclusive=true).run(size, rs))
}

///|
impl @cqc.Shrink for VoiceBlockSize with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 8)
  .filter(d => d >= 0)
  .map(d => VoiceBlockSize(8 + d))
}

///|
#derive(Debug)
priv struct ZeroCallCount(Int32)

///|
impl @cqc.Arbitrary for ZeroCallCount with fn arbitrary(size, rs) {
  ZeroCallCount(@cqc.int_range(1, 4, inclusive=true).run(size, rs))
}

///|
impl @cqc.Shrink for ZeroCallCount with fn shrink(self) {
  @cqc.Shrink::shrink(self.0).filter(v => v >= 1).map(v => ZeroCallCount(v))
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct ZeroBlockCase {
  block_size : VoiceBlockSize
  zero_calls : ZeroCallCount
}
