///|
/// What a drawn binding sets: the gate of envelope `env<index>` or the value of
/// a parameter.
#derive(Eq)
priv enum DrawnTarget {
  GateOf(Int32)
  Level
}

///|
/// Whether `bound` is what `target` binds.
fn binds(bound : @graph.BoundTarget, target : DrawnTarget) -> Bool {
  match (bound, target) {
    (Param(param, ..), Level) => param.param() == Value
    _ => false
  }
}

///|
/// Any key, `Gate` included.
fn any_key(gen : PoolGen) -> @control.Control {
  let all = @control.Control::all()
  all[gen.next(all.length())]
}

///|
/// Up to three envelopes, each wired into the signal by an envelope gain or
/// a multiplier or left out, an output or none, and random bindings
/// `BoundTemplate::of` accepts: gates of reachable envelopes, the source's
/// value while it reaches an output, and frame cells, each under a random
/// key: mostly `Gate` for a gate and rarely for anything else. Also whether
/// the graph has an output, without which no envelope is reachable.
fn gate_case(
  gen : PoolGen,
) -> (
  @graph.Patch[@control.Control],
  Array[Bool],
  Array[(@control.Control, DrawnTarget)],
  Bool,
) raise {
  let wired = Array::makei(gen.next(4), _ => gen.next(3) != 0)
  let use_env_gain = Array::makei(wired.length(), _ => gen.next(2) == 0)
  let reachable = wired.copy()
  let gates = [ for index, on in reachable if on => index ]
  let drawn : Array[(@control.Control, DrawnTarget)] = []
  let env_gate_key : Array[@control.Control?] = Array::make(
    wired.length(),
    None,
  )
  for _ in 0..<gen.next(7) {
    let target : DrawnTarget = match gen.next(4) {
      0 | 1 | 2 if gates.length() > 0 => GateOf(gates[gen.next(gates.length())])
      _ => Level
    }
    let key : @control.Control = match target {
      GateOf(_) if gen.next(4) != 0 => Gate
      GateOf(_) => any_key(gen)
      _ if gen.next(10) == 0 => Gate
      _ => any_key(gen)
    }
    match target {
      GateOf(idx) =>
        if env_gate_key[idx] is None {
          env_gate_key[idx] = Some(key)
          drawn.push((key, target))
        }
      _ => if !drawn.contains((key, target)) { drawn.push((key, target)) }
    }
  }
  let template : @graph.Patch[@control.Control] = @graph.Patch::build(p => {
    let src = p.constant(1.0)
    let mut last = src
    for index, on in wired {
      let env = match env_gate_key[index] {
        Some(key) =>
          p.adsr(
            attack=0.001,
            decay=0.001,
            sustain=0.5,
            release=0.001,
            gate=p.gate(key),
          )
        None => p.adsr(attack=0.001, decay=0.001, sustain=0.5, release=0.001)
      }
      if on {
        last = if use_env_gain[index] {
          last.shaped_by(env, level=1.0)
        } else {
          last * env
        }
      }
    }
    for entry in drawn {
      match entry {
        (key, Level) => last = last * p.param(key, default=1.0)
        (_, GateOf(_)) => ()
      }
    }
    last
  })
  (template, reachable, drawn, true)
}

///|
/// Whether preparing `voices` voices of a template of `drawn` over
/// envelopes `reachable` raises `error` as the rule says: a voice count
/// below one, else the first target `Gate` binds that is no gate, else the
/// first reachable envelope no `Gate` binding gates.
fn refuses_as(
  error : @voice.VoicePoolError,
  voices : Int32,
  reachable : Array[Bool],
  drawn : Array[(@control.Control, DrawnTarget)],
  _compiles : Bool,
) -> Bool {
  if voices <= 0 {
    return error == InvalidMaxVoices
  }
  for entry in drawn {
    if entry is (Gate, target) && !(target is GateOf(_)) {
      return error is GateKeyNotGate(bound) && binds(bound, target)
    }
  }
  for index, on in reachable {
    if on && !drawn.contains((Gate, GateOf(index))) {
      return error is UngatedEnvelope(_)
    }
  }
  false
}

