///|
/// A candidate sound paired with the source offset of the leaf that produced it.
#valtype
priv struct CandidateSound {
  sound : @sound.Sound
  pos : Int32
}

///|
/// Abstract payload for `AudibleUpperBound` evaluation.
/// Tracks the set of candidate sounds (with earliest source offset per sound)
/// an event can produce while delegating time-dependent control buses
/// (`GateRatio` multiplication and `Hold` presence) directly to
/// `@pattern.PatternDoc::merge_control`.
#valtype
priv struct CandidateEvent {
  sounds : Array[CandidateSound]
  controls : @pattern.ControlMap
}

///|
fn CandidateEvent::CandidateEvent(
  sound : @sound.Sound,
  pos : Int32,
) -> CandidateEvent {
  { sounds: [{ sound, pos, }], controls: @pattern.ControlMap::empty(), }
}

///|
fn CandidateEvent::is_heard(self : CandidateEvent) -> Bool {
  self.controls.get(Hold) is Some(_) ||
  !(self.controls.get(GateRatio) is Some(0.0))
}

///|
impl @pattern.WithControls for CandidateEvent with fn controls(self) {
  self.controls
}

///|
impl @pattern.WithControls for CandidateEvent with fn with_controls(
  self,
  controls,
) {
  { ..self, controls: self.controls.merge(controls), }
}

///|
/// Abstract voice update in `AudibleUpperBound` mode:
/// - `Replace(v, pos)`: deterministic voice override replacing prior candidates.
/// - `Overlay(v, pos)`: probabilistic voice override (inside a `0 < p < 1` `Degrade`)
///   joining with prior candidates because the override may drop out at runtime.
priv enum VoiceChange {
  Replace(@sound.Sound, Int32)
  Overlay(@sound.Sound, Int32)
}

///|
fn add_candidate_sound(
  sounds : Array[CandidateSound],
  sound : @sound.Sound,
  pos : Int32,
) -> Unit {
  for i, existing in sounds {
    if existing.sound == sound {
      if pos < existing.pos {
        sounds[i] = { sound, pos, }
      }
      return
    }
  }
  sounds.push({ sound, pos, })
}

///|
fn apply_voice_change(
  event : CandidateEvent,
  change : VoiceChange,
) -> CandidateEvent {
  if event.sounds.is_empty() {
    return event
  }
  let sounds : Array[CandidateSound] = match change {
    Replace(sound, pos) => [{ sound, pos, }]
    Overlay(sound, pos) => {
      let next = event.sounds.copy()
      add_candidate_sound(next, sound, pos)
      next
    }
  }
  { ..event, sounds, }
}

///|
fn scaled_signal(
  shape : SignalShape,
  low : Double,
  high : Double,
) -> (@pattern.SignalTime) -> Double {
  time => @control.interpolate(low, high, shape.value_at(time))
}

///|
fn signal_signature(
  shape : SignalShape,
  low : Double,
  high : Double,
  rate : @pattern.TimeScale,
) -> String {
  let factor = rate.factor()
  "\{shape.name()}:\{low}:\{high}:\{factor.numerator()}:\{factor.denominator()}"
}

///|
fn degrade_salt(step : Int32?) -> String {
  match step {
    None => ""
    Some(step) => ":step:\{step}"
  }
}

///|
let unused_seed : @identity.ContentSeed = @identity.ContentSeed::from_text("")

///|
/// Evaluated `PatternDoc` paired with its content seed (for `Degrade`) and its
/// pure semantic live-reload key (decoupled from internal DAG `PatternNodeId`).
#valtype
priv struct Evaluated[A] {
  doc : @pattern.PatternDoc[A]
  seed : @identity.ContentSeed
  key : String
}

///|
fn[A] Evaluated::Evaluated(
  doc : @pattern.PatternDoc[A],
  seed : @identity.ContentSeed,
  key~ : String = "",
) -> Evaluated[A] {
  { doc, seed, key, }
}

///|
fn semantic_atom_key(kind : String, value : String) -> String {
  "s:\{kind}:\{@identity.encode_name(value)}"
}

///|
fn structural_key(
  kind : String,
  inputs : Array[String],
  params~ : String = "",
) -> String {
  let parts = inputs.map(input => "\{input.length()}:\{input}")
  if params != "" {
    parts.push(@identity.encode_name(params))
  }
  "s:\{kind}:\{parts.join(":")}"
}

///|
fn branch_key(
  kind : String,
  left : String,
  right : String,
  params~ : String = "",
) -> String {
  let pair = match right.find(left) {
    Some(start) => "range:\{start}:\{left.length()}:\{right}"
    None => "pair:\{left.length()}:\{left}:\{right}"
  }
  "s:\{kind}:\{@identity.encode_name(params)}:\{pair}"
}

///|
/// Per-evaluation state for lowering a `PatternExpr` DAG to `@pattern.PatternDoc`.
priv struct EvalContext[A] {
  anchors : SourceAnchors?
  expr_pos : ((PatternExpr) -> Int32)?
  voice_pos : ((PatternExpr) -> ArrayView[Int32])?
  mut next_serial : Int32
  reference_counts : Map[String, Int32]
  score_memo : Map[PatternExpr, Evaluated[A]]
}

///|
fn[A] EvalContext::EvalContext(
  anchors? : SourceAnchors,
  expr_pos? : (PatternExpr) -> Int32,
  voice_pos? : (PatternExpr) -> ArrayView[Int32],
) -> EvalContext[A] {
  {
    anchors,
    expr_pos,
    voice_pos,
    next_serial: 0,
    reference_counts: Map([]),
    score_memo: Map([]),
  }
}

///|
fn[A] EvalContext::fresh_id(self : EvalContext[A]) -> @identity.PatternNodeId {
  let serial = self.next_serial
  self.next_serial = serial + 1
  @identity.PatternNodeId::generated(serial)
}

///|
fn[A] EvalContext::claim_reference_key(
  self : EvalContext[A],
  site : @identity.PatternNodeId,
) -> String {
  let key = site.value()
  let index = self.reference_counts.get(key).unwrap_or(0)
  self.reference_counts[key] = index + 1
  if index == 0 {
    key
  } else {
    site.copy(index).value()
  }
}

