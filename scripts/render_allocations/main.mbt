///|
fn context(samples? : @dsp.SampleStore) -> @dsp.DspContext {
  @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=128,
    samples?,
  ) catch {
    _ => abort("context")
  }
}

///|
fn[K] batch(capacity : Int32) -> @graph.ControlBatch[K] {
  @graph.ControlBatch(capacity~) catch {
    _ => abort("batch")
  }
}

///|
fn[K] compile(
  patch : @graph.Patch[K],
  context : @dsp.DspContext,
) -> @graph.PatchRuntime[K] {
  @graph.PatchRuntime(patch, context) catch {
    _ => abort("compile")
  }
}

///|
#export_name("render_every_node_kind")
pub fn render_every_node_kind(blocks : Int32) -> Double {
  let store = try! @dsp.SampleStore(
    max_entries=1,
    max_frames=FrameCount(2048),
    capacity=ScalarCount(4096),
  )
  let waveform = FixedArray::makei(4096, i => {
    Float::from_double((i % 64).to_double() / 64.0)
  })
  guard store.register(
      layout=Stereo,
      id=0,
      waveform,
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    )
    is None else {
    abort("register")
  }
  let context = context(samples=store)
  let mono_patch : @graph.Patch[Unit] = @graph.Patch::build(b => {
    let saw = b.saw(b.constant(110.0))
    let noise = b.noise(seed=7U)
    let source = saw + noise
    let env = b.adsr(
      gate=b.gate(()),
      attack=0.005,
      decay=0.05,
      sustain=0.5,
      release=0.05,
    )
    let limit = (source * env)
      .delay(max_delay_s=0.01, delay_s=0.005, feedback=0.3)
      .gain(0.8)
      .clip(0.9)
    let pitch = b.constant(330.0)
    let tri = b.triangle(pitch)
    let voiced = tri.shaped_by(env, level=0.5)
    let sample = b.sample_player(number=0.0, pitch=60.0, speed=1.0).mixdown()
    let pm = b.sine(pitch, phase=tri)
    let struck = b.decay(gate=b.gate(()), time=0.5)
    let held = b.shape(gate=b.gate(()), attack=0.01, decay=0.2, sustain=0.5)
    let swept = saw.lowpass(cutoff_hz=struck.gain(9000.0), q=2.0) * struck
    (limit + voiced + sample + pm * held + swept).lowpass(
      cutoff_hz=1200.0,
      q=0.7,
    )
  }) catch {
    _ => abort("build mono")
  }
  let mono_dsp = compile(mono_patch, context)
  let stereo_patch : @graph.Patch[Unit] = @graph.Patch::build_stereo(b => {
    b
    .square(b.constant(220.0))
    .pan(-0.4)
    .gain(0.7)
    .bandpass(cutoff_hz=b.sine(3.0).map_bipolar(min=200.0, max=2000.0))
    .highpass(cutoff_hz=300.0, q=0.9)
    .delay(max_delay_s=0.01, delay_s=100.0 / 48000.0, feedback=0.2)
    .clip(0.8)
  }) catch {
    _ => abort("build stereo")
  }
  let stereo_dsp = compile(stereo_patch, context)
  let mixdown_patch : @graph.Patch[Unit] = @graph.Patch::build(b => {
    b.sine(b.constant(440.0)).pan(0.2).mixdown()
  }) catch {
    _ => abort("build mixdown")
  }
  let mixdown_dsp = compile(mixdown_patch, context)
  guard mono_dsp.set_gate((), true) is Applied else { abort("gate") }
  let out = mono_dsp.output().left()
  let left = stereo_dsp.output().left()
  let right = stereo_dsp.output().right()
  let mixed = mixdown_dsp.output().left()
  let mut sum = 0.0
  for _ in 0..<blocks {
    mono_dsp.process()
    sum = sum + out[5].to_double()
    stereo_dsp.process()
    sum = sum + left[9].to_double() + right[99].to_double()
    mixdown_dsp.process()
    sum = sum + mixed[77].to_double()
  }
  sum
}

