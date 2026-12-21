///|
/// Voice payload evaluated for `PatternExprKind::Instruments`.
priv enum EvalVoice {
  Instrument(@sound.Instrument)
  Sample(@sound.Sample)
}

///|
fn EvalVoice::name(self : EvalVoice) -> String {
  match self {
    Instrument(instrument) => instrument.name()
    Sample(sample) => sample.name()
  }
}

///|
fn apply_voice_to_sound(
  sound : @sound.Sound,
  voice : EvalVoice,
) -> @sound.Sound {
  match (sound, voice) {
    (Hit(_), _) => sound
    (Note(_, pitch~) | Play(_, pitch~), Instrument(instrument)) =>
      Note(instrument, pitch~)
    (Note(_, pitch~) | Play(_, pitch~), Sample(sample)) => Play(sample, pitch~)
  }
}

///|
fn assign_voice(event : ScoreEvent, voice : EvalVoice) -> ScoreEvent {
  { ..event, sound: apply_voice_to_sound(event.sound, voice), }
}

///|
/// Abstract payload for `AudibleUpperBound` evaluation.
/// Tracks the set of candidate sounds an event can produce and whether it can
/// remain audible (either via an open gate or a hold duration).
priv struct CandidateEvent {
  sounds : Array[@sound.Sound]
  can_be_open : Bool
  can_have_hold : Bool
}

///|
fn CandidateEvent::CandidateEvent(sound : @sound.Sound) -> CandidateEvent {
  { sounds: [sound], can_be_open: true, can_have_hold: false, }
}

///|
fn CandidateEvent::is_heard(self : CandidateEvent) -> Bool {
  self.can_have_hold || self.can_be_open
}

///|
impl @pattern.WithControls for CandidateEvent with fn controls(_self) {
  @pattern.ControlMap::empty()
}

///|
impl @pattern.WithControls for CandidateEvent with fn with_controls(
  self,
  controls,
) {
  let can_have_hold = self.can_have_hold || controls.get(Hold) is Some(_)
  let can_be_open = match controls.get(GateRatio) {
    Some(value) => value != 0.0
    None => self.can_be_open
  }
  { ..self, can_be_open, can_have_hold, }
}

///|
/// Abstract update in `AudibleUpperBound` mode:
/// - `Replace(v)`: deterministic update that overwrites prior state.
/// - `Overlay(v)`: probabilistic update (inside a `0 < p < 1` `Degrade`) that
///   joins with prior state because the update may drop out at runtime.
priv enum UpperChange[T] {
  Replace(T)
  Overlay(T)
}

///|
fn push_unique_sound(
  sounds : Array[@sound.Sound],
  sound : @sound.Sound,
) -> Unit {
  if !sounds.contains(sound) {
    sounds.push(sound)
  }
}

///|
fn apply_voice_change(
  event : CandidateEvent,
  change : UpperChange[EvalVoice],
) -> CandidateEvent {
  match change {
    Replace(voice) => {
      let next : Array[@sound.Sound] = []
      for sound in event.sounds {
        push_unique_sound(next, apply_voice_to_sound(sound, voice))
      }
      { ..event, sounds: next, }
    }
    Overlay(voice) => {
      let next = event.sounds.copy()
      for sound in event.sounds {
        push_unique_sound(next, apply_voice_to_sound(sound, voice))
      }
      { ..event, sounds: next, }
    }
  }
}

///|
fn apply_gate_change(
  event : CandidateEvent,
  change : UpperChange[Bool],
) -> CandidateEvent {
  match change {
    Replace(open) => { ..event, can_be_open: open, }
    Overlay(open) => { ..event, can_be_open: event.can_be_open || open, }
  }
}

///|
fn apply_hold_change(event : CandidateEvent, _unit : Unit) -> CandidateEvent {
  { ..event, can_have_hold: true, }
}

///|
fn scaled_signal(
  shape : SignalShape,
  low : Double,
  high : Double,
) -> (@pattern.SignalTime) -> Double {
  let span = high - low
  time => low + span * shape.value_at(time)
}