///|
fn[A] compose_seed(
  kind : String,
  children : Array[Evaluated[A]],
  params~ : String = "",
) -> @identity.ContentSeed {
  @identity.ContentSeed::compose(kind, children, child => child.seed, params~)
}

///|
fn[A, B] EvalContext::make_silence_doc(self : EvalContext[A]) -> Evaluated[B] {
  let key = "s:silence"
  Evaluated::Evaluated(
    @pattern.PatternDoc::silence(id=self.fresh_id(), entry_key=key),
    @identity.ContentSeed::from_text("silence"),
    key~,
  )
}

///|
fn note_key(note : @sound.Note) -> String {
  semantic_atom_key("note", "\{note.sound.name()}:\{note.pitch}")
}

///|
fn[A : ScoreValue] EvalContext::note_doc(
  self : EvalContext[A],
  note : @sound.Note,
  pos~ : Int32 = 0,
  key~ : String = note_key(note),
  source_atom? : @identity.SourceAtomId,
) -> Evaluated[A] {
  let content = note.content()
  Evaluated::Evaluated(
    @pattern.PatternDoc::atom(
      id=self.fresh_id(),
      source_atom?,
      value=A::from_note(note, pos),
      content~,
      entry_key=key,
    ),
    if A::is_exact() {
      @identity.ContentSeed::from_text(content)
    } else {
      unused_seed
    },
    key~,
  )
}

///|
fn[A : ScoreValue, B] EvalContext::fast_doc(
  self : EvalContext[A],
  item : Evaluated[B],
  scale : @pattern.TimeScale,
) -> Evaluated[B] raise @pattern.PatternDocError {
  let factor = scale.factor()
  let params = "\{factor.numerator()}:\{factor.denominator()}"
  let seed = if A::is_exact() {
    compose_seed("fast", [item], params~)
  } else {
    unused_seed
  }
  let key = structural_key("fast", [item.key], params~)
  Evaluated::Evaluated(
    item.doc.fast(id=self.fresh_id(), factor=scale),
    seed,
    key~,
  )
}

///|
fn[A, B, C] EvalContext::merge_values_doc(
  self : EvalContext[A],
  left : Evaluated[B],
  right : Evaluated[C],
  apply : (B, C) -> B,
  seed : @identity.ContentSeed,
) -> Evaluated[B] raise @pattern.PatternDocError {
  let key = structural_key("instruments", [left.key, right.key])
  Evaluated::Evaluated(
    @pattern.PatternDoc::merge_values(
      id=self.fresh_id(),
      left=left.doc,
      right=right.doc,
      apply~,
    ),
    seed,
    key~,
  )
}

///|
/// One-level algebra lowering `PatternStructure[Evaluated[B]]` to `Evaluated[B]`.
fn[A : ScoreValue, B] EvalContext::eval_structure(
  self : EvalContext[A],
  structure : PatternStructure[Evaluated[B]],
) -> Evaluated[B] raise @pattern.PatternDocError {
  match structure {
    Silence => self.make_silence_doc()
    Sequence(items) => {
      let docs = items.iter().map(item => item.doc).collect()
      let keys = items.iter().map(item => item.key).collect()
      let key = structural_key("seq", keys)
      let seed = if A::is_exact() {
        compose_seed("seq", items.iter().collect())
      } else {
        unused_seed
      }
      Evaluated::Evaluated(
        @pattern.PatternDoc::sequence(id=self.fresh_id(), docs~, entry_key=key),
        seed,
        key~,
      )
    }
    Stack([only]) => only
    Stack(items) => {
      let docs = items.iter().map(item => item.doc).collect()
      let keys = items.iter().map(item => item.key).collect()
      let key = structural_key("stack", keys)
      let seed = if A::is_exact() {
        compose_seed("stack", items.iter().collect())
      } else {
        unused_seed
      }
      Evaluated::Evaluated(
        @pattern.PatternDoc::stack(id=self.fresh_id(), docs~),
        seed,
        key~,
      )
    }
    Weighted(items) => {
      let params = items.weights().map(w => "\{w}").join(":")
      let seed = if A::is_exact() {
        compose_seed("weighted_seq", items.members(), params~)
      } else {
        unused_seed
      }
      let slots = items.map(item => item.doc)
      let keys = items.members().map(item => item.key)
      let key = structural_key("weighted_seq", keys, params~)
      Evaluated::Evaluated(
        @pattern.PatternDoc::sequence_weighted(
          id=self.fresh_id(),
          slots~,
          entry_key=key,
        ),
        seed,
        key~,
      )
    }
    Reverse(item) => {
      let seed = if A::is_exact() {
        compose_seed("rev", [item])
      } else {
        unused_seed
      }
      let key = structural_key("rev", [item.key])
      Evaluated::Evaluated(item.doc.rev(id=self.fresh_id()), seed, key~)
    }
    Fast(item, scale) => self.fast_doc(item, scale)
    Slow(item, scale) => {
      let factor = scale.factor()
      let params = "\{factor.numerator()}:\{factor.denominator()}"
      let seed = if A::is_exact() {
        compose_seed("slow", [item], params~)
      } else {
        unused_seed
      }
      let key = structural_key("slow", [item.key], params~)
      Evaluated::Evaluated(
        item.doc.slow(id=self.fresh_id(), factor=scale),
        seed,
        key~,
      )
    }
    Iter(item, cycles) => {
      let params = "\{cycles.count()}"
      let seed = if A::is_exact() {
        compose_seed("iter", [item], params~)
      } else {
        unused_seed
      }
      let key = structural_key("iter", [item.key], params~)
      Evaluated::Evaluated(
        item.doc.iter(id=self.fresh_id(), cycles~),
        seed,
        key~,
      )
    }
    LoopCycle(item, span) => {
      let params = "\{span.start}:\{span.cycles.count()}"
      let seed = if A::is_exact() {
        compose_seed("loopCycle", [item], params~)
      } else {
        unused_seed
      }
      let key = structural_key("loopCycle", [item.key], params~)
      Evaluated::Evaluated(
        item.doc.loop_cycle(id=self.fresh_id(), span~),
        seed,
        key~,
      )
    }
    Scramble(item, scramble) => {
      let params = "\{scramble.slots}:\{scramble.probability.value()}:\{scramble.seed}"
      let seed = if A::is_exact() {
        compose_seed("scramble", [item], params~)
      } else {
        unused_seed
      }
      let key = structural_key("scramble", [item.key], params~)
      Evaluated::Evaluated(
        item.doc.scramble(id=self.fresh_id(), scramble~),
        seed,
        key~,
      )
    }
    Ply(item, count) => {
      let params = "\{count.value()}"
      let seed = if A::is_exact() {
        compose_seed("ply", [item], params~)
      } else {
        unused_seed
      }
      let key = structural_key("ply", [item.key], params~)
      Evaluated::Evaluated(item.doc.ply(id=self.fresh_id(), count~), seed, key~)
    }
    Euclid(item, rhythm) => {
      let params = "\{rhythm}"
      let seed = if A::is_exact() {
        compose_seed("euclid", [item], params~)
      } else {
        unused_seed
      }
      let key = structural_key("euclid", [item.key], params~)
      Evaluated::Evaluated(
        item.doc.euclid(id=self.fresh_id(), rhythm~, entry_key=key),
        seed,
        key~,
      )
    }
    Degrade(item, probability, step) =>
      if A::is_exact() {
        let salt = degrade_salt(step)
        let params = "\{probability.value()}\{salt}"
        let rng_seed = item.seed
          .then(@identity.ContentSeed::from_text(salt))
          .rng_seed()
        let seed = compose_seed("degrade", [item], params~)
        let key = structural_key("degrade", [item.key], params~)
        Evaluated::Evaluated(
          item.doc.degrade_by(id=self.fresh_id(), p=probability, seed=rng_seed),
          seed,
          key~,
        )
      } else if probability.value() >= 1.0 {
        self.make_silence_doc()
      } else {
        item
      }
    Every(left, right, cycles) => {
      let params = "\{cycles.count()}"
      let key = branch_key("every", left.key, right.key, params~)
      Evaluated::Evaluated(
        left.doc.every(
          id=self.fresh_id(),
          n=cycles,
          transformed=right.doc,
          entry_key=key,
        ),
        if A::is_exact() {
          compose_seed("every", [left, right], params~)
        } else {
          unused_seed
        },
        key~,
      )
    }
  }
}