///|
#export_name("render_feedback")
pub fn render_feedback(blocks : Int32) -> Double {
  let context = context()
  let patch : @graph.Patch[Unit] = @graph.Patch::build(b => {
    let carrier = b.sine(b.constant(220.0))
    b.feedback(amp => {
      let pitch = carrier + amp
      b.sine(pitch, phase=amp).gain(0.5)
    })
  }) catch {
    _ => abort("build feedback")
  }
  let dsp = compile(patch, context)
  guard dsp.has_feedback_edges() else { abort("no feedback edge") }
  let out = dsp.output().left()
  let mut sum = 0.0
  for _ in 0..<blocks {
    dsp.process()
    sum = sum + out[31].to_double()
  }
  sum
}

///|
#export_name("render_hot_swap")
pub fn render_hot_swap(blocks : Int32) -> Double {
  let context = context()
  let sine : @graph.Patch[Unit] = @graph.Patch::build(b => {
    b.sine(b.constant(220.0))
  }) catch {
    _ => abort("build sine")
  }
  let saw : @graph.Patch[Unit] = @graph.Patch::build(b => {
    b.saw(b.constant(330.0))
  }) catch {
    _ => abort("build saw")
  }
  let swap = @graph.PatchRuntime(sine, context, channels=Mono) catch {
    _ => abort("hot swap")
  }
  swap.swap(saw, crossfade_samples=blocks * 128) catch {
    _ => abort("swap")
  }
  let panned_sine : @graph.Patch[Unit] = @graph.Patch::build_stereo(b => {
    b.sine(b.constant(220.0)).pan(-0.5)
  }) catch {
    _ => abort("build panned sine")
  }
  let panned_saw : @graph.Patch[Unit] = @graph.Patch::build_stereo(b => {
    b.saw(b.constant(330.0)).pan(0.5)
  }) catch {
    _ => abort("build panned saw")
  }
  let stereo_swap = @graph.PatchRuntime(panned_sine, context, channels=Stereo) catch {
    _ => abort("stereo hot swap")
  }
  stereo_swap.swap(panned_saw, crossfade_samples=blocks * 128) catch {
    _ => abort("stereo swap")
  }
  let out = swap.output().left()
  let left = stereo_swap.output().left()
  let right = stereo_swap.output().right()
  let mut sum = 0.0
  for _ in 0..<blocks {
    swap.process()
    sum = sum + out[64].to_double()
    stereo_swap.process()
    sum = sum + left[32].to_double() + right[96].to_double()
  }
  sum
}

///|
/// A stereo graph played directly, through a hot swap, and through a
/// topology controller.
priv struct Outputs {
  dsp : @graph.PatchRuntime[Unit]
  swap : @graph.PatchRuntime[Unit]
  controller : @graph.PatchRuntime[Unit]
}

///|
fn outputs(context : @dsp.DspContext) -> Outputs {
  let patch : @graph.Patch[Unit] = @graph.Patch::build_stereo(b => {
    b.saw(b.constant(220.0)).pan(-0.3)
  }) catch {
    _ => abort("build outputs")
  }
  let controller = @graph.PatchRuntime(patch, context) catch {
    _ => abort("controller")
  }
  let swap = @graph.PatchRuntime(patch, context, channels=Stereo) catch {
    _ => abort("hot swap")
  }
  { dsp: compile(patch, context), swap, controller, }
}

///|
/// Every block reads each output through a view a stored reader gives.
#export_name("read_outputs")
pub fn read_outputs(blocks : Int32) -> Double {
  let context = context()
  let outputs = outputs(context)
  let readers : Array[(@graph.PatchRuntime[Unit]) -> ArrayView[Float]] = [
    dsp => dsp.output().left(),
    dsp => dsp.output().right(),
  ]
  let mut sum = 0.0
  for i in 0..<blocks {
    outputs.dsp.process()
    outputs.swap.process()
    outputs.controller.process()
    let read = readers[i % 2]
    let swap = outputs.swap.output().left()
    let controller = outputs.controller.output().right()
    sum = sum +
      read(outputs.dsp)[i % 128].to_double() +
      read(outputs.dsp).length().to_double() +
      swap[i % 64].to_double() +
      controller[127 - i % 128].to_double()
  }
  sum
}