///|
/// Random templates, prepared by the constructor for a random voice count
/// or by `set_template`: refused exactly as `refuses_as` says, a refused
/// replacement leaving the pool's template; otherwise prepared, with no
/// slot for `Gate`, and a note's voice refusing a `Gate` write and still
/// sounding.
fn preparation_follows_gate_rule(seed : Int32) -> Bool raise {
  let gen = PoolGen(seed)
  let ctx = @dsp.DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=16)
  let (template, reachable, drawn, compiles) = gate_case(gen) catch {
    @graph.PatchError::MixedGateAndParamBinding(..) => return true
    other => raise other
  }
  let pool = if gen.next(2) == 0 {
    let voices = if gen.next(4) == 0 {
      gen.next(2) - 1
    } else {
      1 + gen.next(4)
    }
    let pool = @voice.VoicePool(template, ctx, max_voices=voices, gate_key=Gate) catch {
      error => return refuses_as(error, voices, reachable, drawn, compiles)
    }
    guard voices > 0 else { return false }
    pool
  } else {
    let earlier : @graph.Patch[@control.Control] = @graph.Patch::build(p => {
      p.param(@control.Control::Note, default=1.0)
    })
    let pool = @voice.VoicePool(earlier, ctx, max_voices=1, gate_key=Gate)
    pool.set_patch(template) catch {
      error => {
        guard refuses_as(error, 1, reachable, drawn, compiles) &&
          @control.Control::all()
          .iter()
          .all(key => pool.bindings(key) == earlier.bindings().bindings(key)) else {
          return false
        }
        // The pool still plays the earlier template: its level, set by the
        // note, centred.
        guard pool.note_on(fixed([(Note, 0.5)]), value=map_value).is_started() &&
          pool.active_voice_count() == 1 else {
          return false
        }
        let output = @dsp.StereoBuffer::filled(16)
        let left = output.left()
        let right = output.right()
        pool.process(output=output.mut_view())
        let centre = @dsp.PanPosition(0.0)
        let centre_gains = centre.gains()
        return left.get(0) == 0.5 * centre_gains.left &&
          right.get(0) == 0.5 * centre_gains.right
      }
    }
    pool
  }
  guard compiles else { return false }
  for entry in drawn {
    if entry is (Gate, target) && !(target is GateOf(_)) {
      return false
    }
  }
  for index, on in reachable {
    guard !on || drawn.contains((Gate, GateOf(index))) else { return false }
  }
  guard pool.control(Gate) is None &&
    pool.note_on(fixed([]), value=map_value) is Started(handle) else {
    return false
  }
  pool.set(handle, Gate, gen.next(2).to_double()) is PatchRejected &&
  pool.last_rejection() is Some(Patch(UnknownKey(key=Gate, entry=None))) &&
  pool.voice_state(handle) is Active
}

///|
test "prop: a pool takes a template whose Gate gates every reachable envelope and nothing else, refusing a voice count below one first and an uncompilable graph last" {
  @qc.quick_check_fn(
    seed => preparation_follows_gate_rule(seed) catch { _ => false },
    max_success=400,
  )
}

///|
/// A value for a cell from `least` to `greatest`: often an end, just past
/// one, a signed zero or not finite.
fn frame_value(gen : PoolGen, least : Double, greatest : Double) -> Double {
  match gen.next(10) {
    0 => least
    1 => greatest
    2 => least - (least.abs() * 0.000001 + 1.0e-9)
    3 => greatest + (greatest.abs() * 0.000001 + 1.0e-9)
    4 => -0.0
    5 => 0.0 / 0.0
    6 => if gen.next(2) == 0 { 1.0 / 0.0 } else { -1.0 / 0.0 }
    _ => gen.between(-1.5, 2.0)
  }
}