///|
fn EvalContext::eval_voice(
  self : EvalContext[ScoreEvent],
  tree : PatternTree[@sound.Sound],
) -> Evaluated[@sound.Sound] raise @pattern.PatternDocError {
  tree.fold(combine=s => self.eval_structure(s), leaf=voice => {
    let content = "instrument:\{voice.name()}"
    let key = semantic_atom_key("instrument", voice.name())
    Evaluated::Evaluated(
      @pattern.PatternDoc::atom(id=self.fresh_id(), value=voice, content~),
      @identity.ContentSeed::from_text(content),
      key~,
    )
  })
}

///|
fn[L] count_tree_leaves(tree : PatternTree[L]) -> Int32 {
  match tree {
    Leaf(_) => 1
    Combine(structure) => {
      let mut total = 0
      structure.each_child(child => total = total + count_tree_leaves(child))
      total
    }
  }
}

///|
fn next_leaf_pos(positions : ArrayView[Int32], cursor : Ref[Int32]) -> Int32 {
  let index = cursor.val
  cursor.val = index + 1
  if index < positions.length() {
    positions[index]
  } else {
    0
  }
}

///|
fn EvalContext::eval_upper_voice(
  self : EvalContext[CandidateEvent],
  tree : PatternTree[@sound.Sound],
  positions : ArrayView[Int32],
  cursor : Ref[Int32],
  uncertain~ : Bool = false,
) -> Evaluated[VoiceChange] raise @pattern.PatternDocError {
  match tree {
    Leaf(voice) => {
      let pos = next_leaf_pos(positions, cursor)
      let change : VoiceChange = if uncertain {
        Overlay(voice, pos)
      } else {
        Replace(voice, pos)
      }
      Evaluated::Evaluated(
        @pattern.PatternDoc::atom(
          id=self.fresh_id(),
          value=change,
          content="instrument:\{voice.name()}",
        ),
        unused_seed,
      )
    }
    Combine(Degrade(child, p, _)) =>
      if p.value() >= 1.0 {
        cursor.val = cursor.val + count_tree_leaves(child)
        self.make_silence_doc()
      } else {
        self.eval_upper_voice(
          child,
          positions,
          cursor,
          uncertain=uncertain || p.value() > 0.0,
        )
      }
    Combine(structure) =>
      self.eval_structure(
        structure.map(child => {
          self.eval_upper_voice(child, positions, cursor, uncertain~)
        }),
      )
  }
}

///|
/// Upper-bound `GateRatio` control bus: because `Control::nesting` multiplies
/// `GateRatio`, any probabilistic factor (`Degrade` with `p > 0`) can drop out
/// (multiplying by 1) and therefore cannot deterministically close the gate.
fn EvalContext::eval_upper_gate(
  self : EvalContext[CandidateEvent],
  tree : PatternTree[ControlInput],
) -> Evaluated[@pattern.ControlMap] raise @pattern.PatternDocError {
  match tree {
    Combine(Degrade(_, p, _)) if p.value() > 0.0 => self.make_silence_doc()
    Combine(structure) =>
      self.eval_structure(structure.map(child => self.eval_upper_gate(child)))
    Leaf(Value(value)) =>
      Evaluated::Evaluated(
        @pattern.PatternDoc::control_atom(
          id=self.fresh_id(),
          key=GateRatio,
          value~,
        ),
        unused_seed,
      )
    Leaf(Signal(shape, low~, high~, rate~)) => {
      let id = self.fresh_id()
      let shaped_doc = match shape {
        Ramp => {
          let value = if low == 0.0 && high == 0.0 { 0.0 } else { 1.0 }
          @pattern.PatternDoc::control_atom(id~, key=GateRatio, value~)
        }
        _ =>
          @pattern.PatternDoc::continuous(
            id~,
            key=GateRatio,
            f=scaled_signal(shape, low, high),
            signature=signal_signature(shape, low, high, rate),
            period=Some(@pattern.Period::one()),
          )
      }
      let shaped = Evaluated::Evaluated(shaped_doc, unused_seed)
      if rate == @pattern.TimeScale::unit() {
        shaped
      } else {
        self.fast_doc(shaped, rate)
      }
    }
  }
}