///|
#export_name("tick_demo")
pub fn tick_demo(calls : Int32) -> Double {
  let rate = try! @dsp.SampleRate(48000.0)
  let osc = @dsp.Oscillator()
  let noise = @dsp.Noise(0x6D2B79F5U)
  let mut sum = 0.0
  for i in 0..<calls {
    let source_id = i % 5
    let freq_hz = 220.0 + (i % 7).to_double()
    let sample = match source_id {
      4 => noise.tick()
      1 =>
        osc.tick_waveform(
          waveform=@dsp.Waveform::Saw,
          step=@dsp.PhaseStep::assume_valid_hz(freq_hz, rate),
        )
      2 =>
        osc.tick_waveform(
          waveform=@dsp.Waveform::Square,
          step=@dsp.PhaseStep::assume_valid_hz(freq_hz, rate),
        )
      3 =>
        osc.tick_waveform(
          waveform=@dsp.Waveform::Triangle,
          step=@dsp.PhaseStep::assume_valid_hz(freq_hz, rate),
        )
      _ =>
        osc.tick_waveform(
          waveform=@dsp.Waveform::Sine,
          step=@dsp.PhaseStep::assume_valid_hz(freq_hz, rate),
        )
    }
    sum = sum + sample.to_double()
  }
  let nan_freq = 0.0 / 0.0
  let fallback = if !nan_freq.is_nan() && !nan_freq.is_inf() {
    osc
    .tick_sine(step=@dsp.PhaseStep::assume_valid_hz(nan_freq, rate))
    .to_double()
  } else {
    0.0
  }
  sum + fallback
}

///|
/// A sine through a gain: key 0 sets the gain, key 1 the frequency.
fn keyed(context : @dsp.DspContext) -> @graph.PatchRuntime[Int32] {
  let template : @graph.Patch[Int32] = @graph.Patch::build(b => {
    b.sine(b.param(1, default=220.0)).gain(b.bind(0, default=0.5))
  }) catch {
    _ => abort("bind keyed")
  }
  @graph.PatchRuntime(template, context) catch {
    _ => abort("compile keyed")
  }
}

///|
/// The slot of `key` in `dsp`.
fn slot(
  dsp : @graph.PatchRuntime[Int32],
  key : Int32,
) -> @graph.ParamHandle[Int32] {
  guard dsp.control(key) is Some(slot) else { abort("slot") }
  slot
}

///|
#export_name("keyed_set")
pub fn keyed_set(blocks : Int32) -> Double {
  let context = context()
  let dsp = keyed(context)
  let gain = slot(dsp, 0)
  let out = dsp.output().left()
  let mut sum = 0.0
  for i in 0..<blocks {
    guard dsp.set_handle(gain, 0.25 + (i % 4).to_double() * 0.125) is Applied else {
      abort("write")
    }
    dsp.process()
    sum = sum + out[17].to_double()
  }
  sum
}

///|
/// A saw through a low-pass filter: key 0 sets the cutoff.
fn filtered(context : @dsp.DspContext) -> @graph.PatchRuntime[Int32] {
  let template : @graph.Patch[Int32] = @graph.Patch::build(b => {
    b.saw(b.constant(220.0)).lowpass(cutoff_hz=b.bind(0, default=3000.0), q=0.9)
  }) catch {
    _ => abort("bind filtered")
  }
  @graph.PatchRuntime(template, context) catch {
    _ => abort("compile filtered")
  }
}

///|
/// Every other block writes a cutoff that is not a number, which the graph
/// rejects, and sets a key it does not bind.
#export_name("keyed_set_rejected")
pub fn keyed_set_rejected(blocks : Int32) -> Double {
  let context = context()
  let dsp = filtered(context)
  let cutoff = slot(dsp, 0)
  let out = dsp.output().left()
  let mut sum = 0.0
  for i in 0..<blocks {
    if i % 2 == 0 {
      guard dsp.set_handle(cutoff, 500.0 + (i % 9).to_double() * 100.0)
        is Applied else {
        abort("write")
      }
    } else {
      guard dsp.set_handle(cutoff, 0.0 / 0.0)
        is @graph.ControlStatus::InvalidParamValue &&
        dsp.set(9, 1.0) is @graph.ControlStatus::UnknownKey else {
        abort("rejected write")
      }
    }
    dsp.process()
    sum = sum + out[17].to_double()
  }
  sum
}

