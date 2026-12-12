///|
priv struct PoolGen {
  mut state : UInt32
}

///|
fn PoolGen::PoolGen(seed : Int32) -> PoolGen {
  { state: seed.reinterpret_as_uint() * 2654435761U + 1U, }
}

///|
fn PoolGen::next(self : PoolGen, bound : Int32) -> Int32 {
  self.state = self.state * 1664525U + 1013904223U
  ((self.state >> 8) % bound.reinterpret_as_uint()).reinterpret_as_int()
}

///|
fn PoolGen::between(self : PoolGen, low : Double, high : Double) -> Double {
  low + (high - low) * self.next(10001).to_double() / 10000.0
}

///|
/// Templates of one voice graph whose note gates its envelope and sets its
/// pitch: the first also sets the cutoff, the second binds nothing more, the
/// third sets half the cutoff and each envelope stage.
fn pool_templates() -> Array[@graph.Patch[@control.Control]] raise {
  [
    @graph.Patch::build(p => {
      let osc = p.oscillator(
        p.param(@control.Control::Note, default=220.0, unit=MidiToHz),
        waveform=Saw,
      )
      let filter = osc.biquad(
        mode=LowPass,
        cutoff_hz=3000.0,
        q=0.9,
        cutoff_bind=@graph.ParamBind(LowpassCutoff),
      )
      let env = p.adsr(
        attack=0.0005,
        decay=0.001,
        sustain=0.6,
        release=0.002,
        gate=p.gate(Gate),
      )
      filter * env
    }),
    @graph.Patch::build(p => {
      let osc = p.oscillator(
        p.param(@control.Control::Note, default=220.0, unit=MidiToHz),
        waveform=Square,
      )
      let filter = osc.biquad(mode=LowPass, cutoff_hz=3000.0, q=0.9)
      let env = p.adsr(
        attack=0.0005,
        decay=0.001,
        sustain=0.6,
        release=0.004,
        gate=p.gate(Gate),
      )
      filter * env
    }),
    @graph.Patch::build(p => {
      let osc = p.oscillator(
        p.param(@control.Control::Note, default=220.0, unit=MidiToHz),
        waveform=Saw,
      )
      let filter = osc.biquad(
        mode=LowPass,
        cutoff_hz=3000.0,
        q=0.9,
        cutoff_bind=@graph.ParamBind(LowpassCutoff, scale=0.5),
      )
      let env = p.adsr(
        attack=0.0005,
        decay=0.001,
        sustain=0.6,
        release=0.003,
        gate=p.gate(Gate),
        attack_bind=@graph.ParamBind(Attack),
        decay_bind=@graph.ParamBind(Decay),
        sustain_bind=@graph.ParamBind(Sustain),
        release_bind=@graph.ParamBind(Release),
      )
      filter * env
    }),
  ]
}

///|
/// A value for `key`: mostly one the voice graph takes, sometimes `NaN` or
/// far outside it.
fn drawn_value(gen : PoolGen, key : @control.Control) -> Double {
  match gen.next(16) {
    0 => 0.0 / 0.0
    1 => -5.0
    2 => 30000.0
    _ =>
      match key {
        Note => gen.between(40.0, 80.0)
        LowpassCutoff => gen.between(200.0, 8000.0)
        Attack | Decay | Release => gen.between(0.0, 0.003)
        _ => gen.between(0.0, 1.0)
      }
  }
}

///|
/// Whether a voice control returned `result` as `refusal` says: nothing
/// when it applies, else the kind of the refusal.
fn returned_as(
  result : @voice.VoiceStatus,
  refusal : @voice.VoiceRejection[@control.Control]?,
) -> Bool {
  match (result, refusal) {
    (Applied, None) => true
    (InvalidVoiceHandle, Some(InvalidVoiceHandle(_))) => true
    (PatchRejected, Some(Patch(_))) => true
    _ => false
  }
}