///|
fn signal_signature(
  shape : SignalShape,
  low : Double,
  high : Double,
  rate : @pattern.TimeScale,
) -> String {
  let factor = rate.factor()
  "\{shape.name()}:\{low}:\{high}:\{factor.num}:\{factor.den}"
}

///|
fn degrade_salt(step : Int32?) -> String {
  match step {
    None => ""
    Some(step) => ":step:\{step}"
  }
}

///|
/// Evaluated `PatternDoc` paired directly with its content seed so `Degrade`
/// needs no side-channel map keyed by node ID string.
#valtype
priv struct Evaluated[A] {
  doc : @pattern.PatternDoc[A]
  seed : @identity.ContentSeed
}

///|
fn[A] Evaluated::Evaluated(
  doc : @pattern.PatternDoc[A],
  seed : @identity.ContentSeed,
) -> Evaluated[A] {
  { doc, seed, }
}

///|
/// Per-evaluation state for lowering a `PatternExpr` DAG to `@pattern.PatternDoc`.
priv struct EvalContext[A] {
  mut next_id : Int32
  exact : Bool
  reference_counts : Map[String, Int32]
  score_memo : Map[PatternExpr, Evaluated[A]]
}

///|
fn[A] EvalContext::EvalContext(exact~ : Bool) -> EvalContext[A] {
  { next_id: 0, exact, reference_counts: Map([]), score_memo: Map([]), }
}

///|
fn[A] EvalContext::claim_reference_id(
  self : EvalContext[A],
  site : @identity.PatternNodeId,
) -> @identity.PatternNodeId {
  let key = site.value()
  let index = self.reference_counts.get(key).unwrap_or(0)
  self.reference_counts[key] = index + 1
  if index == 0 {
    site
  } else {
    site.copy(index)
  }
}