///|
#export_name("keyed_set_all")
pub fn keyed_set_all(blocks : Int32) -> Double {
  let context = context()
  let dsp = keyed(context)
  let batch = batch(2)
  batch..set(slot(dsp, 0), 0.75).set(slot(dsp, 1), 330.0)
  let out = dsp.output().left()
  let mut sum = 0.0
  for _ in 0..<blocks {
    guard dsp.apply(batch) is Applied else { abort("set_all") }
    dsp.process()
    sum = sum + out[17].to_double()
  }
  sum
}

///|
/// A batch of two slots staged again every block with changing values.
#export_name("keyed_batch_changing")
pub fn keyed_batch_changing(blocks : Int32) -> Double {
  let context = context()
  let dsp = keyed(context)
  let gain = slot(dsp, 0)
  let frequency = slot(dsp, 1)
  let batch = batch(2)
  let out = dsp.output().left()
  let mut sum = 0.0
  for i in 0..<blocks {
    batch
    ..clear()
    ..set(gain, 0.25 + (i % 4).to_double() * 0.125)
    .set(frequency, 220.0 + (i % 7).to_double() * 10.0)
    guard dsp.apply(batch) is Applied else { abort("set_all") }
    dsp.process()
    sum = sum + out[17].to_double()
  }
  sum
}

///|
/// A note's pitch and cutoff, read from preallocated storage.
priv struct Onset {
  values : FixedArray[Double]
}

///|
fn Onset::value(self : Onset, key : @control.Control) -> @control.ControlValue {
  match key {
    Note => @control.ControlValue(self.values[0])
    LowpassCutoff => @control.ControlValue(self.values[1])
    _ => @control.ControlValue::absent()
  }
}

///|
/// A voice whose notes set the oscillator's pitch and the filter's cutoff
/// and gate the envelope.
fn onset_template() -> @graph.Patch[@control.Control] {
  @graph.Patch::build(b => {
    let osc = b.saw(
      b.param(@control.Control::Note, default=220.0, unit=MidiToHz),
    )
    let filter = osc.lowpass(
      cutoff_hz=b.bind(LowpassCutoff, default=3000.0),
      q=0.9,
    )
    let env = b.adsr(
      gate=b.gate(Gate),
      attack=0.0005,
      decay=0.001,
      sustain=0.6,
      release=0.002,
    )
    filter * env
  }) catch {
    _ => abort("bind voice")
  }
}

///|
/// A pool of 4 voices of `onset_template`.
fn onset_pool(context : @dsp.DspContext) -> @voice.VoicePool[@control.Control] {
  @voice.VoicePool(onset_template(), context, max_voices=4, gate_key=Gate) catch {
    _ => abort("pool")
  }
}

///|
/// A pool whose notes gate their envelope: every block starts a note with a
/// new pitch and cutoff, renders, releases it and renders again.
#export_name("voice_onsets")
pub fn voice_onsets(notes : Int32) -> Double {
  let context = context()
  let pool = onset_pool(context)
  let onset = Onset::{ values: FixedArray::make(2, 0.0), }
  let output = @dsp.StereoBuffer::filled(128)
  let left = output.left()
  let right = output.right()
  let mut sum = 0.0
  for i in 0..<notes {
    onset.values[0] = 48.0 + (i % 12).to_double()
    onset.values[1] = 500.0 + (i % 9).to_double() * 100.0
    guard pool.note_on(onset, value=Onset::value) is Started(handle) else {
      abort("note_on")
    }
    left.fill(0.0)
    right.fill(0.0)
    pool.process(output=output.mut_view())
    sum = sum + left[17].to_double()
    guard pool.note_off(handle) is Applied else { abort("note_off") }
    left.fill(0.0)
    right.fill(0.0)
    pool.process(output=output.mut_view())
    sum = sum + right[33].to_double()
  }
  sum
}