///|
/// Whether two refusals are the same, a refused `NaN` matching `NaN`.
fn same_refusal(
  got : @voice.VoiceRejection[@control.Control]?,
  wanted : @voice.VoiceRejection[@control.Control]?,
) -> Bool {
  @debug.to_string(got) == @debug.to_string(wanted)
}

///|
/// Random notes, note-offs, kills, single, batched and multi-voice writes to
/// current and stale handles, template switches, and blocks. Each slot is
/// modelled by a lone graph of the template current at its note: Active
/// from its note, Releasing from its note-off, Idle once killed or once its
/// graph finishes a block. A handle names a voice while it is its slot's
/// newest and the slot is not Idle; any other handle is refused, naming it,
/// as is choosing it for a multi-voice write.
/// A note lands on the first idle slot, else the oldest releasing, else the
/// oldest; every write goes to the voice's graph as the lone graph takes it,
/// a batch addressed by the current template's slots, all of it or nothing,
/// refused at its first write of `Gate`, a multi-voice batch checked on each
/// chosen voice in slot order.
/// After every step each handle's state, the count of sounding voices and
/// the last refusal are as modelled, and the pool sounds as the sum, in slot
/// order, of the sounding lone graphs, centred, with nothing to sanitize.
fn pool_matches_lone_graphs(seed : Int32) -> Bool raise {
  let gen = PoolGen(seed)
  let ctx = @dsp.DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=64)
  let templates = pool_templates()
  let mut current = gen.next(templates.length())
  let voices = 1 + gen.next(4)
  let pool = @voice.VoicePool(
    templates[current],
    ctx,
    max_voices=voices,
    gate_key=Gate,
  )
  // Per slot: the lone graph while its voice sounds, its state, its newest
  // handle and when that note began.
  let graphs : Array[@graph.PatchRuntime[@control.Control]?] = Array::make(
    voices,
    None,
  )
  let states = Array::make(voices, @voice.VoiceState::Idle)
  let handles : Array[@voice.VoiceHandle?] = Array::make(voices, None)
  let orders = Array::make(voices, 0)
  let issued : Array[@voice.VoiceHandle] = []
  let mut order = 0
  let mut rejection : @voice.VoiceRejection[@control.Control]? = None
  let output = @dsp.StereoBuffer::filled(64)
  let left = output.left()
  let right = output.right()
  let centre = @dsp.PanPosition(0.0)
  let centre_left = @dsp.pan_left_gain(centre)
  let centre_right = @dsp.pan_right_gain(centre)
  let sounding = (handle : @voice.VoiceHandle) => {
    handles[handle.slot()] == Some(handle) && !(states[handle.slot()] is Idle)
  }
  let state_of = (handle : @voice.VoiceHandle) => {
    if handles[handle.slot()] == Some(handle) {
      states[handle.slot()]
    } else {
      @voice.VoiceState::Idle
    }
  }
  fn stale(
    handle : @voice.VoiceHandle,
  ) -> @voice.VoiceRejection[@control.Control]? {
    Some(InvalidVoiceHandle(handle))
  }
  fn refused_by(
    graph : @graph.PatchRuntime[@control.Control],
  ) -> @voice.VoiceRejection[@control.Control]? {
    Some(Patch(graph.last_rejection().unwrap()))
  }
  let any_handle = () => issued[gen.next(issued.length())]
  let staged = () => {
    let keys = templates[current].bindings().keys()
    let count = 1 + gen.next(3)
    let batch = @graph.ControlUpdate(capacity=count)
    for _ in 0..<count {
      let key = keys[gen.next(keys.length())]
      if key is Gate {
        ignore(
          batch.set_gate(
            templates[current].gate_control(key).unwrap(),
            drawn_value(gen, key) == 1.0,
          ),
        )
      } else {
        ignore(
          batch.set(
            templates[current].control(key).unwrap(),
            drawn_value(gen, key),
          ),
        )
      }
    }
    batch
  }
  fn gate_write(
    batch : @graph.ControlUpdate[@control.Control],
  ) -> @voice.VoiceRejection[@control.Control]? {
    let gate = templates[current].gate_control(Gate).unwrap()
    for entry in 0..<batch.length() {
      if batch.matches_gate(entry, gate) {
        return Some(Patch(UnknownKey(Gate, entry=Some(entry))))
      }
    }
    None
  }
  for step in 0..<=(4 + gen.next(40)) {
    guard issued
      .iter()
      .all(handle => pool.voice_state(handle) == state_of(handle)) &&
      pool.active_voice_count() ==
      states.iter().filter(state => !(state is Idle)).count() &&
      same_refusal(pool.last_rejection(), rejection) else {
      return false
    }
    if step == 0 {
      continue
    }
    let (result, refusal) : (
      @voice.VoiceStatus,
      @voice.VoiceRejection[@control.Control]?,
    ) = match gen.next(11) {
      0 | 1 | 2 => {
        let controls : Map[@control.Control, Double] = Map([
          (Note, drawn_value(gen, Note)),
        ])
        for
          key in [
            @control.Control::LowpassCutoff,
            Attack,
            Decay,
            Sustain,
            Release,
          ] {
          if gen.next(2) == 0 {
            controls[key] = drawn_value(gen, key)
          }
        }
        let oldest = (wanted : @voice.VoiceState) => {
          let mut best = -1
          for slot in 0..<voices {
            if states[slot] == wanted &&
              (best < 0 || orders[slot] < orders[best]) {
              best = slot
            }
          }
          best
        }
        let mut expected = -1
        for slot in 0..<voices {
          if expected < 0 && states[slot] is Idle {
            expected = slot
          }
        }
        if expected < 0 {
          expected = oldest(Releasing)
        }
        if expected < 0 {
          expected = oldest(Active)
        }
        let template = templates[current]
        let keys = template.bindings().keys()
        let onset = @graph.ControlUpdate(capacity=keys.length())
        for key in keys {
          if !(key is Gate) &&
            controls.get(key) is Some(value) &&
            !value.is_nan() {
            ignore(onset.set(template.control(key).unwrap(), value))
          }
        }
        if template.gate_control(Gate) is Some(gate) {
          ignore(onset.gate_on(gate))
        }
        let lone = @graph.PatchRuntime(template, ctx)
        let checked = pool.check_note_on(controls, value=map_value)
        let checked_rejection = pool.last_rejection()
        guard issued
          .iter()
          .all(handle => pool.voice_state(handle) == state_of(handle)) else {
          return false
        }
        let started = pool.note_on(controls, value=map_value)
        guard checked == started.is_started() &&
          (
            started.is_started() ||
            same_refusal(checked_rejection, pool.last_rejection())
          ) else {
          return false
        }
        let result : @voice.VoiceStatus = match started {
          Started(_) => Applied
          PatchRejected => PatchRejected
        }
        if !(lone.restart(onset) is Applied) {
          guard !started.is_started() else { return false }
          (result, refused_by(lone))
        } else {
          guard started is Started(handle) && handle.slot() == expected else {
            return false
          }
          graphs[expected] = Some(lone)
          states[expected] = Active
          handles[expected] = Some(handle)
          orders[expected] = order
          order += 1
          issued.push(handle)
          (result, None)
        }
      }
      3 if issued.length() > 0 => {
        let handle = any_handle()
        let result = pool.note_off(handle)
        if sounding(handle) {
          states[handle.slot()] = Releasing
          guard graphs[handle.slot()].unwrap().set_gate(Gate, false) is Applied else {
            return false
          }
          (result, None)
        } else {
          (result, stale(handle))
        }
      }
      4 if issued.length() > 0 => {
        let handle = any_handle()
        let result = pool.silence_voice(handle)
        if sounding(handle) {
          states[handle.slot()] = Idle
          graphs[handle.slot()] = None
          (result, None)
        } else {
          (result, stale(handle))
        }
      }
      5 if issued.length() > 0 => {
        let handle = any_handle()
        let key = [
            @control.Control::Note,
            LowpassCutoff,
            Gate,
            Attack,
            Sustain,
            Pan,
          ][gen.next(6)]
        let value = drawn_value(gen, key)
        let result = pool.set(handle, key, value)
        let refusal = if !sounding(handle) {
          stale(handle)
        } else if key is Gate {
          Some(Patch(UnknownKey(Gate, entry=None)))
        } else {
          let graph = graphs[handle.slot()].unwrap()
          if !(graph.set(key, value) is Applied) {
            refused_by(graph)
          } else {
            None
          }
        }
        (result, refusal)
      }
      6 if issued.length() > 0 => {
        let handle = any_handle()
        let batch = staged()
        let result = pool.apply(handle, batch)
        let refusal = if !sounding(handle) {
          stale(handle)
        } else if gate_write(batch) is Some(refusal) {
          Some(refusal)
        } else {
          let graph = graphs[handle.slot()].unwrap().rebind(templates[current])
          if !(graph.apply(batch) is Applied) {
            refused_by(graph)
          } else {
            None
          }
        }
        (result, refusal)
      }
      7 if issued.length() > 0 => {
        let targets = Array::makei(1 + gen.next(3), _ => any_handle())
        let batch = staged()
        let selection = @voice.VoiceSelection(pool)
        let mut result = @voice.VoiceStatus::Applied
        let mut refusal = None
        for handle in targets {
          result = selection.push(handle)
          guard sounding(handle) else {
            refusal = stale(handle)
            break
          }
          guard result is Applied else { return false }
        }
        if refusal is None {
          let chosen = targets.map(handle => handle.slot())
          chosen.sort()
          chosen.dedup()
          guard selection.length() == chosen.length() else { return false }
          result = selection.apply(batch)
          refusal = gate_write(batch)
          let checked = []
          for slot in chosen {
            guard refusal is None else { break }
            let graph = graphs[slot].unwrap().rebind(templates[current])
            if !(graph.check(batch) is Applied) {
              refusal = refused_by(graph)
            }
            checked.push(graph)
          }
          if refusal is None {
            for graph in checked {
              ignore(graph.apply(batch))
            }
          }
        }
        (result, refusal)
      }
      8 => {
        current = gen.next(templates.length())
        pool.set_patch(templates[current])
        (Applied, None)
      }
      _ => {
        left.fill(0.0)
        right.fill(0.0)
        pool.process(output=output.mut_view())
        let expected_left : Array[Float] = Array::make(64, 0.0)
        let expected_right : Array[Float] = Array::make(64, 0.0)
        for slot in 0..<voices {
          guard graphs[slot] is Some(graph) else { continue }
          graph.process()
          let out = graph.output().left()
          for i in 0..<64 {
            expected_left[i] = expected_left[i] + out[i] * centre_left
            expected_right[i] = expected_right[i] + out[i] * centre_right
          }
          if graph.has_finished() {
            states[slot] = Idle
            graphs[slot] = None
          }
        }
        guard pool.last_sanitized_count() == 0 else { return false }
        for i in 0..<64 {
          guard left.get(i) == expected_left[i] &&
            right.get(i) == expected_right[i] else {
            return false
          }
        }
        (Applied, None)
      }
    }
    guard returned_as(result, refusal) else { return false }
    if refusal is Some(_) {
      rejection = refusal
    }
  }
  true
}