///|
/// Upper-bound `Hold` control bus: preserves `Hold` presence across downstream
/// time transforms (`ply`, `rev`, `slice`, `every`) via `merge_control`.
fn EvalContext::eval_upper_hold(
  self : EvalContext[CandidateEvent],
  tree : PatternTree[ControlInput],
) -> Evaluated[@pattern.ControlMap] raise @pattern.PatternDocError {
  tree.fold(combine=s => self.eval_structure(s), leaf=leaf => {
    let value = match leaf {
      Value(v) => v
      Signal(_, ..) => 1.0
    }
    Evaluated::Evaluated(
      @pattern.PatternDoc::control_atom(id=self.fresh_id(), key=Hold, value~),
      unused_seed,
    )
  })
}

///|
fn[A : ScoreValue] EvalContext::eval_slice(
  self : EvalContext[A],
  tree : PatternTree[Int32],
  count : Int32,
) -> Evaluated[@pattern.ControlMap] raise @pattern.PatternDocError {
  tree.fold(combine=s => self.eval_structure(s), leaf=index => {
    let begin = index.to_double() / count.to_double()
    let end_ = if index + 1 == count {
      1.0
    } else {
      (index + 1).to_double() / count.to_double()
    }
    let content = "slice:\{count}:\{index}"
    let controls = @pattern.ControlMap::single(Begin, begin).set(End, end_)
    let key = semantic_atom_key("slice", "\{count}:\{index}")
    Evaluated::Evaluated(
      @pattern.PatternDoc::atom(id=self.fresh_id(), value=controls, content~),
      if A::is_exact() {
        @identity.ContentSeed::from_text(content)
      } else {
        unused_seed
      },
      key~,
    )
  })
}

///|
fn EvalContext::eval_control(
  self : EvalContext[ScoreEvent],
  tree : PatternTree[ControlInput],
  control : ScoreControl,
  signal_source : @identity.SourceAtomId?,
) -> Evaluated[@pattern.ControlMap] raise @pattern.PatternDocError {
  let name = control.name()
  tree.fold(combine=s => self.eval_structure(s), leaf=leaf => {
    match leaf {
      Value(value) => self.eval_control_value(control, value)
      Signal(shape, low~, high~, rate~) => {
        let signature = signal_signature(shape, low, high, rate)
        let key = semantic_atom_key("signal", "\{name}:\{signature}")
        let docs = [
          for key in control.keys() => {
            let id = self.fresh_id()
            let f = scaled_signal(shape, low, high)
            match shape {
              Ramp =>
                @pattern.PatternDoc::once(
                  id~,
                  key~,
                  f~,
                  signature~,
                  source=signal_source,
                )
              _ =>
                @pattern.PatternDoc::continuous(
                  id~,
                  key~,
                  f~,
                  signature~,
                  period=Some(@pattern.Period::one()),
                  source=signal_source,
                )
            }
          }
        ]
        let shaped_doc = match docs {
          [only] => only
          _ => @pattern.PatternDoc::stack(id=self.fresh_id(), docs~)
        }
        let shaped = Evaluated::Evaluated(
          shaped_doc,
          @identity.ContentSeed::from_text("signal:\{name}:\{signature}"),
          key~,
        )
        if rate == @pattern.TimeScale::unit() {
          shaped
        } else {
          let fast = self.fast_doc(shaped, rate)
          { ..fast, key, }
        }
      }
    }
  })
}

///|
/// One value for every key that `control` has.
fn EvalContext::eval_control_value(
  self : EvalContext[ScoreEvent],
  control : ScoreControl,
  value : Double,
) -> Evaluated[@pattern.ControlMap] {
  let text = "\{control.name()}:\{value}"
  let content = "control:\{text}"
  Evaluated::Evaluated(
    @pattern.PatternDoc::atom(
      id=self.fresh_id(),
      value=control
        .keys()
        .fold(init=@pattern.ControlMap::empty(), (controls, key) => {
          controls.set(key, value)
        }),
      content~,
    ),
    @identity.ContentSeed::from_text(content),
    key=semantic_atom_key("control", text),
  )
}

///|
/// Evaluation algebra separating exact playback (`ScoreEvent`) from sound
/// periodic audibility upper-bound analysis (`CandidateEvent`).
priv trait ScoreValue: @pattern.WithControls {
  fn is_exact() -> Bool
  fn from_note(@sound.Note, Int32) -> Self
  fn eval_instruments(
    EvalContext[Self],
    PatternExpr,
    Evaluated[Self],
    PatternTree[@sound.Sound],
  ) -> Evaluated[Self] raise @pattern.PatternDocError
  fn eval_set_control(EvalContext[Self], Evaluated[Self], ScoreControl, Double) -> Evaluated[
    Self,
  ] raise @pattern.PatternDocError
  fn eval_modulate_control(
    EvalContext[Self],
    Evaluated[Self],
    PatternTree[ControlInput],
    ScoreControl,
    @identity.SourceAtomId?,
  ) -> Evaluated[Self] raise @pattern.PatternDocError
}

///|
impl ScoreValue for ScoreEvent with fn is_exact() {
  true
}

///|
impl ScoreValue for ScoreEvent with fn from_note(note, _pos) {
  ScoreEvent(note)
}

///|
impl ScoreValue for ScoreEvent with fn eval_instruments(
  ctx,
  _expr,
  left,
  voices,
) {
  let right = ctx.eval_voice(voices)
  let seed = @identity.ContentSeed::compose(
    "instruments",
    [left.seed, right.seed],
    s => s,
  )
  ctx.merge_values_doc(
    left,
    right,
    (event, sound) => { ..event, note: { ..event.note, sound, }, },
    seed,
  )
}

///|
impl ScoreValue for ScoreEvent with fn eval_set_control(
  ctx,
  left,
  control,
  value,
) {
  let params = "\{control.name()}:\{value}"
  let right = ctx.eval_control_value(control, value)
  let seed = compose_seed("merge_control", [left], params~)
  let key = structural_key("merge_control", [left.key], params~)
  Evaluated::Evaluated(
    @pattern.PatternDoc::merge_control(
      id=ctx.fresh_id(),
      left=left.doc,
      right=right.doc,
    ),
    seed,
    key~,
  )
}