///|
/// `voice_onsets`, but every other note's pitch has no finite frequency: the
/// pool rejects it, starts nothing, and is asked to release the last note's
/// handle again.
#export_name("voice_onsets_rejected")
pub fn voice_onsets_rejected(notes : Int32) -> Double {
  let context = context()
  let pool = onset_pool(context)
  let onset = Onset::{ values: FixedArray::make(2, 0.0), }
  let mut last_handle = @voice.VoiceHandle::from_parts(slot=-1, generation=-1)
  let output = @dsp.StereoBuffer::filled(128)
  let left = output.left()
  let right = output.right()
  let mut sum = 0.0
  for i in 0..<notes {
    onset.values[0] = 48.0 + (i % 12).to_double()
    if i % 2 == 0 {
      onset.values[1] = 500.0 + (i % 9).to_double() * 100.0
      guard pool.note_on(onset, value=Onset::value) is Started(handle) else {
        abort("note_on")
      }
      last_handle = handle
    } else {
      onset.values[0] = 1.0e6
      guard pool.note_on(onset, value=Onset::value) is PatchRejected else {
        abort("rejected note_on")
      }
    }
    left.fill(0.0)
    right.fill(0.0)
    pool.process(output=output.mut_view())
    sum = sum + left[17].to_double()
    ignore(pool.note_off(last_handle))
    left.fill(0.0)
    right.fill(0.0)
    pool.process(output=output.mut_view())
    sum = sum + right[33].to_double()
  }
  sum
}

///|
/// A held note's pitch, attack and hold, read from preallocated storage.
priv struct HeldOnset {
  values : FixedArray[Double]
}

///|
fn HeldOnset::value(
  self : HeldOnset,
  key : @control.Control,
) -> @control.ControlValue {
  match key {
    Note => @control.ControlValue(self.values[0])
    Attack => @control.ControlValue(self.values[1])
    Decay => @control.ControlValue(0.0)
    Sustain => @control.ControlValue(1.0)
    _ => @control.ControlValue::absent()
  }
}

///|
/// A pool of 4 voices whose template binds all four envelope keys, so a note
/// that carries a hold gates for its attack and hold.
fn held_pool(context : @dsp.DspContext) -> @voice.VoicePool[@control.Control] {
  let template : @graph.Patch[@control.Control] = @graph.Patch::build(b => {
    let osc = b.saw(
      b.param(@control.Control::Note, default=220.0, unit=MidiToHz),
    )
    let env = b.adsr(
      gate=b.gate(Gate),
      attack=b.bind(Attack, default=0.0005),
      decay=b.bind(Decay, default=0.001),
      sustain=b.bind(Sustain, default=0.6),
      release=b.bind(Release, default=0.002),
    )
    osc * env
  }) catch {
    _ => abort("bind held voice")
  }
  @voice.VoicePool(template, context, max_voices=4, gate_key=Gate) catch {
    _ => abort("held pool")
  }
}

///|
/// Every block a note with a new pitch, attack and hold starts and resolves
/// its gate in one call, as the scheduler does, renders, releases and renders
/// again.
#export_name("voice_held_onsets")
pub fn voice_held_onsets(notes : Int32) -> Double {
  let context = context()
  let pool = held_pool(context)
  let onset = HeldOnset::{ values: FixedArray::make(3, 0.0), }
  let output = @dsp.StereoBuffer::filled(128)
  let left = output.left()
  let right = output.right()
  let mut sum = 0.0
  for i in 0..<notes {
    onset.values[0] = 48.0 + (i % 12).to_double()
    onset.values[1] = 0.0005 + (i % 5).to_double() * 0.0005
    onset.values[2] = 0.001 + (i % 7).to_double() * 0.001
    guard pool.note_on(onset, value=HeldOnset::value) is Started(handle) else {
      abort("held note_on")
    }
    sum = sum + onset.values[1] + onset.values[2]
    left.fill(0.0)
    right.fill(0.0)
    pool.process(output=output.mut_view())
    sum = sum + left[17].to_double()
    guard pool.note_off(handle) is Applied else { abort("note_off") }
    left.fill(0.0)
    right.fill(0.0)
    pool.process(output=output.mut_view())
    sum = sum + right[33].to_double()
  }
  sum
}