///|
test "prop: a voice pool sounds as lone graphs given the same writes, its voices' states and refusals as modelled" {
  @qc.quick_check_fn(
    seed => pool_matches_lone_graphs(seed) catch { _ => false },
    max_success=300,
  )
}

///|
/// A voice gain: now and then at most one, mostly so large that two
/// voices' sum overflows.
fn loud_gain(gen : PoolGen) -> Double {
  if gen.next(3) == 0 {
    gen.between(0.0, 1.0)
  } else {
    gen.between(0.5, 1.0) * 3.4028234663852886e38
  }
}

///|
/// A boost overflowing a voice's graph when squared, or none.
fn graph_boost(gen : PoolGen) -> Double {
  if gen.next(3) == 0 {
    1.0e30
  } else {
    1.0
  }
}

///|
/// A note on every voice at a random gain, pan, send and boost, and blocks
/// with and without the send, a voice's gain rewritten between them. The
/// pool's dry is the sum, in slot order, of each voice's lone graph times its
/// gain times its pan gain, its send that times the voice's send, the boosted
/// graphs and the sums overflowing to infinities; each non-finite sample it
/// hands back is 0, and its sanitized count is how many its voices' graphs
/// replaced and how many it replaced, dry and send.
fn pool_replaces_what_its_mix_overflows(seed : Int32) -> Bool raise {
  let gen = PoolGen(seed)
  let ctx = @dsp.DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=64)
  let template : @graph.Patch[@control.Control] = @graph.Patch::build(p => {
    @voice.VoiceParam::Gain.bind_to(p, Gain)
    @voice.VoiceParam::Pan.bind_to(p, Pan)
    @voice.VoiceParam::ReverbSend.bind_to(p, ReverbSend)
    let osc = p.oscillator(
      p.param(Note, default=220.0, unit=MidiToHz),
      waveform=Saw,
    )
    let filter = osc.biquad(mode=LowPass, cutoff_hz=3000.0, q=0.9)
    let env = p.adsr(
      attack=0.0005,
      decay=0.001,
      sustain=0.6,
      release=0.002,
      gate=p.gate(Gate),
    )
    (filter * env)
    .gain(1.0, bind=@graph.ParamBind(Speed))
    .gain(1.0, bind=@graph.ParamBind(Speed))
  })
  let voices = 1 + gen.next(4)
  let pool = @voice.VoicePool(template, ctx, max_voices=voices, gate_key=Gate)
  let lones : Array[@graph.PatchRuntime[@control.Control]] = []
  let handles : Array[@voice.VoiceHandle] = []
  let gains : Array[Double] = []
  let pans : Array[Double] = []
  let sends : Array[Double] = []
  for _ in 0..<voices {
    let values : Array[(@control.Control, Double)] = [
      (Note, gen.between(40.0, 80.0)),
      (Gain, loud_gain(gen)),
      (Pan, gen.between(-1.0, 1.0)),
      (ReverbSend, gen.between(0.0, 1.0)),
      (Speed, graph_boost(gen)),
    ]
    guard pool.note_on(Map::from_array(values), value=map_value)
      is Started(handle) else {
      return false
    }
    let onset = @graph.ControlUpdate(capacity=values.length() + 1)
    for entry in values {
      ignore(onset.set(template.control(entry.0).unwrap(), entry.1))
    }
    ignore(onset.gate_on(template.gate_control(Gate).unwrap()))
    let lone = @graph.PatchRuntime(template, ctx)
    guard lone.restart(onset) is Applied else { return false }
    lones.push(lone)
    handles.push(handle)
    gains.push(values[1].1)
    pans.push(values[2].1)
    sends.push(values[3].1)
  }
  let dry = [@dsp.AudioBuffer::filled(64), @dsp.AudioBuffer::filled(64)]
  let send = [@dsp.AudioBuffer::filled(64), @dsp.AudioBuffer::filled(64)]
  for _ in 0..<3 {
    if gen.next(2) == 0 {
      let voice = gen.next(voices)
      let gain = loud_gain(gen)
      guard pool.set(handles[voice], Gain, gain) is Applied else {
        return false
      }
      gains[voice] = gain
    }
    let with_send = gen.next(2) == 0
    for buffer in [..dry, ..send] {
      buffer.fill(0.0)
    }
    if with_send {
      pool.process(
        output=@dsp.MutStereoView(
          left=dry[0].mut_view(),
          right=dry[1].mut_view(),
        ),
        reverb_send=@dsp.MutStereoView(
          left=send[0].mut_view(),
          right=send[1].mut_view(),
        ),
      )
    } else {
      pool.process(
        output=@dsp.MutStereoView(
          left=dry[0].mut_view(),
          right=dry[1].mut_view(),
        ),
      )
    }
    let wanted : Array[Array[Float]] = Array::makei(4, _ => Array::make(64, 0.0))
    let mut replaced = 0
    for voice in 0..<voices {
      lones[voice].process()
      replaced += lones[voice].last_sanitized_count()
      let out = lones[voice].output().left()
      let pan = @dsp.PanPosition(pans[voice])
      let gain = Float::from_double(gains[voice])
      let left_gain = gain * @dsp.pan_left_gain(pan)
      let right_gain = gain * @dsp.pan_right_gain(pan)
      for i in 0..<64 {
        let left = out[i] * left_gain
        let right = out[i] * right_gain
        wanted[0][i] += left
        wanted[1][i] += right
        wanted[2][i] += left * Float::from_double(sends[voice])
        wanted[3][i] += right * Float::from_double(sends[voice])
      }
    }
    let heard = if with_send { [..dry, ..send] } else { dry }
    for channel, buffer in heard {
      for i in 0..<64 {
        let want = wanted[channel][i]
        if @dsp.is_finite(want.to_double()) {
          guard buffer.get(i) == want else { return false }
        } else {
          guard buffer.get(i) == 0.0 else { return false }
          replaced += 1
        }
      }
    }
    guard pool.last_sanitized_count() == replaced else { return false }
  }
  true
}

