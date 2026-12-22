///|
fn VoiceLeaf::name(self : VoiceLeaf) -> String {
  match self {
    Instrument(instrument) => instrument.name()
    Sample(sample) => sample.name()
  }
}

///|
fn apply_voice_to_sound(
  sound : @sound.Sound,
  voice : VoiceLeaf,
) -> @sound.Sound {
  match (sound, voice) {
    (Hit(_), _) => sound
    (Note(_, pitch~) | Play(_, pitch~), Instrument(instrument)) =>
      Note(instrument, pitch~)
    (Note(_, pitch~) | Play(_, pitch~), Sample(sample)) => Play(sample, pitch~)
  }
}

///|
fn assign_voice(event : ScoreEvent, voice : VoiceLeaf) -> ScoreEvent {
  { ..event, sound: apply_voice_to_sound(event.sound, voice), }
}

///|
/// Abstract payload for `AudibleUpperBound` evaluation.
/// Tracks the set of candidate sounds an event can produce while delegating
/// time-dependent control buses (`GateRatio` multiplication and `Hold`
/// presence) directly to `@pattern.PatternDoc::merge_control`.
#valtype
priv struct CandidateEvent {
  sounds : Array[@sound.Sound]
  controls : @pattern.ControlMap
}

///|
fn CandidateEvent::CandidateEvent(sound : @sound.Sound) -> CandidateEvent {
  { sounds: [sound], controls: @pattern.ControlMap::empty(), }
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
/// - `Replace(v)`: deterministic voice override replacing prior candidates.
/// - `Overlay(v)`: probabilistic voice override (inside a `0 < p < 1` `Degrade`)
///   joining with prior candidates because the override may drop out at runtime.
priv enum VoiceChange {
  Replace(VoiceLeaf)
  Overlay(VoiceLeaf)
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
  change : VoiceChange,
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
let unused_seed : @identity.ContentSeed = @identity.ContentSeed::from_text("")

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
  reference_counts : Map[String, Int32]
  score_memo : Map[PatternExpr, Evaluated[A]]
}

///|
fn[A] EvalContext::EvalContext() -> EvalContext[A] {
  { next_id: 0, reference_counts: Map([]), score_memo: Map([]), }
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
  Evaluated::Evaluated(
    @pattern.PatternDoc::silence(id=self.fresh_id()),
    @identity.ContentSeed::from_text("silence"),
  )
}

///|
fn[A : ScoreValue] EvalContext::sound_doc(
  self : EvalContext[A],
  sound : @sound.Sound,
) -> Evaluated[A] {
  let content = sound.content()
  Evaluated::Evaluated(
    @pattern.PatternDoc::atom(
      id=self.fresh_id(),
      value=A::from_sound(sound),
      content~,
    ),
    if A::is_exact() {
      @identity.ContentSeed::from_text(content)
    } else {
      unused_seed
    },
  )
}

///|
fn[A : ScoreValue, B] EvalContext::fast_doc(
  self : EvalContext[A],
  item : Evaluated[B],
  scale : @pattern.TimeScale,
) -> Evaluated[B] raise @pattern.PatternDocError {
  let seed = if A::is_exact() {
    let factor = scale.factor()
    compose_seed("fast", [item], params="\{factor.num}:\{factor.den}")
  } else {
    unused_seed
  }
  Evaluated::Evaluated(item.doc.fast(id=self.fresh_id(), factor=scale), seed)
}

///|
fn[A, B, C] EvalContext::merge_values_doc(
  self : EvalContext[A],
  left : Evaluated[B],
  right : @pattern.PatternDoc[C],
  apply : (B, C) -> B,
  seed : @identity.ContentSeed,
) -> Evaluated[B] raise @pattern.PatternDocError {
  Evaluated::Evaluated(
    @pattern.PatternDoc::merge_values(
      id=self.fresh_id(),
      left=left.doc,
      right~,
      apply~,
    ),
    seed,
  )
}

///|
/// One-level algebra lowering `PatternStructure[Evaluated[B]]` to `Evaluated[B]`.
fn[A : ScoreValue, B] EvalContext::eval_structure(
  self : EvalContext[A],
  structure : PatternStructure[Evaluated[B]],
) -> Evaluated[B] raise @pattern.PatternDocError {
  match structure {
    Silence => self.silence_doc()
    Sequence(items) =>
      Evaluated::Evaluated(
        @pattern.PatternDoc::sequence(
          id=self.fresh_id(),
          docs=items.iter().map(item => item.doc).collect(),
        ),
        if A::is_exact() {
          compose_seed("seq", items.iter().collect())
        } else {
          unused_seed
        },
      )
    Stack([only]) => only
    Stack(items) =>
      Evaluated::Evaluated(
        @pattern.PatternDoc::stack(
          id=self.fresh_id(),
          docs=items.iter().map(item => item.doc).collect(),
        ),
        if A::is_exact() {
          compose_seed("stack", items.iter().collect())
        } else {
          unused_seed
        },
      )
    Weighted(items) => {
      let seed = if A::is_exact() {
        let params = items.weights().map(w => "\{w}").join(":")
        compose_seed("weighted_seq", items.members(), params~)
      } else {
        unused_seed
      }
      Evaluated::Evaluated(
        @pattern.PatternDoc::sequence_weighted(
          id=self.fresh_id(),
          slots=items.map(item => item.doc),
        ),
        seed,
      )
    }
    Reverse(item) =>
      Evaluated::Evaluated(
        item.doc.rev(id=self.fresh_id()),
        if A::is_exact() {
          compose_seed("rev", [item])
        } else {
          unused_seed
        },
      )
    Fast(item, scale) => self.fast_doc(item, scale)
    Slow(item, scale) => {
      let seed = if A::is_exact() {
        let factor = scale.factor()
        compose_seed("slow", [item], params="\{factor.num}:\{factor.den}")
      } else {
        unused_seed
      }
      Evaluated::Evaluated(
        item.doc.slow(id=self.fresh_id(), factor=scale),
        seed,
      )
    }
    Iter(item, cycles) =>
      Evaluated::Evaluated(
        item.doc.iter(id=self.fresh_id(), cycles~),
        if A::is_exact() {
          compose_seed("iter", [item], params="\{cycles.count()}")
        } else {
          unused_seed
        },
      )
    Ply(item, count) =>
      Evaluated::Evaluated(
        item.doc.ply(id=self.fresh_id(), count~),
        if A::is_exact() {
          compose_seed("ply", [item], params="\{count.value()}")
        } else {
          unused_seed
        },
      )
    Euclid(item, rhythm) =>
      Evaluated::Evaluated(
        item.doc.euclid(id=self.fresh_id(), rhythm~),
        if A::is_exact() {
          compose_seed("euclid", [item], params="\{rhythm}")
        } else {
          unused_seed
        },
      )
    Degrade(item, probability, step) =>
      if A::is_exact() {
        let salt = degrade_salt(step)
        let rng_seed = item.seed
          .then(@identity.ContentSeed::from_text(salt))
          .rng_seed()
        let seed = compose_seed(
          "degrade",
          [item],
          params="\{probability.value()}\{salt}",
        )
        Evaluated::Evaluated(
          item.doc.degrade_by(id=self.fresh_id(), p=probability, seed=rng_seed),
          seed,
        )
      } else if probability.value() >= 1.0 {
        self.silence_doc()
      } else {
        item
      }
    Every(left, right, cycles) =>
      Evaluated::Evaluated(
        left.doc.every(id=self.fresh_id(), n=cycles, transformed=right.doc),
        if A::is_exact() {
          compose_seed("every", [left, right], params="\{cycles.count()}")
        } else {
          unused_seed
        },
      )
  }
}

///|
fn EvalContext::eval_voice(
  self : EvalContext[ScoreEvent],
  tree : PatternTree[VoiceLeaf],
) -> Evaluated[VoiceLeaf] raise @pattern.PatternDocError {
  tree.fold(combine=s => self.eval_structure(s), leaf=voice => {
    let content = "instrument:\{voice.name()}"
    Evaluated::Evaluated(
      @pattern.PatternDoc::atom(id=self.fresh_id(), value=voice, content~),
      @identity.ContentSeed::from_text(content),
    )
  })
}

///|
fn EvalContext::eval_upper_voice(
  self : EvalContext[CandidateEvent],
  tree : PatternTree[VoiceLeaf],
  uncertain~ : Bool = false,
) -> Evaluated[VoiceChange] raise @pattern.PatternDocError {
  match tree {
    Leaf(voice) => {
      let change : VoiceChange = if uncertain {
        Overlay(voice)
      } else {
        Replace(voice)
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
        self.silence_doc()
      } else {
        self.eval_upper_voice(child, uncertain=uncertain || p.value() > 0.0)
      }
    Combine(structure) =>
      self.eval_structure(
        structure.map(child => self.eval_upper_voice(child, uncertain~)),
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
    Combine(Degrade(_, p, _)) if p.value() > 0.0 => self.silence_doc()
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
    Evaluated::Evaluated(
      @pattern.PatternDoc::atom(id=self.fresh_id(), value=controls, content~),
      if A::is_exact() {
        @identity.ContentSeed::from_text(content)
      } else {
        unused_seed
      },
    )
  })
}

///|
fn EvalContext::eval_control(
  self : EvalContext[ScoreEvent],
  tree : PatternTree[ControlInput],
  key : @control.Control,
) -> Evaluated[@pattern.ControlMap] raise @pattern.PatternDocError {
  tree.fold(combine=s => self.eval_structure(s), leaf=leaf => {
    match leaf {
      Value(value) =>
        Evaluated::Evaluated(
          @pattern.PatternDoc::control_atom(id=self.fresh_id(), key~, value~),
          @identity.ContentSeed::from_text("control:\{key}:\{value}"),
        )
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
  fn is_exact() -> Bool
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
impl ScoreValue for ScoreEvent with fn is_exact() {
  true
}

///|
impl ScoreValue for ScoreEvent with fn from_sound(sound) {
  ScoreEvent(sound)
}

///|
impl ScoreValue for ScoreEvent with fn eval_instruments(ctx, left, voices) {
  let right = ctx.eval_voice(voices)
  let seed = @identity.ContentSeed::compose(
    "instruments",
    [left.seed, right.seed],
    s => s,
  )
  ctx.merge_values_doc(left, right.doc, assign_voice, seed)
}

///|
impl ScoreValue for ScoreEvent with fn eval_set_control(ctx, left, setting) {
  let key = setting.key()
  let value = setting.value()
  let right = @pattern.PatternDoc::control_atom(id=ctx.fresh_id(), key~, value~)
  let seed = compose_seed("merge_control", [left], params="\{key}:\{value}")
  Evaluated::Evaluated(
    @pattern.PatternDoc::merge_control(id=ctx.fresh_id(), left=left.doc, right~),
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
  let seed = @identity.ContentSeed::compose(
    "merge_control",
    [left.seed, right.seed],
    s => s,
    params=key.name(),
  )
  Evaluated::Evaluated(
    @pattern.PatternDoc::merge_control(
      id=ctx.fresh_id(),
      left=left.doc,
      right=right.doc,
    ),
    seed,
  )
}

///|
impl ScoreValue for CandidateEvent with fn is_exact() {
  false
}

///|
impl ScoreValue for CandidateEvent with fn from_sound(sound) {
  CandidateEvent(sound)
}

///|
impl ScoreValue for CandidateEvent with fn eval_instruments(ctx, left, voices) {
  let right = ctx.eval_upper_voice(voices)
  ctx.merge_values_doc(left, right.doc, apply_voice_change, unused_seed)
}

///|
impl ScoreValue for CandidateEvent with fn eval_set_control(ctx, left, setting) {
  match setting.key() {
    GateRatio | Hold => {
      let right = @pattern.PatternDoc::control_atom(
        id=ctx.fresh_id(),
        key=setting.key(),
        value=setting.value(),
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
  key,
) {
  match key {
    GateRatio => {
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
    Hold => {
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
fn[A : ScoreValue] EvalContext::eval_score(
  self : EvalContext[A],
  expr : PatternExpr,
) -> Evaluated[A] raise @pattern.PatternDocError {
  if self.score_memo.get(expr) is Some(cached) {
    return cached
  }
  let result = match expr.kind {
    Combine(Degrade(_, p, _)) if !A::is_exact() && p.value() >= 1.0 =>
      self.silence_doc()
    Combine(structure) =>
      self.eval_structure(structure.map(child => self.eval_score(child)))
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
      let note_docs = notes
        .iter()
        .map(midi => {
          self.sound_doc(
            Note(@sound.Instrument::default(), pitch=midi.to_double()),
          ).doc
        })
        .collect()
      let seed = if A::is_exact() {
        @identity.ContentSeed::from_text(
          "chord:\{notes.map(n => n.to_string()).join(":")}",
        )
      } else {
        unused_seed
      }
      Evaluated::Evaluated(
        @pattern.PatternDoc::stack(id=self.fresh_id(), docs=note_docs),
        seed,
      )
    }
    Jux(base, changed) => {
      let left = self.eval_score(base)
      let right = self.eval_score(changed)
      Evaluated::Evaluated(
        left.doc.jux(id=self.fresh_id(), transformed=right.doc),
        if A::is_exact() {
          compose_seed("jux", [left, right])
        } else {
          unused_seed
        },
      )
    }
    Instruments(base, voices) =>
      A::eval_instruments(self, self.eval_score(base), voices)
    Slice(base, indices, count) => {
      let left = self.eval_score(base)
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
      Evaluated::Evaluated(
        @pattern.PatternDoc::merge_control_right(
          id=self.fresh_id(),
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
  let ctx : EvalContext[ScoreEvent] = EvalContext()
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
  outer_held : Bool,
  seen_exprs : Set[(PatternExpr, Bool)],
  seen_samples : Set[Int32],
  visit : (@sound.Sample) -> Unit,
) -> Unit {
  guard seen_exprs.insert_and_check((expr, outer_held)) else { return }
  match expr.kind {
    Hit(_) | Note(_) | Chord(_) => ()
    Sample(sample) =>
      if seen_samples.insert_and_check(sample.number()) {
        visit(sample)
      }
    Combine(structure) =>
      structure.each_child(child => {
        collect_reachable_samples(
          child, outer_held, seen_exprs, seen_samples, visit,
        )
      })
    Reference(_, child) | Slice(child, _, _) =>
      collect_reachable_samples(
        child, outer_held, seen_exprs, seen_samples, visit,
      )
    SetControl(child, setting) =>
      match setting.key() {
        Hold =>
          collect_reachable_samples(
            child, true, seen_exprs, seen_samples, visit,
          )
        GateRatio if setting.value() == 0.0 &&
          !outer_held &&
          !expr_may_set_hold(child, Set([])) => ()
        _ =>
          collect_reachable_samples(
            child, outer_held, seen_exprs, seen_samples, visit,
          )
      }
    ModulateControl(child, _, key) =>
      collect_reachable_samples(
        child,
        outer_held || key is Hold,
        seen_exprs,
        seen_samples,
        visit,
      )
    Jux(base, changed) => {
      collect_reachable_samples(
        base, outer_held, seen_exprs, seen_samples, visit,
      )
      collect_reachable_samples(
        changed, outer_held, seen_exprs, seen_samples, visit,
      )
    }
    Instruments(base, voices) => {
      collect_reachable_samples(
        base, outer_held, seen_exprs, seen_samples, visit,
      )
      collect_voice_tree_samples(voices, seen_samples, visit)
    }
  }
}

///|
/// Outer time transform or scalar audibility control preserved when
/// decomposing a `Stack` on `ONSET_WORK_LIMIT` overflow.
priv enum OuterOp {
  Reverse
  Fast(@pattern.TimeScale)
  Slow(@pattern.TimeScale)
  Iter(@time.CycleCount)
  Ply(@pattern.PlyCount)
  Euclid(@rhythm.Rhythm)
  ClosedGate
  Held
}

///|
fn OuterOp::key(self : OuterOp) -> String {
  match self {
    Reverse => "rev"
    Fast(scale) => {
      let f = scale.factor()
      "fast:\{f.num}:\{f.den}"
    }
    Slow(scale) => {
      let f = scale.factor()
      "slow:\{f.num}:\{f.den}"
    }
    Iter(cycles) => "iter:\{cycles.count()}"
    Ply(count) => "ply:\{count.value()}"
    Euclid(rhythm) => "euclid:\{rhythm}"
    ClosedGate => "gate:0"
    Held => "hold"
  }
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
/// Persistent innermost-first chain of outer operations for O(1) push and
/// direct inside-out application.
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
#valtype
priv struct OuterContext {
  ops : OuterOps
  key : String
  has_time_transform : Bool
  has_closed_gate : Bool
  has_held : Bool
}

///|
fn OuterContext::empty() -> OuterContext {
  {
    ops: Empty,
    key: "",
    has_time_transform: false,
    has_closed_gate: false,
    has_held: false,
  }
}

///|
fn OuterContext::push(self : OuterContext, op : OuterOp) -> OuterContext {
  let op_key = op.key()
  let key = if self.key.is_empty() { op_key } else { "\{self.key}/\{op_key}" }
  {
    ops: Wrap(op, self.ops),
    key,
    has_time_transform: self.has_time_transform || !(op is (ClosedGate | Held)),
    has_closed_gate: self.has_closed_gate || op is ClosedGate,
    has_held: self.has_held || op is Held,
  }
}

///|
fn OuterContext::is_closed(self : OuterContext) -> Bool {
  self.has_closed_gate && !self.has_held
}

///|
fn expr_may_set_hold(expr : PatternExpr, seen : Set[PatternExpr]) -> Bool {
  guard seen.insert_and_check(expr) else { return false }
  match expr.kind {
    Hit(_) | Sample(_) | Note(_) | Chord(_) => false
    Combine(structure) => {
      let mut found = false
      structure.each_child(child => {
        if !found && expr_may_set_hold(child, seen) {
          found = true
        }
      })
      found
    }
    Reference(_, child) | Slice(child, _, _) | Instruments(child, _) =>
      expr_may_set_hold(child, seen)
    Jux(base, changed) =>
      expr_may_set_hold(base, seen) || expr_may_set_hold(changed, seen)
    SetControl(child, setting) =>
      setting.key() is Hold || expr_may_set_hold(child, seen)
    ModulateControl(child, _, key) =>
      key is Hold || expr_may_set_hold(child, seen)
  }
}

///|
fn collect_heard_samples(
  expr : PatternExpr,
  outer : OuterContext,
  seen_exprs : Set[(PatternExpr, String)],
  seen_samples : Set[Int32],
  visit : (@sound.Sample) -> Unit,
) -> Unit {
  guard seen_exprs.insert_and_check((expr, outer.key)) else { return }
  if outer.is_closed() && !expr_may_set_hold(expr, Set([])) {
    return
  }
  let ctx : EvalContext[CandidateEvent] = EvalContext()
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
        Combine(Degrade(child, p, _)) if p.value() < 1.0 =>
          collect_heard_samples(child, outer, seen_exprs, seen_samples, visit)
        Combine(Silence | Degrade(_, _, _)) => ()
        Combine(Stack(children)) =>
          for child in children {
            collect_heard_samples(child, outer, seen_exprs, seen_samples, visit)
          }
        Combine(Sequence(children)) if !outer.has_time_transform =>
          for child in children {
            collect_heard_samples(child, outer, seen_exprs, seen_samples, visit)
          }
        Combine(Weighted(slots)) if !outer.has_time_transform =>
          for child in slots.members() {
            collect_heard_samples(child, outer, seen_exprs, seen_samples, visit)
          }
        Combine(Every(base, changed, cycles)) if !outer.has_time_transform => {
          if cycles.count() != 1 {
            collect_heard_samples(base, outer, seen_exprs, seen_samples, visit)
          }
          collect_heard_samples(changed, outer, seen_exprs, seen_samples, visit)
        }
        Combine(Reverse(child)) =>
          collect_heard_samples(
            child,
            outer.push(Reverse),
            seen_exprs,
            seen_samples,
            visit,
          )
        Combine(Fast(child, scale)) =>
          collect_heard_samples(
            child,
            outer.push(Fast(scale)),
            seen_exprs,
            seen_samples,
            visit,
          )
        Combine(Slow(child, scale)) =>
          collect_heard_samples(
            child,
            outer.push(Slow(scale)),
            seen_exprs,
            seen_samples,
            visit,
          )
        Combine(Iter(child, cycles)) =>
          collect_heard_samples(
            child,
            outer.push(Iter(cycles)),
            seen_exprs,
            seen_samples,
            visit,
          )
        Combine(Ply(child, count)) =>
          collect_heard_samples(
            child,
            outer.push(Ply(count)),
            seen_exprs,
            seen_samples,
            visit,
          )
        Combine(Euclid(child, rhythm)) =>
          collect_heard_samples(
            child,
            outer.push(Euclid(rhythm)),
            seen_exprs,
            seen_samples,
            visit,
          )
        Reference(_, child) =>
          collect_heard_samples(child, outer, seen_exprs, seen_samples, visit)
        Jux(base, changed) if !outer.has_time_transform => {
          collect_heard_samples(base, outer, seen_exprs, seen_samples, visit)
          collect_heard_samples(changed, outer, seen_exprs, seen_samples, visit)
        }
        SetControl(child, setting) => {
          let next_outer = match setting.key() {
            Hold => outer.push(Held)
            GateRatio if setting.value() == 0.0 => outer.push(ClosedGate)
            _ => outer
          }
          collect_heard_samples(
            child, next_outer, seen_exprs, seen_samples, visit,
          )
        }
        ModulateControl(child, _, key) if !(key is (GateRatio | Hold)) =>
          collect_heard_samples(child, outer, seen_exprs, seen_samples, visit)
        _ =>
          collect_reachable_samples(
            expr,
            outer.has_held,
            Set([]),
            seen_samples,
            visit,
          )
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
  collect_heard_samples(self, OuterContext::empty(), Set([]), Set([]), visit)
}