///|
/// Three sounding voices of `onset_template`, the onset values of the last
/// note staying in `onset`.
fn sounding_voices(
  pool : @voice.VoicePool[@control.Control],
  onset : Onset,
) -> FixedArray[@voice.VoiceHandle] {
  FixedArray::makei(3, i => {
    onset.values[0] = 48.0 + i.to_double()
    onset.values[1] = 800.0
    guard pool.note_on(onset, value=Onset::value) is Started(handle) else {
      abort("note_on")
    }
    handle
  })
}

///|
/// Three sounding voices take a batch of pitch and cutoff staged again every
/// block with changing values: one voice alone, then all three through a
/// selection chosen again every block.
#export_name("voice_controls")
pub fn voice_controls(blocks : Int32) -> Double {
  let context = context()
  let pool = onset_pool(context)
  let handles = sounding_voices(pool, Onset::{
    values: FixedArray::make(2, 0.0),
  })
  let note = pool.control(Note).unwrap()
  let cutoff = pool.control(LowpassCutoff).unwrap()
  let batch : @voice.VoiceControlBatch[@control.Control] = @voice.VoiceControlBatch(
    capacity=2,
  ) catch {
    _ => abort("voice batch")
  }
  let selection = @voice.VoiceSelection(pool)
  let output = @dsp.StereoBuffer::filled(128)
  let left = output.left()
  let right = output.right()
  let mut sum = 0.0
  for i in 0..<blocks {
    batch
    ..clear()
    ..set(note, 50.0 + (i % 12).to_double())
    .set(cutoff, 600.0 + (i % 9).to_double() * 100.0)
    guard pool.apply(handles[i % 3], batch) is Applied else {
      abort("apply_voice_controls")
    }
    selection.clear()
    for handle in handles {
      guard selection.push(handle) is Applied else { abort("push") }
    }
    guard selection.apply(batch) is Applied else { abort("apply") }
    left.fill(0.0)
    right.fill(0.0)
    pool.process(output=output.mut_view())
    sum = sum + left[17].to_double()
  }
  sum
}

///|
/// `voice_controls`, but every batch is refused: every other one writes an
/// out-of-range pan, the rest a cutoff that is not a number, and a stale handle is chosen.
#export_name("voice_controls_rejected")
pub fn voice_controls_rejected(blocks : Int32) -> Double {
  let context = context()
  let template = onset_template()
  let pool = @voice.VoicePool(
    template,
    context,
    max_voices=4,
    gate_key=Gate,
    mix=@voice.VoiceMixKeys(pan=Pan),
  ) catch {
    _ => abort("pool")
  }
  let handles = sounding_voices(pool, Onset::{
    values: FixedArray::make(2, 0.0),
  })
  let note = pool.control(Note).unwrap()
  let cutoff = pool.control(LowpassCutoff).unwrap()
  let pan = pool.control(Pan).unwrap()
  let unstarted = @voice.VoiceHandle::from_parts(slot=-1, generation=-1)
  let batch : @voice.VoiceControlBatch[@control.Control] = @voice.VoiceControlBatch(
    capacity=2,
  ) catch {
    _ => abort("voice batch")
  }
  let selection = @voice.VoiceSelection(pool)
  let output = @dsp.StereoBuffer::filled(128)
  let left = output.left()
  let right = output.right()
  let mut sum = 0.0
  for i in 0..<blocks {
    batch..clear().set(note, 50.0 + (i % 12).to_double())
    if i % 2 == 0 {
      batch.set(pan, 2.0)
    } else {
      batch.set(cutoff, 0.0 / 0.0)
    }
    guard pool.apply(handles[i % 3], batch) is PatchRejected else {
      abort("rejected apply_voice_controls")
    }
    selection.clear()
    for handle in handles {
      guard selection.push(handle) is Applied else { abort("push") }
    }
    guard selection.apply(batch) is PatchRejected &&
      selection.push(unstarted) is InvalidVoiceHandle else {
      abort("rejected apply")
    }
    left.fill(0.0)
    right.fill(0.0)
    pool.process(output=output.mut_view())
    sum = sum + left[17].to_double()
  }
  sum
}

