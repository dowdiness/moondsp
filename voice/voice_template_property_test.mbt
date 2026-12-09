///|
/// What a drawn binding sets: the gate of envelope `env<index>`, the value of
/// "src", or a voice frame cell.
#derive(Eq)
priv enum DrawnTarget {
  GateOf(Int32)
  Level
  Frame(@voice.VoiceParam)
}

///|
fn DrawnTarget::binding(
  self : DrawnTarget,
  key : @control.Control,
) -> @graph.ControlBinding[@control.Control] {
  match self {
    GateOf(index) => @graph.ControlBinding::gate(key~, node="env\{index}")
    Level => @graph.ControlBinding::graph(key~, node="src", param=Value)
    Frame(param) => param.binding(key)
  }
}

///|
/// Whether `bound` is what `target` binds.
fn binds(bound : @graph.BoundTarget, target : @graph.ControlTarget) -> Bool {
  match (bound, target) {
    (Graph(param, unit~, scale~), Graph(node~, param=wanted, unit=u, scale=s)) =>
      param.node() == node && param.param() == wanted && unit == u && scale == s
    (Gate(gate), Gate(node~)) => gate.node() == node
    (Cell(_, name~, least~, greatest~), Cell(name=n, least=l, greatest=g, ..)) =>
      name == n && least == l && greatest == g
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
  @graph.BoundTemplate[@control.Control],
  Array[Bool],
  Array[(@control.Control, DrawnTarget)],
  Bool,
) raise {
  let with_out = gen.next(5) != 0
  let wired = Array::makei(gen.next(4), _ => gen.next(3) != 0)
  let nodes : Array[(String, @graph.DspNode)] = [
    ("src", @graph.DspNode::constant(1.0)),
  ]
  let mut last = "src"
  for index, on in wired {
    let env = "env\{index}"
    nodes.push(
      (
        env,
        @graph.DspNode::adsr(
          attack=0.001,
          decay=0.001,
          sustain=0.5,
          release=0.001,
        ),
      ),
    )
    if on {
      let amp = "amp\{index}"
      nodes.push(
        (
          amp,
          if gen.next(2) == 0 {
            @graph.DspNode::envelope_gain(input=last, envelope=env, amount=1.0)
          } else {
            @graph.DspNode::mul(last, env)
          },
        ),
      )
      last = amp
    }
  }
  if with_out {
    nodes.push(("out", @graph.DspNode::output(last)))
  }
  let reachable = wired.map(on => on && with_out)
  let gates = [ for index, on in reachable if on => index ]
  let drawn : Array[(@control.Control, DrawnTarget)] = []
  for _ in 0..<gen.next(7) {
    let target : DrawnTarget = match gen.next(5) {
      0 | 1 | 2 if gates.length() > 0 => GateOf(gates[gen.next(gates.length())])
      3 if with_out => Level
      _ => Frame([@voice.VoiceParam::Gain, Pan, Send][gen.next(3)])
    }
    let key : @control.Control = match target {
      GateOf(_) if gen.next(4) != 0 => Gate
      GateOf(_) => any_key(gen)
      _ if gen.next(10) == 0 => Gate
      _ => any_key(gen)
    }
    if !drawn.contains((key, target)) {
      drawn.push((key, target))
    }
  }
  let template = @graph.BoundTemplate::of(
    @graph.AnalyzedGraph::analyze(@graph.GraphDocument::of(nodes)),
    drawn.map(entry => entry.1.binding(entry.0)),
  )
  (template, reachable, drawn, with_out)
}

///|
/// Whether preparing `voices` voices of a template of `drawn` over
/// envelopes `reachable` raises `error` as the rule says: a voice count
/// below one, else the first target `Gate` binds that is no gate, else the
/// first reachable envelope no `Gate` binding gates, else a graph that does
/// not compile.
fn refuses_as(
  error : @voice.VoicePoolError,
  voices : Int32,
  reachable : Array[Bool],
  drawn : Array[(@control.Control, DrawnTarget)],
  compiles : Bool,
) -> Bool {
  if voices <= 0 {
    return error == InvalidMaxVoices
  }
  for entry in drawn {
    if entry is (Gate, target) && !(target is GateOf(_)) {
      return error is GateKeyNotGate(bound) &&
        binds(bound, target.binding(Gate).target)
    }
  }
  for index, on in reachable {
    if on && !drawn.contains((Gate, GateOf(index))) {
      return error == UngatedEnvelope("env\{index}")
    }
  }
  !compiles && error == CompileRejected(MissingOutput)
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
  let (template, reachable, drawn, compiles) = gate_case(gen)
  let pool = if gen.next(2) == 0 {
    let voices = if gen.next(4) == 0 {
      gen.next(2) - 1
    } else {
      1 + gen.next(4)
    }
    let pool = @voice.VoicePool(template, ctx, max_voices=voices) catch {
      error => return refuses_as(error, voices, reachable, drawn, compiles)
    }
    guard voices > 0 else { return false }
    pool
  } else {
    let earlier = @graph.BoundTemplate::of(
      @graph.AnalyzedGraph::analyze(
        @graph.GraphDocument::of([
          ("level", @graph.DspNode::constant(1.0)),
          ("out", @graph.DspNode::output("level")),
        ]),
      ),
      [
        @graph.ControlBinding::graph(
          key=@control.Control::Note,
          node="level",
          param=Value,
        ),
      ],
    )
    let pool = @voice.VoicePool(earlier, ctx, max_voices=1)
    pool.set_template(template) catch {
      error => {
        guard refuses_as(error, 1, reachable, drawn, compiles) &&
          @control.Control::all()
          .iter()
          .all(key => pool.bindings(key) == earlier.bindings().bindings(key)) else {
          return false
        }
        // The pool still plays the earlier template: its level, set by the
        // note, centred.
        let start = @voice.NoteStart()
        guard pool.note_on(fixed([(Note, 0.5)]), start) is None &&
          pool.active_voice_count() == 1 else {
          return false
        }
        let left = @dsp.AudioBuffer::filled(16)
        let right = @dsp.AudioBuffer::filled(16)
        pool.process(ctx, output=@dsp.StereoBuffer(left~, right~))
        let centre = @dsp.PanPosition(0.0)
        return left.get(0) == 0.5 * @dsp.pan_left_gain(centre) &&
          right.get(0) == 0.5 * @dsp.pan_right_gain(centre)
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
  let start = @voice.NoteStart()
  guard pool.slot(Gate) is None && pool.note_on(fixed([]), start) is None else {
    return false
  }
  let handle = start.handle()
  pool.apply_voice_control(handle, Gate, gen.next(2).to_double()) is Some(Graph) &&
  pool.last_rejection() is Some(Graph(UnknownKey(Gate, entry=None))) &&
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
/// An envelope with random defaults, each of `Attack`, `Decay`, `Sustain`
/// and `Release` bound to it or not, and its gate bound to `Gate`: the
/// template, the default attack, and whether all four are bound.
fn held_case(
  gen : PoolGen,
) -> (@graph.BoundTemplate[@control.Control], Double, Bool) raise {
  let attack = gen.between(0.0, 2.0)
  let graph = @graph.AnalyzedGraph::analyze(
    @graph.GraphDocument::of([
      ("level", @graph.DspNode::constant(1.0)),
      (
        "env",
        @graph.DspNode::adsr(
          attack~,
          decay=gen.between(0.0, 1.0),
          sustain=gen.between(0.0, 1.0),
          release=gen.between(0.0, 1.0),
        ),
      ),
      (
        "amp",
        @graph.DspNode::envelope_gain(input="level", envelope="env", amount=1.0),
      ),
      ("out", @graph.DspNode::output("amp")),
    ]),
  )
  let bindings = [
    @graph.ControlBinding::gate(key=@control.Control::Gate, node="env"),
  ]
  let keys : Array[(@control.Control, @graph.GraphParam)] = [
    (Attack, Attack),
    (Decay, Decay),
    (Sustain, Sustain),
    (Release, Release),
  ]
  let mut full = true
  for entry in keys {
    if gen.next(6) == 0 {
      full = false
    } else {
      bindings.push(
        @graph.ControlBinding::graph(key=entry.0, node="env", param=entry.1),
      )
    }
  }
  (@graph.BoundTemplate::of(graph, bindings), attack, full)
}

///|
/// A held value: absent, `NaN`, outside the seconds domain, at its edge, or
/// inside it.
fn held_value(gen : PoolGen) -> Double? {
  match gen.next(7) {
    0 => None
    1 => Some(0.0 / 0.0)
    2 =>
      Some([-1.0, -1.0e-9, @control.MAX_SECONDS * 1.5, 1.0 / 0.0][gen.next(4)])
    3 => Some([0.0, @control.MAX_SECONDS][gen.next(2)])
    _ => Some(gen.between(0.0, 5.0))
  }
}

///|
/// Random notes with random attacks and holds, on a pool whose template is
/// random and maybe replaced. On a template binding all four envelope keys,
/// a note with a hold takes the given attack, else the envelope's, and is
/// refused with `InvalidHeldValue`, naming the attack first, when either
/// lies outside 0 to `MAX_SECONDS`; otherwise it gates for `attack + hold`.
/// Any other note gates for its event, unless the envelope refuses its
/// attack.
fn held_notes_gate_for_attack_and_hold(seed : Int32) -> Bool raise {
  let gen = PoolGen(seed)
  let ctx = @dsp.DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=16)
  let (first, first_attack, first_full) = held_case(gen)
  let pool = @voice.VoicePool(first, ctx, max_voices=2)
  let (default_attack, full) = if gen.next(2) == 0 {
    (first_attack, first_full)
  } else {
    let (next, attack, full) = held_case(gen)
    pool.set_template(next)
    (attack, full)
  }
  let in_seconds = (value : Double) => {
    value >= 0.0 && value <= @control.MAX_SECONDS
  }
  for _ in 0..<(1 + gen.next(6)) {
    let given_attack = held_value(gen)
    let given_hold = held_value(gen)
    let controls : Map[@control.Control, Double] = Map([])
    if given_attack is Some(value) {
      controls[Attack] = value
    }
    if given_hold is Some(value) {
      controls[Hold] = value
    }
    let attack = match given_attack {
      Some(value) if !value.is_nan() => Some(value)
      _ => None
    }
    let hold = match given_hold {
      Some(value) if !value.is_nan() => Some(value)
      _ => None
    }
    let start = @voice.NoteStart()
    let sounding = pool.active_voice_count()
    let checked = pool.check_note_on(controls)
    let checked_rejection = pool.last_rejection()
    guard pool.active_voice_count() == sounding && start.handle().slot() == -1 else {
      return false
    }
    let result = pool.note_on(controls, start)
    guard checked == result &&
      (result is None || same_refusal(checked_rejection, pool.last_rejection())) else {
      return false
    }
    let as_modelled = match hold {
      Some(hold) if full => {
        let attack = attack.unwrap_or(default_attack)
        if !in_seconds(attack) || !in_seconds(hold) {
          let wanted : @voice.VoiceRejection = if in_seconds(attack) {
            InvalidHeldValue(Hold, hold)
          } else {
            InvalidHeldValue(Attack, attack)
          }
          result is Some(InvalidHeldValue) &&
          pool.last_rejection() == Some(wanted) &&
          start.handle().slot() == -1
        } else {
          result is None &&
          start.gate() is AfterSeconds &&
          start.seconds() == attack + hold
        }
      }
      _ =>
        match attack {
          Some(value) if pool.bindings(Attack) is Some(_) &&
            !(@dsp.is_finite(value) && value >= 0.0) =>
            if pool.last_rejection()
              is Some(Graph(InvalidParamValue(Attack, "env", Attack, got, ..))) {
              result is Some(Graph) && got == value
            } else {
              false
            }
          _ => result is None && start.gate() is EventEnd
        }
    }
    guard as_modelled else { return false }
  }
  true
}

///|
test "prop: held notes distinguish a bound envelope key from its missing default" {
  let ctx = @dsp.DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=16)
  @qc.quick_check_fn(fn(seed : Int32) {
    let gen = PoolGen(seed)
    let attack = gen.between(0.1, 1.0)
    let hold = gen.between(0.1, 1.0)
    let keys : Array[@control.Control] = [Attack, Decay, Sustain, Release]
    let primary = keys[gen.next(4)]
    let doc = @graph.GraphDocument::of([
      ("one", @graph.DspNode::constant(1.0)),
      ("amp", @graph.DspNode::gain("one", 1.0)),
      ("out", @graph.DspNode::output("amp")),
    ]) catch {
      _ => return false
    }
    let bindings = [
      @graph.ControlBinding::graph(
        key=primary,
        node="amp",
        param=Amount,
        scale=0x1.0p-1074,
      ),
    ]
    for key in keys {
      bindings.push(
        @graph.ControlBinding::cell(
          key~,
          name=@debug.to_string(key),
          least=0.0,
          greatest=2.0,
          initial=attack,
        ),
      )
    }
    let template = @graph.BoundTemplate::of(
      @graph.AnalyzedGraph::analyze(doc),
      bindings,
    ) catch {
      _ => return false
    }
    let pool = @voice.VoicePool(template, ctx, max_voices=1) catch {
      _ => return false
    }
    let controls : Map[@control.Control, Double] = Map([(Hold, hold)])
    let start = @voice.NoteStart()
    if primary is Attack {
      guard pool.note_on(controls, start) is Some(InvalidHeldValue) &&
        pool.last_rejection() is Some(MissingHeldAttack) &&
        pool.active_voice_count() == 0 else {
        return false
      }
      controls[Attack] = attack
    }
    pool.note_on(controls, start) is None &&
    start.gate() is AfterSeconds &&
    start.seconds() == attack + hold
  })
}

///|
test "prop: a held note gates for its attack and hold, both in their domain" {
  @qc.quick_check_fn(
    seed => held_notes_gate_for_attack_and_hold(seed) catch { _ => false },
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
/// A lower end for a voice cell's range: at or past the pan domain's lower
/// end, a signed zero or drawn.
fn low_end(gen : PoolGen) -> Double {
  match gen.next(7) {
    0 => -1.0
    1 => -1.0000000000000002
    2 => -0.0
    3 => 0.0
    4 => -1.0 / 0.0
    _ => gen.between(-3.0, 1.0)
  }
}

///|
/// An upper end for a voice cell's range: at or past the pan domain's upper
/// end, a signed zero or drawn.
fn high_end(gen : PoolGen) -> Double {
  match gen.next(7) {
    0 => 1.0
    1 => 1.0000000000000002
    2 => -0.0
    3 => 0.0
    4 => 1.0 / 0.0
    _ => gen.between(-1.0, 3.0)
  }
}

///|
fn voice_cells_stay_in_domain(seed : Int32) -> Bool raise {
  let gen = PoolGen(seed)
  let ctx = @dsp.DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=4)
  let level = gen.between(0.1, 1.0)
  let graph = @graph.AnalyzedGraph::analyze(
    @graph.GraphDocument::of([
      ("level", @graph.DspNode::constant(level)),
      ("out", @graph.DspNode::output("level")),
    ]),
  )
  let (low, high) = (low_end(gen), high_end(gen))
  let (least, greatest) = if low <= high { (low, high) } else { (high, low) }
  let initial = if @dsp.is_finite(least) {
    least
  } else if @dsp.is_finite(greatest) {
    greatest
  } else {
    0.0
  }
  let with_pan = gen.next(4) != 0
  let bindings : Array[@graph.ControlBinding[@control.Control]] = []
  if with_pan {
    bindings.push(
      @graph.ControlBinding::cell(
        key=Pan,
        name="voice.pan",
        least~,
        greatest~,
        initial~,
      ),
    )
  }
  let gain_peak = if gen.next(2) == 0 {
    3.4e38
  } else {
    gen.between(1.0e39, 1.0e40)
  }
  let with_gain = gen.next(2) == 0
  if with_gain {
    bindings.push(
      @graph.ControlBinding::cell(
        key=Gain,
        name="voice.gain",
        least=-gain_peak,
        greatest=gain_peak,
        initial=1.0,
      ),
    )
  } else {
    bindings.push(@voice.VoiceParam::Gain.binding(Gain))
  }
  let with_send = gen.next(2) == 0
  let send_low = if gen.next(3) == 0 { -1.0e40 } else { -3.4e38 }
  let send_high = if gen.next(3) == 0 { 1.0e40 } else { 3.4e38 }
  let send = if with_send { gen.between(-2.0, 2.0) } else { 0.0 }
  if with_send {
    bindings.push(
      @graph.ControlBinding::cell(
        key=Room,
        name="voice.send",
        least=send_low,
        greatest=send_high,
        initial=send,
      ),
    )
  }
  let template = @graph.BoundTemplate::of(graph, bindings)
  let bad_pan = with_pan && !(least >= -1.0 && greatest <= 1.0)
  let bad_gain = with_gain && gain_peak > 3.4e38
  let bad_send = with_send && (send_low < -3.4e38 || send_high > 3.4e38)
  let refused = bad_pan || bad_gain || bad_send
  let refusal = (error : @voice.VoicePoolError) => {
    (bad_pan && error == InvalidVoiceCellRange("voice.pan")) ||
    (bad_gain && error == InvalidVoiceCellRange("voice.gain")) ||
    (bad_send && error == InvalidVoiceCellRange("voice.send"))
  }
  let left = @dsp.AudioBuffer::filled(4)
  let right = @dsp.AudioBuffer::filled(4)
  let send_left = @dsp.AudioBuffer::filled(4)
  let send_right = @dsp.AudioBuffer::filled(4)
  let mixes_at = (pool : @voice.VoicePool, pan : Double, send : Double) => {
    for buffer in [left, right, send_left, send_right] {
      buffer.fill(0.0)
    }
    pool.process(
      ctx,
      output=@dsp.StereoBuffer(left~, right~),
      reverb_send=@dsp.StereoBuffer(left=send_left, right=send_right),
    )
    let pan = @dsp.PanPosition::or_abort(pan)
    left.get(0) == Float::from_double(level) * @dsp.pan_left_gain(pan) &&
    right.get(0) == Float::from_double(level) * @dsp.pan_right_gain(pan) &&
    send_left.get(0) == left.get(0) * Float::from_double(send) &&
    send_right.get(0) == right.get(0) * Float::from_double(send)
  }
  let start = @voice.NoteStart()
  let pool = if gen.next(2) == 0 {
    @voice.VoicePool(template, ctx, max_voices=1) catch {
      error => return refusal(error)
    }
  } else {
    let earlier = @graph.BoundTemplate::of(
      graph,
      ([] : Array[@graph.ControlBinding[@control.Control]]),
    )
    let pool = @voice.VoicePool(earlier, ctx, max_voices=1)
    pool.set_template(template) catch {
      error =>
        return refusal(error) &&
          @control.Control::all()
          .iter()
          .all(key => pool.bindings(key) == earlier.bindings().bindings(key)) &&
          pool.note_on(fixed([]), start) is None &&
          mixes_at(pool, 0.0, 0.0)
    }
    pool
  }
  let pan = if with_pan { initial } else { 0.0 }
  guard !refused &&
    pool.note_on(fixed([]), start) is None &&
    mixes_at(pool, pan, send) &&
    pool.apply_voice_control(start.handle(), Gain, gen.between(1.0e39, 1.0e40))
    is Some(Graph) &&
    mixes_at(pool, pan, send) else {
    return false
  }
  guard with_pan else { return true }
  let moved = if @dsp.is_finite(greatest) { greatest } else { least }
  pool.apply_voice_control(start.handle(), Pan, moved) is None &&
  mixes_at(pool, moved, send)
}

///|
test "prop: a pool admits custom gain, pan and send ranges only inside their mixer domains" {
  @qc.quick_check_fn(
    seed => voice_cells_stay_in_domain(seed) catch { _ => false },
    max_success=600,
  )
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
  let graph = @graph.AnalyzedGraph::analyze(
    @graph.GraphDocument::of([
      ("level", @graph.DspNode::constant(gen.between(0.1, 1.0))),
      ("out", @graph.DspNode::output("level")),
    ]),
  )
  let params : Array[(@voice.VoiceParam, @control.Control, Double, Double)] = [
    (Gain, Gain, 0.0, 3.4028235677973362e38),
    (Pan, Pan, -1.0, 1.0),
    (Send, Room, 0.0, 1.0),
  ]
  let initial = [1.0, 0.0, 0.0]
  let bound = params.map(_ => gen.next(2) == 0)
  let bindings = [
    for index, param in params if bound[index] => param.0.binding(param.1)
  ]
  let pool = @voice.VoicePool(
    @graph.BoundTemplate::of(graph, bindings),
    ctx,
    max_voices=1,
  )
  let reference = @graph.Dsp::compile(
    @graph.BoundTemplate::of(graph, ([] : Array[@graph.ControlBinding[Int32]])),
    ctx,
  )
  reference.process(ctx)
  let mono = reference.left()
  let values = initial.copy()
  let issued : Array[@voice.VoiceHandle] = []
  let start = @voice.NoteStart()
  let left = @dsp.AudioBuffer::filled(4)
  let right = @dsp.AudioBuffer::filled(4)
  let send_left = @dsp.AudioBuffer::filled(4)
  let send_right = @dsp.AudioBuffer::filled(4)
  for step in 0..<(2 + gen.next(16)) {
    let op = if step == 0 { 0 } else { gen.next(5) }
    match op {
      0 => {
        guard pool.note_on(fixed([]), start) is None else { return false }
        issued.push(start.handle())
        for index in 0..<3 {
          values[index] = initial[index]
        }
      }
      1 | 2 => {
        let handle = issued[gen.next(issued.length())]
        let index = gen.next(3)
        let (_, key, least, greatest) = params[index]
        let value = frame_value(gen, least, greatest)
        let result = pool.apply_voice_control(handle, key, value)
        if handle != issued[issued.length() - 1] {
          guard result is Some(InvalidVoiceHandle) &&
            pool.last_rejection() == Some(InvalidVoiceHandle(handle)) else {
            return false
          }
        } else if !bound[index] {
          guard result is Some(Graph) &&
            pool.last_rejection() == Some(Graph(UnknownKey(key, entry=None))) else {
            return false
          }
        } else if !(value >= least && value <= greatest) {
          guard result is Some(Graph) &&
            pool.last_rejection()
            is Some(Graph(InvalidCellValue(got_key, name, got, entry=None))) &&
            got_key == key &&
            got.reinterpret_as_uint64() == value.reinterpret_as_uint64() &&
            params[index].0.binding(key).target is Cell(name=wanted, ..) &&
            name == wanted else {
            return false
          }
        } else {
          guard result is None else { return false }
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
            ctx,
            output=@dsp.StereoBuffer(left~, right~),
            reverb_send=@dsp.StereoBuffer(left=send_left, right=send_right),
          )
        } else {
          pool.process(ctx, output=@dsp.StereoBuffer(left~, right~))
        }
        let pan = @dsp.PanPosition(values[1])
        let gain = Float::from_double(values[0])
        let left_gain = gain * @dsp.pan_left_gain(pan)
        let right_gain = gain * @dsp.pan_right_gain(pan)
        let clean = (sample : Float) => {
          if @dsp.is_finite(sample.to_double()) {
            sample
          } else {
            0.0
          }
        }
        for i in 0..<4 {
          let dry_left = mono.get(i) * left_gain
          let dry_right = mono.get(i) * right_gain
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