///|
impl ScoreValue for ScoreEvent with fn eval_modulate_control(
  ctx,
  left,
  values,
  control,
  signal_source,
) {
  let right = ctx.eval_control(values, control, signal_source)
  let seed = @identity.ContentSeed::compose(
    "merge_control",
    [left.seed, right.seed],
    s => s,
    params=control.name(),
  )
  let key = structural_key(
    "merge_control",
    [left.key, right.key],
    params=control.name(),
  )
  Evaluated::Evaluated(
    @pattern.PatternDoc::merge_control(
      id=ctx.fresh_id(),
      left=left.doc,
      right=right.doc,
    ),
    seed,
    key~,
  )
}

///|
impl ScoreValue for CandidateEvent with fn is_exact() {
  false
}

///|
impl ScoreValue for CandidateEvent with fn from_note(note, pos) {
  CandidateEvent(note.sound, pos)
}

///|
impl ScoreValue for CandidateEvent with fn eval_instruments(
  ctx,
  expr,
  left,
  voices,
) {
  let positions : ArrayView[Int32] = match ctx.voice_pos {
    Some(f) => f(expr)
    None => []
  }
  let right = ctx.eval_upper_voice(voices, positions, Ref(0))
  ctx.merge_values_doc(left, right, apply_voice_change, unused_seed)
}

///|
impl ScoreValue for CandidateEvent with fn eval_set_control(
  ctx,
  left,
  control,
  value,
) {
  match control {
    Common(GateRatio | Hold as key) => {
      let right = @pattern.PatternDoc::control_atom(
        id=ctx.fresh_id(),
        key~,
        value~,
      )
      Evaluated::Evaluated(
        @pattern.PatternDoc::merge_control(
          id=ctx.fresh_id(),
          left=left.doc,
          right~,
        ),
        unused_seed,
      )
    }
    _ => left
  }
}

///|
impl ScoreValue for CandidateEvent with fn eval_modulate_control(
  ctx,
  left,
  values,
  control,
  _signal_source,
) {
  match control {
    Common(GateRatio) => {
      let right = ctx.eval_upper_gate(values)
      Evaluated::Evaluated(
        @pattern.PatternDoc::merge_control(
          id=ctx.fresh_id(),
          left=left.doc,
          right=right.doc,
        ),
        unused_seed,
      )
    }
    Common(Hold) => {
      let right = ctx.eval_upper_hold(values)
      Evaluated::Evaluated(
        @pattern.PatternDoc::merge_control(
          id=ctx.fresh_id(),
          left=left.doc,
          right=right.doc,
        ),
        unused_seed,
      )
    }
    _ => left
  }
}

///|
fn[A : ScoreValue] EvalContext::push_unevaluated_children(
  self : EvalContext[A],
  expr : PatternExpr,
  stack : Array[(PatternExpr, Bool)],
) -> Unit {
  fn push_if_missing(child : PatternExpr) -> Unit {
    if !self.score_memo.contains(child) {
      stack.push((child, false))
    }
  }
  match expr.kind {
    Combine(Degrade(_, p, _)) if !A::is_exact() && p.value() >= 1.0 => ()
    Combine(structure) => {
      let children : Array[PatternExpr] = []
      structure.each_child(child => children.push(child))
      for i = children.length() - 1; i >= 0; i = i - 1 {
        push_if_missing(children[i])
      }
    }
    Reference(_, target, ..) => push_if_missing(target)
    Jux(base, changed) => {
      push_if_missing(changed)
      push_if_missing(base)
    }
    Instruments(base, _)
    | Slice(base, _, _)
    | SetControl(base, _, _)
    | ModulateControl(base, _, _) => push_if_missing(base)
    Play(_) | Chord(_, _) => ()
  }
}

///|
fn[A : ScoreValue] EvalContext::evaluate_node(
  self : EvalContext[A],
  expr : PatternExpr,
) -> Evaluated[A] raise @pattern.PatternDocError {
  let anchors = self.anchors
  let source_atom = anchors.bind(a => a.atom_for(expr))
  let evaluated = match expr.kind {
    Combine(Silence) => self.make_silence_doc()
    Combine(Degrade(_, p, _)) if !A::is_exact() && p.value() >= 1.0 =>
      self.make_silence_doc()
    Combine(structure) =>
      self.eval_structure(structure.map(child => self.score_memo[child]))
    Reference(site, target, label~) => {
      let inner = self.score_memo[target]
      let key = self.claim_reference_key(site)
      let id = self.fresh_id()
      let doc = match anchors.bind(a => a.binding_for(expr)) {
        None =>
          @pattern.PatternDoc::reference(
            id~,
            definition=inner.doc,
            label?,
            entry_key=key,
          )
        Some(binding) => {
          let resolved_reference = @pattern.ResolvedReference::ResolvedReference(
            definition=inner.doc,
            definition_id=binding.definition_id,
            reference=binding.reference,
            binding=binding.binding,
          ) catch {
            _ => raise @pattern.MissingReferenceBinding(id)
          }
          @pattern.PatternDoc::reference_with_binding(
            id~,
            resolved_reference~,
            label?,
            entry_key=key,
          )
        }
      }
      Evaluated::Evaluated(doc, inner.seed, key~)
    }
    Play(note) => {
      let pos = match self.expr_pos {
        Some(f) => f(expr)
        None => 0
      }
      self.note_doc(note, pos~, source_atom?)
    }
    Chord(sound, notes) => {
      let pos = match self.expr_pos {
        Some(f) => f(expr)
        None => 0
      }
      let chord_key = semantic_atom_key(
        "chord",
        "\{sound.name()}:\{notes.map(n => n.to_string()).join(":")}",
      )
      let note_docs : Array[@pattern.PatternDoc[A]] = []
      for tone_index, midi in notes {
        let tone_key = "\{chord_key}:tone:\{tone_index}:\{midi}"
        note_docs.push(
          self.note_doc(
            @sound.Note(sound, pitch=midi.to_double()),
            pos~,
            key=tone_key,
            source_atom?,
          ).doc,
        )
      }
      let seed = if A::is_exact() {
        @identity.ContentSeed::from_text(
          "chord:\{notes.map(n => n.to_string()).join(":")}",
        )
      } else {
        unused_seed
      }
      Evaluated::Evaluated(
        @pattern.PatternDoc::stack(
          id=self.fresh_id(),
          docs=note_docs,
          attributable=false,
        ),
        seed,
        key=chord_key,
      )
    }
    Jux(base, changed) => {
      let left = self.score_memo[base]
      let right = self.score_memo[changed]
      let key = branch_key("jux", left.key, right.key)
      Evaluated::Evaluated(
        left.doc.jux(id=self.fresh_id(), transformed=right.doc, entry_key=key),
        if A::is_exact() {
          compose_seed("jux", [left, right])
        } else {
          unused_seed
        },
        key~,
      )
    }
    Instruments(base, voices) =>
      A::eval_instruments(self, expr, self.score_memo[base], voices)
    Slice(base, indices, count) => {
      let left = self.score_memo[base]
      let right = self.eval_slice(indices, count)
      let seed = if A::is_exact() {
        @identity.ContentSeed::compose(
          "slice",
          [left.seed, right.seed],
          s => s,
          params="\{count}",
        )
      } else {
        unused_seed
      }
      let key = structural_key(
        "slice",
        [left.key, right.key],
        params="\{count}",
      )
      Evaluated::Evaluated(
        @pattern.PatternDoc::merge_control_right(
          id=self.fresh_id(),
          left=left.doc,
          right=right.doc,
          entry_key=key,
        ),
        seed,
        key~,
      )
    }
    SetControl(child, control, value) =>
      A::eval_set_control(self, self.score_memo[child], control, value)
    ModulateControl(base, values, control) => {
      let signal_source = anchors.bind(a => a.signal_for(expr))
      A::eval_modulate_control(
        self,
        self.score_memo[base],
        values,
        control,
        signal_source,
      )
    }
  }
  match anchors.bind(a => a.frame_for(expr)) {
    Some(frame) =>
      Evaluated::Evaluated(
        evaluated.doc.with_source_frame(frame~),
        evaluated.seed,
        key=evaluated.key,
      )
    None => evaluated
  }
}