///|
/// A started 64-step sequencer at 1000 BPM: a step every 180 samples, every
/// third step a rest.
fn[T] sequencer(payload : (Int32) -> T) -> @transport.Sequencer[T] {
  playing(
    steps(
      [
        for i in 0..<64 => if i % 3 == 2 { None } else { Some(payload(i)) }
      ],
    ),
  )
}

///|
fn[T] steps(table : Array[T?], cycles~ : Int32 = 1) -> @transport.Steps[T] {
  @transport.Steps::over(table[:], cycles~) catch {
    _ => abort("steps")
  }
}

///|
fn[T] playing(steps : @transport.Steps[T]) -> @transport.Sequencer[T] {
  let tempo = @transport.Tempo(1000.0) catch { _ => abort("tempo") }
  let sample_rate = @transport.SampleRate(48000.0) catch { _ => abort("rate") }
  let sequencer = @transport.Sequencer(steps, tempo, sample_rate~)
  sequencer.start()
  sequencer
}

///|
fn frames() -> @transport.BlockFrames {
  @transport.BlockFrames(128) catch {
    _ => abort("frames")
  }
}

///|
/// Sequencing alone, with a `Double` payload: no voice, no control.
#export_name("transport_steps")
pub fn transport_steps(blocks : Int32) -> Double {
  let sequencer = sequencer(i => i.to_double() + 0.5)
  let frames = frames()
  let mut sum = 0.0
  for _ in 0..<blocks {
    guard sequencer.begin_block(frames) is Ready else { abort("block") }
    while sequencer.track.next_onset()
          is Step(offset~, payload=Some(payload), ..) {
      sum = sum + payload * (offset + 1).to_double()
    }
  }
  sum
}

///|
/// `transport_steps` with a step edited every block, between blocks and while
/// onsets are unread, alternating between one- and two-cycle tables made
/// before playing.
#export_name("transport_edits")
pub fn transport_edits(blocks : Int32) -> Double {
  let edited = steps(
    [
      for i in 0..<64 => {
        if i % 3 == 2 {
          None
        } else {
          Some(i.to_double() + 0.5)
        }
      }
    ],
  )
  let sequencer = playing(edited)
  let frames = frames()
  let hits : Array[Double?] = [Some(2.5), None, Some(7.5)]
  let fill = steps(
    [
      for i in 0..<64 => if i % 2 == 0 { Some(i.to_double()) } else { None }
    ],
    cycles=2,
  )
  let cues = [sequencer.track.cue(fill), sequencer.track.main]
  let swung = @transport.Timing(swing=0.25, delay=0.05) catch {
    _ => abort("timing")
  }
  let timings = [@transport.Timing::straight(), swung, -swung]
  let mut sum = 0.0
  for block in 0..<blocks {
    edited[block % 64] = hits[block % 3]
    if block % 16 == 15 {
      sequencer.track.set_timing(timings[block / 16 % 3])
    }
    if block % 32 == 31 {
      cues[block / 32 % 2].play()
    }
    guard sequencer.begin_block(frames) is Ready else { abort("block") }
    while sequencer.track.next_onset()
          is Step(offset~, payload=Some(payload), ..) {
      sum = sum + payload * (offset + 1).to_double()
      edited[0] = hits[block % 3]
    }
  }
  sum
}

///|
priv struct Accent {
  level : Double
  pitch : Double
}

///|
/// `transport_steps` with a struct payload.
#export_name("transport_struct_steps")
pub fn transport_struct_steps(blocks : Int32) -> Double {
  let sequencer = sequencer(i => { level: i.to_double() / 64.0, pitch: 220.0, })
  let frames = frames()
  let mut sum = 0.0
  for _ in 0..<blocks {
    guard sequencer.begin_block(frames) is Ready else { abort("block") }
    while sequencer.track.next_onset()
          is Step(offset~, payload=Some(accent), ..) {
      sum = sum + (accent.level + accent.pitch) * (offset + 1).to_double()
    }
  }
  sum
}