///|
test "prop: a voice pool hands back its voices' raw mix with every non-finite sample replaced and counted with its graphs' replacements" {
  @qc.quick_check_fn(
    seed => pool_replaces_what_its_mix_overflows(seed) catch { _ => false },
    max_success=200,
  )
}

///|
/// Notes reuse a `StartedNote`, so a fresh one holds a handle rather than
/// `None`: a `VoiceHandle?` (an `Int64` inside) is boxed on wasm-gc, and
/// writing `Some` on every accepted note made `voice_onsets` construct one
/// object per note (measured in #349 step 18).
fn unwritten_start_names_no_voice(seed : Int32) -> Bool raise {
  let gen = PoolGen(seed)
  let ctx = @dsp.DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=64)
  let template : @graph.Patch[@control.Control] = @graph.Patch::build(p => {
    let osc = p.oscillator(
      p.param(Note, default=220.0, unit=MidiToHz),
      waveform=Saw,
    )
    let filter = osc.biquad(mode=LowPass, cutoff_hz=3000.0, q=0.9)
    let env = p.adsr(
      attack=0.0005,
      decay=0.001,
      sustain=0.6,
      release=0.002,
      gate=p.gate(Gate),
    )
    filter * env
  })
  let pool = @voice.VoicePool(
    template,
    ctx,
    max_voices=1 + gen.next(4),
    gate_key=Gate,
  )
  let unwritten = @voice.VoiceHandle::from_parts(slot=-1, generation=-1)
  for _ in 0..<gen.next(12) {
    guard pool
      .note_on(
        Map::from_array([(@control.Control::Note, gen.between(40.0, 80.0))]),
        value=map_value,
      )
      .is_started() else {
      return false
    }
  }
  pool.voice_state(unwritten) is Idle &&
  pool.note_off(unwritten) is InvalidVoiceHandle &&
  pool.silence_voice(unwritten) is InvalidVoiceHandle
}

///|
test "prop: a note start no note has written names no voice of any pool" {
  @qc.quick_check_fn(
    seed => unwritten_start_names_no_voice(seed) catch { _ => false },
    max_success=200,
  )
}