///|
fn[A : ScoreValue] EvalContext::eval_score(
  self : EvalContext[A],
  root : PatternExpr,
) -> Evaluated[A] raise @pattern.PatternDocError {
  if self.score_memo.get(root) is Some(cached) {
    return cached
  }
  let stack : Array[(PatternExpr, Bool)] = [(root, false)]
  while stack.pop() is Some((expr, ready)) {
    if self.score_memo.contains(expr) {
      continue
    }
    if !ready {
      stack.push((expr, true))
      self.push_unevaluated_children(expr, stack)
      continue
    }
    self.score_memo.set(expr, self.evaluate_node(expr))
  }
  self.score_memo[root]
}

///|
/// Shared compilation session for lowering one or more `PatternExpr` roots
/// (for example all sections of an arrangement) while preserving DAG sharing
/// and consistent structural node IDs across shared `let` definitions.
#internal(score_compilation)
pub struct ScoreDocCompiler {
  priv ctx : EvalContext[ScoreEvent]
}

///|
#internal(score_compilation)
pub fn ScoreDocCompiler::ScoreDocCompiler(
  anchors? : SourceAnchors,
) -> ScoreDocCompiler {
  { ctx: EvalContext(anchors?), }
}

///|
#internal(score_compilation)
pub fn ScoreDocCompiler::compile(
  self : ScoreDocCompiler,
  expr : PatternExpr,
) -> @pattern.PatternDoc[ScoreEvent] raise @pattern.PatternDocError {
  self.ctx.eval_score(expr).doc
}

///|
#internal(score_compilation)
pub fn ScoreDocCompiler::compile_with_seed(
  self : ScoreDocCompiler,
  expr : PatternExpr,
) -> (@pattern.PatternDoc[ScoreEvent], @identity.ContentSeed) raise @pattern.PatternDocError {
  let evaluated = self.ctx.eval_score(expr)
  (evaluated.doc, evaluated.seed)
}

///|
/// Evaluate this unified `PatternExpr` directly into a `@pattern.PatternDoc`,
/// attaching optional `anchors` for tracked source-origin lowering.
#internal(score_compilation)
pub fn PatternExpr::to_doc(
  self : PatternExpr,
  anchors? : SourceAnchors,
) -> @pattern.PatternDoc[ScoreEvent] raise @pattern.PatternDocError {
  ScoreDocCompiler(anchors?).compile(self)
}

///|
/// Evaluate this unified `PatternExpr` into both its `@pattern.PatternDoc` and
/// its content-addressed `ContentSeed`.
#internal(score_compilation)
pub fn PatternExpr::to_doc_with_seed(
  self : PatternExpr,
  anchors? : SourceAnchors,
) -> (@pattern.PatternDoc[ScoreEvent], @identity.ContentSeed) raise @pattern.PatternDocError {
  ScoreDocCompiler(anchors?).compile_with_seed(self)
}

///|
/// Evaluate this unified `PatternExpr` directly into a `PatternSnapshot`
/// through `@pattern.PatternDoc`.
#internal(score_compilation)
pub fn PatternExpr::to_snapshot(
  self : PatternExpr,
) -> @pattern.PatternSnapshot[ScoreEvent, Unit] raise @pattern.PatternDocError {
  self.to_doc().lower()
}

///|
/// Lower a generic `PatternTree[A]` into a `@pattern.PatternDoc[A]` using the
/// caller-supplied node ID generator, so multiple trees (e.g. voice-onset
/// overlays) can share one non-colliding ID sequence without duplicating
/// `PatternStructure` lowering.
#internal(score_compilation)
pub fn[A] PatternTree::to_doc(
  self : PatternTree[A],
  next_id~ : () -> @identity.PatternNodeId,
) -> @pattern.PatternDoc[A] raise @pattern.PatternDocError {
  self.fold(
    combine=structure => {
      match structure {
        Silence => @pattern.PatternDoc::silence(id=next_id())
        Sequence([only]) => only
        Sequence(docs) =>
          @pattern.PatternDoc::sequence(
            id=next_id(),
            docs=docs.iter().collect(),
          )
        Stack([only]) => only
        Stack(docs) =>
          @pattern.PatternDoc::stack(id=next_id(), docs=docs.iter().collect())
        Weighted(slots) =>
          @pattern.PatternDoc::sequence_weighted(id=next_id(), slots~)
        Reverse(doc) => doc.rev(id=next_id())
        Fast(doc, factor) => doc.fast(id=next_id(), factor~)
        Slow(doc, factor) => doc.slow(id=next_id(), factor~)
        Iter(doc, cycles) => doc.iter(id=next_id(), cycles~)
        LoopCycle(doc, span) => doc.loop_cycle(id=next_id(), span~)
        Scramble(doc, scramble) => doc.scramble(id=next_id(), scramble~)
        Ply(doc, count) => doc.ply(id=next_id(), count~)
        Euclid(doc, rhythm) => doc.euclid(id=next_id(), rhythm~)
        Degrade(doc, p, _) =>
          if p.value() <= 0.0 {
            doc
          } else if p.value() >= 1.0 {
            @pattern.PatternDoc::silence(id=next_id())
          } else {
            doc.degrade_by(id=next_id(), p~)
          }
        Every(base, changed, cycles) =>
          base.every(id=next_id(), n=cycles, transformed=changed)
      }
    },
    leaf=value => @pattern.PatternDoc::pure(id=next_id(), value~),
  )
}