///|
/// The step-hits demo's hits, low and high, and its sixteen steps.
fn demo_hits(
  sample_rate : @dsp.SampleRate,
) -> (@step_hits.Hit, @step_hits.Hit, Array[@step_hits.Hit?]) {
  let (low, high) = (
    @step_hits.Hit(110.0, decay_seconds=0.2, sample_rate~),
    @step_hits.Hit(880.0, decay_seconds=0.02, sample_rate~),
  ) catch {
    _ => abort("hits")
  }
  let steps = [
    for i in 0..<16 => {
      if i % 4 == 0 {
        Some(low)
      } else if i % 4 == 2 {
        Some(high)
      } else {
        None
      }
    }
  ]
  (low, high, steps)
}

///|
fn demo(
  context : @dsp.DspContext,
  steps : @transport.Steps[@step_hits.Hit],
) -> @step_hits.StepHits {
  @step_hits.StepHits(steps, @transport.Tempo(1000.0), context~) catch {
    _ => abort("demo")
  }
}

///|
/// The graph-free step-hits demo: a sequencer restarting one voice.
#export_name("transport_hits")
pub fn transport_hits(blocks : Int32) -> Double {
  let context = context()
  let (_, _, table) = demo_hits(context.sample_rate())
  let hits = demo(context, steps(table))
  hits.start()
  let output = context.make_buffer()
  let mut sum = 0.0
  for i in 0..<blocks {
    guard hits.render_block(output) is Ready else { abort("block") }
    sum = sum + output.get(i % 128).to_double()
  }
  sum
}

///|
/// `transport_hits` with a step edited every block, other steps played every
/// 32 blocks and the tempo changed every 50, from values made before playing.
#export_name("transport_hits_edited")
pub fn transport_hits_edited(blocks : Int32) -> Double {
  let context = context()
  let (low, high, table) = demo_hits(context.sample_rate())
  let edited = steps(table)
  let hits = demo(context, edited)
  let options = [Some(low), None, Some(high)]
  let fill = steps(
    [
      for i in 0..<16 => if i % 3 == 0 { Some(high) } else { None }
    ],
  )
  let cues = [hits.cue(fill), hits.main]
  let tempos = [@transport.Tempo(1000.0), @transport.Tempo(600.0)] catch {
    _ => abort("tempo")
  }
  hits.start()
  let output = context.make_buffer()
  let mut sum = 0.0
  for i in 0..<blocks {
    edited[i % 16] = options[i % 3]
    if i % 32 == 31 {
      cues[i / 32 % 2].play()
    }
    if i % 50 == 49 {
      hits.set_tempo(tempos[i / 50 % 2])
    }
    guard hits.render_block(output) is Ready else { abort("block") }
    sum = sum + output.get(i % 128).to_double()
  }
  sum
}

///|
/// Hot-path Euclidean hit tests (including live index rotation via
/// `hit(step, rotated=...)`) and deterministic random draws over pre-constructed masks and
/// per-channel streams. Must perform zero WasmGC allocations per iteration.
#export_name("euclid_random_hot_path")
pub fn euclid_random_hot_path(steps : Int32) -> Double {
  let mask = @rhythm.Rhythm::euclid(pulses=5, steps=16, rotation=1) catch {
    _ => abort("euclid")
  }
  let streams = [
    @random.RandomStream(seed=42, channel=0),
    @random.RandomStream(seed=42, channel=1),
    @random.RandomStream(seed=42, channel=2),
    @random.RandomStream(seed=42, channel=3),
  ]
  let mut sum = 0.0
  for i in 0..<steps {
    let step = i % 16
    if mask.hit(step) {
      sum = sum + 1.0
    }
    if mask.hit(step, rotated=i % 7 - 3) {
      sum = sum + 0.5
    }
    let pos = (i % 16).to_int64()
    let s = streams[i % 4]
    sum = sum +
      s.u53(pos).to_double() * 1.0e-16 +
      s.unit_double(pos) +
      s.bipolar_double(pos) +
      s.unit_float(pos).to_double() +
      s.bipolar_float(pos).to_double() +
      @random.draw_pair_u53(seed=42, first=(i % 4).to_int64(), second=pos).to_double() *
      1.0e-16
    if s.passes(pos, probability=0.5) {
      sum = sum + 0.25
    }
  }
  sum
}