///|
fn[A] EvalContext::fresh_id(self : EvalContext[A]) -> @identity.PatternNodeId {
  let serial = self.next_id
  self.next_id = serial + 1
  @identity.PatternNodeId::generated(serial)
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
fn[A, B] EvalContext::silence_doc(self : EvalContext[A]) -> Evaluated[B] {
  let id = self.fresh_id()
  Evaluated::Evaluated(
    @pattern.PatternDoc::silence(id~),
    @identity.ContentSeed::from_text("silence"),
  )
}

///|
fn[A : ScoreValue] EvalContext::sound_doc(
  self : EvalContext[A],
  sound : @sound.Sound,
) -> Evaluated[A] {
  let id = self.fresh_id()
  let content = sound.content()
  Evaluated::Evaluated(
    @pattern.PatternDoc::atom(id~, value=A::from_sound(sound), content~),
    @identity.ContentSeed::from_text(content),
  )
}

///|
fn[A, B] EvalContext::sequence_doc(
  self : EvalContext[A],
  items : Array[Evaluated[B]],
) -> Evaluated[B] raise @pattern.PatternDocError {
  let id = self.fresh_id()
  let seed = compose_seed("seq", items)
  Evaluated::Evaluated(
    @pattern.PatternDoc::sequence(id~, docs=items.map(item => item.doc)),
    seed,
  )
}

///|
fn[A, B] EvalContext::stack_doc(
  self : EvalContext[A],
  items : Array[Evaluated[B]],
) -> Evaluated[B] raise @pattern.PatternDocError {
  match items {
    [only] => only
    _ => {
      let id = self.fresh_id()
      let seed = compose_seed("stack", items)
      Evaluated::Evaluated(
        @pattern.PatternDoc::stack(id~, docs=items.map(item => item.doc)),
        seed,
      )
    }
  }
}

///|
fn[A, B] EvalContext::weighted_doc(
  self : EvalContext[A],
  slots : @pattern.WeightedSlots[Evaluated[B]],
) -> Evaluated[B] raise @pattern.PatternDocError {
  let id = self.fresh_id()
  let params = slots.weights().map(w => "\{w}").join(":")
  let seed = compose_seed("weighted_seq", slots.members(), params~)
  let docs = slots.map(item => item.doc)
  Evaluated::Evaluated(
    @pattern.PatternDoc::sequence_weighted(id~, slots=docs),
    seed,
  )
}

///|
fn[A, B] EvalContext::reverse_doc(
  self : EvalContext[A],
  item : Evaluated[B],
) -> Evaluated[B] raise @pattern.PatternDocError {
  let id = self.fresh_id()
  let seed = compose_seed("rev", [item])
  Evaluated::Evaluated(item.doc.rev(id~), seed)
}

///|
fn[A, B] EvalContext::fast_doc(
  self : EvalContext[A],
  item : Evaluated[B],
  scale : @pattern.TimeScale,
) -> Evaluated[B] raise @pattern.PatternDocError {
  let factor = scale.factor()
  let id = self.fresh_id()
  let seed = compose_seed("fast", [item], params="\{factor.num}:\{factor.den}")
  Evaluated::Evaluated(item.doc.fast(id~, factor=scale), seed)
}

///|
fn[A, B] EvalContext::slow_doc(
  self : EvalContext[A],
  item : Evaluated[B],
  scale : @pattern.TimeScale,
) -> Evaluated[B] raise @pattern.PatternDocError {
  let factor = scale.factor()
  let id = self.fresh_id()
  let seed = compose_seed("slow", [item], params="\{factor.num}:\{factor.den}")
  Evaluated::Evaluated(item.doc.slow(id~, factor=scale), seed)
}

///|
fn[A, B] EvalContext::iter_doc(
  self : EvalContext[A],
  item : Evaluated[B],
  cycles : @time.CycleCount,
) -> Evaluated[B] raise @pattern.PatternDocError {
  let id = self.fresh_id()
  let seed = compose_seed("iter", [item], params="\{cycles.count()}")
  Evaluated::Evaluated(item.doc.iter(id~, cycles~), seed)
}

///|
fn[A, B] EvalContext::ply_doc(
  self : EvalContext[A],
  item : Evaluated[B],
  count : @pattern.PlyCount,
) -> Evaluated[B] raise @pattern.PatternDocError {
  let id = self.fresh_id()
  let seed = compose_seed("ply", [item], params="\{count.value()}")
  Evaluated::Evaluated(item.doc.ply(id~, count~), seed)
}

///|
fn[A, B] EvalContext::euclid_doc(
  self : EvalContext[A],
  item : Evaluated[B],
  rhythm : @rhythm.Rhythm,
) -> Evaluated[B] raise @pattern.PatternDocError {
  let id = self.fresh_id()
  let seed = compose_seed("euclid", [item], params="\{rhythm}")
  Evaluated::Evaluated(item.doc.euclid(id~, rhythm~), seed)
}

///|
fn[A, B] EvalContext::degrade_doc(
  self : EvalContext[A],
  item : Evaluated[B],
  probability : @pattern.Probability,
  step : Int32?,
) -> Evaluated[B] raise @pattern.PatternDocError {
  let salt = degrade_salt(step)
  let rng_seed = item.seed
    .then(@identity.ContentSeed::from_text(salt))
    .rng_seed()
  let id = self.fresh_id()
  let seed = compose_seed(
    "degrade",
    [item],
    params="\{probability.value()}\{salt}",
  )
  Evaluated::Evaluated(
    item.doc.degrade_by(id~, p=probability, seed=rng_seed),
    seed,
  )
}

///|
fn[A, B] EvalContext::every_doc(
  self : EvalContext[A],
  base : Evaluated[B],
  changed : Evaluated[B],
  cycles : @time.CycleCount,
) -> Evaluated[B] raise @pattern.PatternDocError {
  let id = self.fresh_id()
  let seed = compose_seed("every", [base, changed], params="\{cycles.count()}")
  Evaluated::Evaluated(
    base.doc.every(id~, n=cycles, transformed=changed.doc),
    seed,
  )
}

///|
fn[A, B] EvalContext::eval_degrade(
  self : EvalContext[A],
  item : Evaluated[B],
  probability : @pattern.Probability,
  step : Int32?,
) -> Evaluated[B] raise @pattern.PatternDocError {
  if self.exact {
    self.degrade_doc(item, probability, step)
  } else if probability.value() >= 1.0 {
    self.silence_doc()
  } else {
    item
  }
}

///|
fn[A, N, B] EvalContext::eval_structure(
  self : EvalContext[A],
  structure : PatternStructure[N],
  eval_child : (N) -> Evaluated[B] raise @pattern.PatternDocError,
) -> Evaluated[B] raise @pattern.PatternDocError {
  match structure {
    Silence => self.silence_doc()
    Sequence(children) =>
      self.sequence_doc(
        Array::makei(children.length(), i => eval_child(children[i])),
      )
    Stack(children) =>
      self.stack_doc(
        Array::makei(children.length(), i => eval_child(children[i])),
      )
    Weighted(slots) => self.weighted_doc(slots.map(eval_child))
    Reverse(child) => self.reverse_doc(eval_child(child))
    Fast(child, scale) => self.fast_doc(eval_child(child), scale)
    Slow(child, scale) => self.slow_doc(eval_child(child), scale)
    Iter(child, cycles) => self.iter_doc(eval_child(child), cycles)
    Ply(child, count) => self.ply_doc(eval_child(child), count)
    Euclid(child, rhythm) => self.euclid_doc(eval_child(child), rhythm)
    Degrade(child, p, step) => self.eval_degrade(eval_child(child), p, step)
    Every(base, changed, cycles) =>
      self.every_doc(eval_child(base), eval_child(changed), cycles)
  }
}

///|
fn[A, L, B] EvalContext::eval_tree(
  self : EvalContext[A],
  tree : PatternTree[L],
  eval_leaf : (L) -> Evaluated[B] raise @pattern.PatternDocError,
) -> Evaluated[B] raise @pattern.PatternDocError {
  match tree {
    Leaf(leaf) => eval_leaf(leaf)
    Combine(structure) =>
      self.eval_structure(structure, child => self.eval_tree(child, eval_leaf))
  }
}

///|
fn[A, L, B] EvalContext::eval_upper_tree(
  self : EvalContext[A],
  tree : PatternTree[L],
  uncertain : Bool,
  eval_leaf : (L, Bool) -> Evaluated[B] raise @pattern.PatternDocError,
) -> Evaluated[B] raise @pattern.PatternDocError {
  match tree {
    Leaf(leaf) => eval_leaf(leaf, uncertain)
    Combine(Degrade(child, p, _)) =>
      if p.value() >= 1.0 {
        self.silence_doc()
      } else {
        self.eval_upper_tree(child, uncertain || p.value() > 0.0, eval_leaf)
      }
    Combine(structure) =>
      self.eval_structure(structure, child => {
        self.eval_upper_tree(child, uncertain, eval_leaf)
      })
  }
}

///|
fn EvalContext::eval_voice(
  self : EvalContext[ScoreEvent],
  tree : PatternTree[VoiceLeaf],
) -> Evaluated[EvalVoice] raise @pattern.PatternDocError {
  self.eval_tree(tree, leaf => {
    let voice : EvalVoice = match leaf {
      Instrument(instrument) => Instrument(instrument)
      Sample(sample) => Sample(sample)
    }
    let id = self.fresh_id()
    let content = "instrument:\{voice.name()}"
    Evaluated::Evaluated(
      @pattern.PatternDoc::atom(id~, value=voice, content~),
      @identity.ContentSeed::from_text(content),
    )
  })
}

///|
fn EvalContext::eval_upper_voice(
  self : EvalContext[CandidateEvent],
  tree : PatternTree[VoiceLeaf],
) -> Evaluated[UpperChange[EvalVoice]] raise @pattern.PatternDocError {
  self.eval_upper_tree(tree, false, (leaf, uncertain) => {
    let voice : EvalVoice = match leaf {
      Instrument(instrument) => Instrument(instrument)
      Sample(sample) => Sample(sample)
    }
    let change : UpperChange[EvalVoice] = if uncertain {
      Overlay(voice)
    } else {
      Replace(voice)
    }
    let id = self.fresh_id()
    let content = "instrument:\{voice.name()}"
    Evaluated::Evaluated(
      @pattern.PatternDoc::atom(id~, value=change, content~),
      @identity.ContentSeed::from_text(content),
    )
  })
}

///|
fn EvalContext::eval_upper_gate(
  self : EvalContext[CandidateEvent],
  tree : PatternTree[ControlInput],
) -> Evaluated[UpperChange[Bool]] raise @pattern.PatternDocError {
  self.eval_upper_tree(tree, false, (leaf, uncertain) => {
    let is_open = match leaf {
      Value(value) => value != 0.0
      Signal(_, low~, high~, ..) => low != 0.0 || high != 0.0
    }
    let change : UpperChange[Bool] = if uncertain {
      Overlay(is_open)
    } else {
      Replace(is_open)
    }
    let id = self.fresh_id()
    let content = if is_open { "gate:open" } else { "gate:closed" }
    Evaluated::Evaluated(
      @pattern.PatternDoc::atom(id~, value=change, content~),
      @identity.ContentSeed::from_text(content),
    )
  })
}

///|
fn EvalContext::eval_upper_hold(
  self : EvalContext[CandidateEvent],
  tree : PatternTree[ControlInput],
) -> Evaluated[Unit] raise @pattern.PatternDocError {
  self.eval_upper_tree(tree, false, (_leaf, _uncertain) => {
    let id = self.fresh_id()
    Evaluated::Evaluated(
      @pattern.PatternDoc::atom(id~, value=(), content="hold"),
      @identity.ContentSeed::from_text("hold"),
    )
  })
}

///|
fn[A] EvalContext::eval_slice(
  self : EvalContext[A],
  tree : PatternTree[Int32],
  count : Int32,
) -> Evaluated[@pattern.ControlMap] raise @pattern.PatternDocError {
  self.eval_tree(tree, index => {
    let begin = index.to_double() / count.to_double()
    let end_ = if index + 1 == count {
      1.0
    } else {
      (index + 1).to_double() / count.to_double()
    }
    let id = self.fresh_id()
    let content = "slice:\{count}:\{index}"
    let controls = @pattern.ControlMap::single(Begin, begin).set(End, end_)
    Evaluated::Evaluated(
      @pattern.PatternDoc::atom(id~, value=controls, content~),
      @identity.ContentSeed::from_text(content),
    )
  })
}

///|
fn EvalContext::eval_control(
  self : EvalContext[ScoreEvent],
  tree : PatternTree[ControlInput],
  key : @control.Control,
) -> Evaluated[@pattern.ControlMap] raise @pattern.PatternDocError {
  self.eval_tree(tree, leaf => {
    match leaf {
      Value(value) => {
        let id = self.fresh_id()
        Evaluated::Evaluated(
          @pattern.PatternDoc::control_atom(id~, key~, value~),
          @identity.ContentSeed::from_text("control:\{key}:\{value}"),
        )
      }
      Signal(shape, low~, high~, rate~) => {
        let signature = signal_signature(shape, low, high, rate)
        let id = self.fresh_id()
        let shaped_doc = match shape {
          Ramp =>
            @pattern.PatternDoc::once(
              id~,
              key~,
              f=scaled_signal(shape, low, high),
              signature~,
            )
          _ =>
            @pattern.PatternDoc::continuous(
              id~,
              key~,
              f=scaled_signal(shape, low, high),
              signature~,
              period=Some(@pattern.Period::one()),
            )
        }
        let shaped = Evaluated::Evaluated(
          shaped_doc,
          @identity.ContentSeed::from_text("signal:\{key}:\{signature}"),
        )
        if rate == @pattern.TimeScale::unit() {
          shaped
        } else {
          self.fast_doc(shaped, rate)
        }
      }
    }
  })
}

///|
/// Evaluation algebra separating exact playback (`ScoreEvent`) from sound
/// periodic audibility upper-bound analysis (`CandidateEvent`).
priv trait ScoreValue: @pattern.WithControls {
  fn from_sound(@sound.Sound) -> Self
  fn eval_instruments(
    EvalContext[Self],
    Evaluated[Self],
    PatternTree[VoiceLeaf],
  ) -> Evaluated[Self] raise @pattern.PatternDocError
  fn eval_set_control(
    EvalContext[Self],
    Evaluated[Self],
    @pattern.ControlSetting,
  ) -> Evaluated[Self] raise @pattern.PatternDocError
  fn eval_modulate_control(
    EvalContext[Self],
    Evaluated[Self],
    PatternTree[ControlInput],
    @control.Control,
  ) -> Evaluated[Self] raise @pattern.PatternDocError
}

///|
impl ScoreValue for ScoreEvent with fn from_sound(sound) {
  ScoreEvent(sound)
}

///|
impl ScoreValue for ScoreEvent with fn eval_instruments(ctx, left, voices) {
  let right = ctx.eval_voice(voices)
  let id = ctx.fresh_id()
  let seed = @identity.ContentSeed::compose(
    "instruments",
    [left.seed, right.seed],
    s => s,
  )
  Evaluated::Evaluated(
    @pattern.PatternDoc::merge_values(
      id~,
      left=left.doc,
      right=right.doc,
      apply=assign_voice,
    ),
    seed,
  )
}

///|
impl ScoreValue for ScoreEvent with fn eval_set_control(ctx, left, setting) {
  let key = setting.key()
  let value = setting.value()
  let control_id = ctx.fresh_id()
  let right = @pattern.PatternDoc::control_atom(id=control_id, key~, value~)
  let id = ctx.fresh_id()
  let seed = compose_seed("merge_control", [left], params="\{key}:\{value}")
  Evaluated::Evaluated(
    @pattern.PatternDoc::merge_control(id~, left=left.doc, right~),
    seed,
  )
}

///|
impl ScoreValue for ScoreEvent with fn eval_modulate_control(
  ctx,
  left,
  values,
  key,
) {
  let right = ctx.eval_control(values, key)
  let id = ctx.fresh_id()
  let seed = @identity.ContentSeed::compose(
    "merge_control",
    [left.seed, right.seed],
    s => s,
    params=key.name(),
  )
  Evaluated::Evaluated(
    @pattern.PatternDoc::merge_control(id~, left=left.doc, right=right.doc),
    seed,
  )
}

///|
impl ScoreValue for CandidateEvent with fn from_sound(sound) {
  CandidateEvent(sound)
}

///|
impl ScoreValue for CandidateEvent with fn eval_instruments(ctx, left, voices) {
  let right = ctx.eval_upper_voice(voices)
  let id = ctx.fresh_id()
  let seed = @identity.ContentSeed::compose(
    "instruments",
    [left.seed, right.seed],
    s => s,
  )
  Evaluated::Evaluated(
    @pattern.PatternDoc::merge_values(
      id~,
      left=left.doc,
      right=right.doc,
      apply=apply_voice_change,
    ),
    seed,
  )
}

///|
impl ScoreValue for CandidateEvent with fn eval_set_control(ctx, left, setting) {
  match setting.key() {
    GateRatio => {
      let open = setting.value() != 0.0
      let right = @pattern.PatternDoc::atom(
        id=ctx.fresh_id(),
        value=UpperChange::Replace(open),
        content=if open { "gate:open" } else { "gate:closed" },
      )
      let id = ctx.fresh_id()
      let seed = compose_seed(
        "merge_control",
        [left],
        params="\{setting.key()}:\{setting.value()}",
      )
      Evaluated::Evaluated(
        @pattern.PatternDoc::merge_values(
          id~,
          left=left.doc,
          right~,
          apply=apply_gate_change,
        ),
        seed,
      )
    }
    Hold => {
      let right = @pattern.PatternDoc::atom(
        id=ctx.fresh_id(),
        value=(),
        content="hold",
      )
      let id = ctx.fresh_id()
      let seed = compose_seed(
        "merge_control",
        [left],
        params="\{setting.key()}:\{setting.value()}",
      )
      Evaluated::Evaluated(
        @pattern.PatternDoc::merge_values(
          id~,
          left=left.doc,
          right~,
          apply=apply_hold_change,
        ),
        seed,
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
  key,
) {
  match key {
    GateRatio => {
      let right = ctx.eval_upper_gate(values)
      let id = ctx.fresh_id()
      let seed = @identity.ContentSeed::compose(
        "merge_control",
        [left.seed, right.seed],
        s => s,
        params=key.name(),
      )
      Evaluated::Evaluated(
        @pattern.PatternDoc::merge_values(
          id~,
          left=left.doc,
          right=right.doc,
          apply=apply_gate_change,
        ),
        seed,
      )
    }
    Hold => {
      let right = ctx.eval_upper_hold(values)
      let id = ctx.fresh_id()
      let seed = @identity.ContentSeed::compose(
        "merge_control",
        [left.seed, right.seed],
        s => s,
        params=key.name(),
      )
      Evaluated::Evaluated(
        @pattern.PatternDoc::merge_values(
          id~,
          left=left.doc,
          right=right.doc,
          apply=apply_hold_change,
        ),
        seed,
      )
    }
    _ => left
  }
}

///|
fn[A : ScoreValue] EvalContext::eval_score(
  self : EvalContext[A],
  expr : PatternExpr,
) -> Evaluated[A] raise @pattern.PatternDocError {
  if self.score_memo.get(expr) is Some(cached) {
    return cached
  }
  let result = match expr.kind {
    Combine(structure) =>
      self.eval_structure(structure, child => self.eval_score(child))
    Reference(site, target) => {
      let inner = self.eval_score(target)
      let id = self.claim_reference_id(site)
      Evaluated::Evaluated(
        @pattern.PatternDoc::reference(id~, definition=inner.doc),
        inner.seed,
      )
    }
    Hit(drum) => self.sound_doc(Hit(drum))
    Sample(sample) =>
      self.sound_doc(Play(sample, pitch=sample.root_pitch().midi()))
    Note(pitch) => self.sound_doc(Note(@sound.Instrument::default(), pitch~))
    Chord(notes) => {
      let id = self.fresh_id()
      let content = "chord:\{notes.map(n => n.to_string()).join(":")}"
      let note_docs : Array[@pattern.PatternDoc[A]] = []
      for midi in notes {
        note_docs.push(
          self.sound_doc(
            Note(@sound.Instrument::default(), pitch=midi.to_double()),
          ).doc,
        )
      }
      Evaluated::Evaluated(
        @pattern.PatternDoc::stack(id~, docs=note_docs),
        @identity.ContentSeed::from_text(content),
      )
    }
    Jux(base, changed) => {
      let left = self.eval_score(base)
      let right = self.eval_score(changed)
      let id = self.fresh_id()
      let seed = compose_seed("jux", [left, right])
      Evaluated::Evaluated(left.doc.jux(id~, transformed=right.doc), seed)
    }
    Instruments(base, voices) =>
      A::eval_instruments(self, self.eval_score(base), voices)
    Slice(base, indices, count) => {
      let left = self.eval_score(base)
      let right = self.eval_slice(indices, count)
      let id = self.fresh_id()
      let seed = @identity.ContentSeed::compose(
        "slice",
        [left.seed, right.seed],
        s => s,
        params="\{count}",
      )
      Evaluated::Evaluated(
        @pattern.PatternDoc::merge_control_right(
          id~,
          left=left.doc,
          right=right.doc,
        ),
        seed,
      )
    }
    SetControl(child, setting) =>
      A::eval_set_control(self, self.eval_score(child), setting)
    ModulateControl(base, values, key) =>
      A::eval_modulate_control(self, self.eval_score(base), values, key)
  }
  self.score_memo.set(expr, result)
  result
}

///|
/// Evaluate this unified `PatternExpr` directly into a `PatternSnapshot`
/// through `@pattern.PatternDoc`.
#internal(score_compilation)
pub fn PatternExpr::to_snapshot(
  self : PatternExpr,
) -> @pattern.PatternSnapshot[ScoreEvent, Unit] raise @pattern.PatternDocError {
  let ctx : EvalContext[ScoreEvent] = EvalContext(exact=true)
  ctx.eval_score(self).doc.lower()
}

///|
const ONSET_WORK_LIMIT : Double = 4096.0

///|
fn collect_voice_tree_samples(
  tree : PatternTree[VoiceLeaf],
  seen_samples : Set[Int32],
  visit : (@sound.Sample) -> Unit,
) -> Unit {
  match tree {
    Leaf(Instrument(_)) => ()
    Leaf(Sample(sample)) =>
      if seen_samples.insert_and_check(sample.number()) {
        visit(sample)
      }
    Combine(structure) =>
      structure.each_child(child => {
        collect_voice_tree_samples(child, seen_samples, visit)
      })
  }
}

///|
/// Conservative leaf sweep used only when `repeating_controlled_onsets` exceeds
/// `ONSET_WORK_LIMIT` or overflows rational time on an indivisible expression.
fn collect_reachable_samples(
  expr : PatternExpr,
  seen_exprs : Set[PatternExpr],
  seen_samples : Set[Int32],
  visit : (@sound.Sample) -> Unit,
) -> Unit {
  if !seen_exprs.insert_and_check(expr) {
    return
  }
  match expr.kind {
    Hit(_) | Note(_) | Chord(_) => ()
    Sample(sample) =>
      if seen_samples.insert_and_check(sample.number()) {
        visit(sample)
      }
    Combine(structure) =>
      structure.each_child(child => {
        collect_reachable_samples(child, seen_exprs, seen_samples, visit)
      })
    Reference(_, child)
    | Slice(child, _, _)
    | SetControl(child, _)
    | ModulateControl(child, _, _) =>
      collect_reachable_samples(child, seen_exprs, seen_samples, visit)
    Jux(base, changed) => {
      collect_reachable_samples(base, seen_exprs, seen_samples, visit)
      collect_reachable_samples(changed, seen_exprs, seen_samples, visit)
    }
    Instruments(base, voices) => {
      collect_reachable_samples(base, seen_exprs, seen_samples, visit)
      collect_voice_tree_samples(voices, seen_samples, visit)
    }
  }
}

///|
fn collect_heard_samples(
  expr : PatternExpr,
  seen_exprs : Set[PatternExpr],
  seen_samples : Set[Int32],
  visit : (@sound.Sample) -> Unit,
) -> Unit {
  if !seen_exprs.insert_and_check(expr) {
    return
  }
  let ctx : EvalContext[CandidateEvent] = EvalContext(exact=false)
  let events = try {
    let doc = ctx.eval_score(expr).doc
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
          for sound in event.sounds {
            if sound is Play(sample, ..) &&
              seen_samples.insert_and_check(sample.number()) {
              visit(sample)
            }
          }
        }
      }
    None =>
      match expr.kind {
        Combine(Silence) => ()
        Combine(Stack(children)) | Combine(Sequence(children)) =>
          for child in children {
            collect_heard_samples(child, seen_exprs, seen_samples, visit)
          }
        Combine(Weighted(slots)) =>
          for child in slots.members() {
            collect_heard_samples(child, seen_exprs, seen_samples, visit)
          }
        Combine(Every(base, changed, cycles)) => {
          if cycles.count() != 1 {
            collect_heard_samples(base, seen_exprs, seen_samples, visit)
          }
          collect_heard_samples(changed, seen_exprs, seen_samples, visit)
        }
        Combine(Degrade(child, p, _)) =>
          if p.value() < 1.0 {
            collect_heard_samples(child, seen_exprs, seen_samples, visit)
          }
        Combine(
          Reverse(child)
          | Fast(child, _)
          | Slow(child, _)
          | Iter(child, _)
          | Ply(child, _)
          | Euclid(child, _),
        )
        | Reference(_, child) =>
          collect_heard_samples(child, seen_exprs, seen_samples, visit)
        Jux(base, changed) => {
          collect_heard_samples(base, seen_exprs, seen_samples, visit)
          collect_heard_samples(changed, seen_exprs, seen_samples, visit)
        }
        _ => collect_reachable_samples(expr, Set([]), seen_samples, visit)
      }
  }
}

///|
/// Visit every distinct sample that can sound in `self`, evaluated through
/// candidate-set periodic upper-bound analysis in deterministic onset order.
#internal(score_compilation)
pub fn PatternExpr::each_heard_sample(
  self : PatternExpr,
  visit : (@sound.Sample) -> Unit,
) -> Unit {
  collect_heard_samples(self, Set([]), Set([]), visit)
}