///|
const ONSET_WORK_LIMIT : Double = 4096.0

///|
fn collect_tree_samples(
  tree : PatternTree[@sound.Sound],
  positions : ArrayView[Int32],
  cursor : Ref[Int32],
  add : (@sound.Sound, Int32) -> Unit raise?,
) -> Unit raise? {
  match tree {
    Leaf(sound) => add(sound, next_leaf_pos(positions, cursor))
    Combine(structure) =>
      structure.each_child(child => {
        collect_tree_samples(child, positions, cursor, add)
      })
  }
}

///|
/// Outer time transform or scalar audibility control preserved when
/// decomposing a `Stack` on `ONSET_WORK_LIMIT` overflow.
#derive(Eq, Hash)
priv enum OuterOp {
  Reverse
  Fast(@pattern.TimeScale)
  Slow(@pattern.TimeScale)
  Iter(@time.CycleCount)
  LoopCycle(@time.CycleLoop)
  Ply(@pattern.PlyCount)
  Euclid(@rhythm.Rhythm)
  ClosedGate
  Held
}

///|
fn OuterOp::apply(
  self : OuterOp,
  ctx : EvalContext[CandidateEvent],
  doc : @pattern.PatternDoc[CandidateEvent],
) -> @pattern.PatternDoc[CandidateEvent] raise @pattern.PatternDocError {
  match self {
    Reverse => doc.rev(id=ctx.fresh_id())
    Fast(scale) => doc.fast(id=ctx.fresh_id(), factor=scale)
    Slow(scale) => doc.slow(id=ctx.fresh_id(), factor=scale)
    Iter(cycles) => doc.iter(id=ctx.fresh_id(), cycles~)
    LoopCycle(span) => doc.loop_cycle(id=ctx.fresh_id(), span~)
    Ply(count) => doc.ply(id=ctx.fresh_id(), count~)
    Euclid(rhythm) => doc.euclid(id=ctx.fresh_id(), rhythm~)
    ClosedGate =>
      @pattern.PatternDoc::merge_control(
        id=ctx.fresh_id(),
        left=doc,
        right=@pattern.PatternDoc::control_atom(
          id=ctx.fresh_id(),
          key=GateRatio,
          value=0.0,
        ),
      )
    Held =>
      @pattern.PatternDoc::merge_control(
        id=ctx.fresh_id(),
        left=doc,
        right=@pattern.PatternDoc::control_atom(
          id=ctx.fresh_id(),
          key=Hold,
          value=1.0,
        ),
      )
  }
}

///|
/// Persistent innermost-first chain of outer operations for O(1) push,
/// structural `Eq`/`Hash` memoization, and direct inside-out application.
#derive(Eq, Hash)
priv enum OuterOps {
  Empty
  Wrap(OuterOp, OuterOps)
}

///|
fn OuterOps::apply(
  self : OuterOps,
  ctx : EvalContext[CandidateEvent],
  doc : @pattern.PatternDoc[CandidateEvent],
) -> @pattern.PatternDoc[CandidateEvent] raise @pattern.PatternDocError {
  match self {
    Empty => doc
    Wrap(op, rest) => rest.apply(ctx, op.apply(ctx, doc))
  }
}

///|
/// Lattice of outer scalar audibility controls (`Open < Closed < Held`), where
/// `Hold` always overrides `GateRatio(0)`.
priv enum GateState {
  Open
  Closed
  Held
}

///|
#valtype
priv struct OuterContext {
  ops : OuterOps
  has_time_transform : Bool
  gate : GateState
}

///|
fn OuterContext::empty() -> OuterContext {
  { ops: Empty, has_time_transform: false, gate: Open, }
}

///|
fn OuterContext::push(self : OuterContext, op : OuterOp) -> OuterContext {
  let gate = match (self.gate, op) {
    (GateState::Held, _) | (_, OuterOp::Held) => GateState::Held
    (_, ClosedGate) => Closed
    (gate, _) => gate
  }
  {
    ops: Wrap(op, self.ops),
    has_time_transform: self.has_time_transform || !(op is (ClosedGate | Held)),
    gate,
  }
}

///|
/// Visit every distinct sample that can sound in `self`, evaluated through
/// candidate-set periodic upper-bound analysis in deterministic onset order.
#internal(score_compilation)
pub fn PatternExpr::each_heard_sample(
  self : PatternExpr,
  visit : (@sound.Sound) -> Unit raise?,
) -> Unit raise? {
  self.each_heard_sample_impl(expr_pos=None, voice_pos=None, (sound, _pos) => {
    visit(sound)
  })
}

///|
/// Visit every sample that can sound in `self` paired with the source offset of
/// each audible candidate occurrence (invoking `visit` on first occurrence and
/// again only when a strictly earlier audible source offset is discovered).
#internal(score_compilation)
pub fn PatternExpr::each_heard_sample_at(
  self : PatternExpr,
  expr_pos~ : (PatternExpr) -> Int32,
  voice_pos~ : (PatternExpr) -> ArrayView[Int32],
  visit : (@sound.Sound, Int32) -> Unit raise?,
) -> Unit raise? {
  self.each_heard_sample_impl(
    expr_pos=Some(expr_pos),
    voice_pos=Some(voice_pos),
    visit,
  )
}