///|
/// Random frame bindings, notes, frame writes to current and stolen
/// handles, and blocks on a one-voice pool. A write to a stolen handle, to
/// an unbound key or outside its cell's range changes nothing and names
/// why; a new note resets the frame. The voice mixes its graph's output at
/// gain × the equal-power gains of its pan, and sends that times its send;
/// an unbound parameter is unit gain, centre pan, no send.
fn frame_mixes_as_modelled(seed : Int32) -> Bool raise {
  let gen = PoolGen(seed)
  let ctx = @dsp.DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=4)
  let level = gen.between(0.1, 1.0)
  let params : Array[(@voice.VoiceMixParam, @control.Control, Double, Double)] = [
    (Gain, Gain, 0.0, 3.4028235677973362e38),
    (Pan, Pan, -1.0, 1.0),
    (ReverbSend, ReverbSend, 0.0, 1.0),
  ]
  let initial = [1.0, 0.0, 0.0]
  let bound = params.map(_ => gen.next(2) == 0)
  let patch : @graph.Patch[@control.Control] = @graph.Patch::build(p => {
    p.constant(level)
  })
  let gain_key : @control.Control? = if bound[0] { Some(Gain) } else { None }
  let pan_key : @control.Control? = if bound[1] { Some(Pan) } else { None }
  let reverb_send_key : @control.Control? = if bound[2] {
    Some(ReverbSend)
  } else {
    None
  }
  let pool = @voice.VoicePool(
    patch,
    ctx,
    max_voices=1,
    gate_key=Gate,
    gain_key?,
    pan_key?,
    reverb_send_key?,
  )
  let ref_patch : @graph.Patch[Int32] = @graph.Patch::build(p => {
    p.constant(level)
  })
  let reference = @graph.PatchRuntime(ref_patch, ctx)
  reference.process()
  let mono = reference.output().left()
  let values = initial.copy()
  let issued : Array[@voice.VoiceHandle] = []
  let output = @dsp.StereoBuffer::filled(4)
  let left = output.left()
  let right = output.right()
  let reverb_send = @dsp.StereoBuffer::filled(4)
  let send_left = reverb_send.left()
  let send_right = reverb_send.right()
  for step in 0..<(2 + gen.next(16)) {
    let op = if step == 0 { 0 } else { gen.next(5) }
    match op {
      0 => {
        guard pool.note_on(fixed([]), value=map_value) is Started(handle) else {
          return false
        }
        issued.push(handle)
        for index in 0..<3 {
          values[index] = initial[index]
        }
      }
      1 | 2 => {
        let handle = issued[gen.next(issued.length())]
        let index = gen.next(3)
        let (_, key, least, greatest) = params[index]
        let value = frame_value(gen, least, greatest)
        let result = pool.set(handle, key, value)
        if handle != issued[issued.length() - 1] {
          guard result is InvalidVoiceHandle &&
            pool.last_rejection() == Some(InvalidVoiceHandle(handle)) else {
            return false
          }
        } else if !bound[index] {
          guard result is PatchRejected &&
            pool.last_rejection() == Some(Patch(UnknownKey(key~, entry=None))) else {
            return false
          }
        } else if !(value >= least && value <= greatest) {
          guard result is PatchRejected &&
            pool.last_rejection()
            is Some(InvalidMixValue(got_key, got_param, got, entry=None)) &&
            got_key == key &&
            got.reinterpret_as_uint64() == value.reinterpret_as_uint64() &&
            got_param == params[index].0 else {
            return false
          }
        } else {
          guard result is Applied else { return false }
          values[index] = value
        }
      }
      _ => {
        let with_send = gen.next(2) == 0
        for buffer in [left, right, send_left, send_right] {
          buffer.fill(0.0)
        }
        if with_send {
          pool.process(
            output=output.mut_view(),
            reverb_send=reverb_send.mut_view(),
          )
        } else {
          pool.process(output=output.mut_view())
        }
        let pan = @dsp.PanPosition(values[1])
        let gain = Float::from_double(values[0])
        let pan_gains = pan.gains()
        let left_gain = gain * pan_gains.left
        let right_gain = gain * pan_gains.right
        let clean = (sample : Float) => {
          if @dsp.is_finite(sample.to_double()) {
            sample
          } else {
            0.0
          }
        }
        for i in 0..<4 {
          let dry_left = mono[i] * left_gain
          let dry_right = mono[i] * right_gain
          guard left.get(i) == clean(dry_left) &&
            right.get(i) == clean(dry_right) else {
            return false
          }
          guard !with_send ||
            (
              send_left.get(i) ==
              clean(dry_left * Float::from_double(values[2])) &&
              send_right.get(i) ==
              clean(dry_right * Float::from_double(values[2]))
            ) else {
            return false
          }
        }
      }
    }
  }
  true
}

///|
test "prop: a voice mixes by its frame cells, unbound ones at unit gain, centre pan, no send" {
  @qc.quick_check_fn(
    seed => frame_mixes_as_modelled(seed) catch { _ => false },
    max_success=300,
  )
}