///|
fn PatternExpr::each_heard_sample_impl(
  self : PatternExpr,
  expr_pos~ : ((PatternExpr) -> Int32)?,
  voice_pos~ : ((PatternExpr) -> ArrayView[Int32])?,
  visit : (@sound.Sound, Int32) -> Unit raise?,
) -> Unit raise? {
  let seen_heard : Set[(PatternExpr, OuterOps)] = Set([])
  let seen_reachable : Set[(PatternExpr, Bool)] = Set([])
  let hold_memo : Map[PatternExpr, Bool] = Map([])
  let best_pos : Map[Int32, Int32] = Map([])

  fn add(sound : @sound.Sound, pos : Int32) -> Unit raise? {
    guard sound.kind is Sample else { return }
    match best_pos.get(sound.slot) {
      Some(prev) if expr_pos is None || prev <= pos => ()
      _ => {
        best_pos[sound.slot] = pos
        visit(sound, pos)
      }
    }
  }

  fn get_expr_pos(expr : PatternExpr) -> Int32 {
    match expr_pos {
      Some(f) => f(expr)
      None => 0
    }
  }

  fn get_voice_pos(expr : PatternExpr) -> ArrayView[Int32] {
    match voice_pos {
      Some(f) => f(expr)
      None => []
    }
  }

  fn may_set_hold(expr : PatternExpr) -> Bool {
    hold_memo.get_or_init(expr, () => {
      match expr.kind {
        Play(_) | Chord(_, _) => false
        Combine(structure) => structure.any_child(may_set_hold)
        Reference(_, child, ..) | Slice(child, _, _) | Instruments(child, _) =>
          may_set_hold(child)
        Jux(base, changed) => may_set_hold(base) || may_set_hold(changed)
        SetControl(child, control, _) | ModulateControl(child, _, control) =>
          control is Common(Hold) || may_set_hold(child)
      }
    })
  }

  fn collect_reachable(expr : PatternExpr, outer_held : Bool) -> Unit raise? {
    guard seen_reachable.insert_and_check((expr, outer_held)) else { return }
    match expr.kind {
      Play(note) => add(note.sound, get_expr_pos(expr))
      Chord(sound, _) => add(sound, get_expr_pos(expr))
      Combine(structure) =>
        structure.each_child(child => collect_reachable(child, outer_held))
      Reference(_, child, ..) | Slice(child, _, _) =>
        collect_reachable(child, outer_held)
      SetControl(child, control, value) =>
        match control {
          Common(Hold) => collect_reachable(child, true)
          Common(GateRatio) if value == 0.0 &&
            !outer_held &&
            !may_set_hold(child) => ()
          _ => collect_reachable(child, outer_held)
        }
      ModulateControl(child, _, control) =>
        collect_reachable(child, outer_held || control is Common(Hold))
      Jux(base, changed) => {
        collect_reachable(base, outer_held)
        collect_reachable(changed, outer_held)
      }
      Instruments(base, voices) => {
        collect_reachable(base, outer_held)
        collect_tree_samples(voices, get_voice_pos(expr), Ref(0), add)
      }
    }
  }

  fn collect_heard(expr : PatternExpr, outer : OuterContext) -> Unit raise? {
    guard seen_heard.insert_and_check((expr, outer.ops)) else { return }
    if outer.gate is Closed && !may_set_hold(expr) {
      return
    }
    let ctx : EvalContext[CandidateEvent] = EvalContext(expr_pos?, voice_pos?)
    let events = try {
      let doc = outer.ops.apply(ctx, ctx.eval_score(expr).doc)
      doc.repeating_controlled_onsets(within=cost => {
        cost.work <= ONSET_WORK_LIMIT &&
        cost.events <= ONSET_WORK_LIMIT &&
        cost.depth <= 64
      })
    } catch {
      _ => None
    }
    match events {
      Some(events) =>
        for event in events {
          if event.is_heard() {
            for candidate in event.sounds {
              add(candidate.sound, candidate.pos)
            }
          }
        }
      None =>
        match expr.kind {
          Combine(Degrade(child, p, _)) if p.value() < 1.0 =>
            collect_heard(child, outer)
          Combine(Silence | Degrade(_, _, _)) => ()
          Combine(Stack(children)) =>
            for child in children {
              collect_heard(child, outer)
            }
          Combine(Sequence(children)) if !outer.has_time_transform =>
            for child in children {
              collect_heard(child, outer)
            }
          Combine(Weighted(slots)) if !outer.has_time_transform =>
            for child in slots.members() {
              collect_heard(child, outer)
            }
          Combine(Every(base, changed, cycles)) if !outer.has_time_transform => {
            if cycles.count() != 1 {
              collect_heard(base, outer)
            }
            collect_heard(changed, outer)
          }
          Combine(Reverse(child)) => collect_heard(child, outer.push(Reverse))
          Combine(Fast(child, scale)) =>
            collect_heard(child, outer.push(Fast(scale)))
          Combine(Slow(child, scale)) =>
            collect_heard(child, outer.push(Slow(scale)))
          Combine(Iter(child, cycles)) =>
            collect_heard(child, outer.push(Iter(cycles)))
          Combine(LoopCycle(child, span)) =>
            collect_heard(child, outer.push(LoopCycle(span)))
          Combine(Scramble(child, _)) if !outer.has_time_transform =>
            collect_heard(child, outer)
          Combine(Ply(child, count)) =>
            collect_heard(child, outer.push(Ply(count)))
          Combine(Euclid(child, rhythm)) =>
            collect_heard(child, outer.push(Euclid(rhythm)))
          Reference(_, child, ..) => collect_heard(child, outer)
          Jux(base, changed) if !outer.has_time_transform => {
            collect_heard(base, outer)
            collect_heard(changed, outer)
          }
          SetControl(child, control, value) => {
            let next_outer = match control {
              Common(Hold) => outer.push(Held)
              Common(GateRatio) if value == 0.0 => outer.push(ClosedGate)
              _ => outer
            }
            collect_heard(child, next_outer)
          }
          ModulateControl(child, _, control) if !(control
            is Common(GateRatio | Hold)) => collect_heard(child, outer)
          _ => collect_reachable(expr, outer.gate is Held)
        }
    }
  }

  collect_heard(self, OuterContext::empty())
}
