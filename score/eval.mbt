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
fn assign_voice(event : ScoreEvent, voice : EvalVoice) -> ScoreEvent {
  match (event.sound, voice) {
    (Hit(_), _) => event
    (Note(_, pitch~) | Play(_, pitch~), Instrument(instrument)) =>
      { ..event, sound: Note(instrument, pitch~), }
    (Note(_, pitch~) | Play(_, pitch~), Sample(sample)) =>
      { ..event, sound: Play(sample, pitch~), }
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
/// Evaluation semantics for `EvalContext`:
/// - `Exact`: faithful playback semantics for `PatternExpr::to_snapshot`.
/// - `AudibleUpperBound`: periodic upper-bound semantics for
///   `PatternExpr::each_heard_sample`, replacing non-periodic `Degrade` and
///   `Ramp` nodes with sound periodic upper bounds.
priv enum EvalMode {
  Exact
  AudibleUpperBound
}

///|
/// Evaluated `PatternDoc` paired directly with its content seed so `Degrade`
/// needs no side-channel map keyed by node ID string.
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
priv struct EvalContext {
  mut next_id : Int32
  mode : EvalMode
  reference_counts : Map[String, Int32]
  score_memo : Map[PatternExpr, Evaluated[ScoreEvent]]
}

///|
fn EvalContext::EvalContext(mode~ : EvalMode) -> EvalContext {
  { next_id: 0, mode, reference_counts: Map([]), score_memo: Map([]), }
}

///|
fn EvalContext::claim_reference_id(
  self : EvalContext,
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
fn EvalContext::fresh_id(self : EvalContext) -> @identity.PatternNodeId {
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
fn[A] EvalContext::silence_doc(self : EvalContext) -> Evaluated[A] {
  let id = self.fresh_id()
  Evaluated::Evaluated(
    @pattern.PatternDoc::silence(id~),
    @identity.ContentSeed::from_text("silence"),
  )
}

///|
fn EvalContext::sound_doc(
  self : EvalContext,
  sound : @sound.Sound,
) -> Evaluated[ScoreEvent] {
  let id = self.fresh_id()
  let content = sound.content()
  Evaluated::Evaluated(
    @pattern.PatternDoc::atom(id~, value=ScoreEvent(sound), content~),
    @identity.ContentSeed::from_text(content),
  )
}

///|
fn[L] has_partial_degrade(tree : PatternTree[L]) -> Bool {
  match tree {
    Silence | Leaf(_) => false
    Sequence(children) | Stack(children) =>
      children.iter().any(has_partial_degrade)
    Weighted(slots) => slots.members().iter().any(has_partial_degrade)
    Reverse(child)
    | Fast(child, _)
    | Slow(child, _)
    | Iter(child, _)
    | Ply(child, _)
    | Euclid(child, _) => has_partial_degrade(child)
    Degrade(child, p, _) =>
      if p.value() >= 1.0 {
        false
      } else if p.value() > 0.0 {
        true
      } else {
        has_partial_degrade(child)
      }
    Every(base, changed, cycles) =>
      if cycles.count() == 1 {
        has_partial_degrade(changed)
      } else {
        has_partial_degrade(base) || has_partial_degrade(changed)
      }
  }
}

///|
fn[A] EvalContext::sequence_doc(
  self : EvalContext,
  items : Array[Evaluated[A]],
) -> Evaluated[A] raise @pattern.PatternDocError {
  let id = self.fresh_id()
  let seed = compose_seed("seq", items)
  Evaluated::Evaluated(
    @pattern.PatternDoc::sequence(id~, docs=items.map(item => item.doc)),
    seed,
  )
}

///|
fn[A] EvalContext::stack_doc(
  self : EvalContext,
  items : Array[Evaluated[A]],
) -> Evaluated[A] raise @pattern.PatternDocError {
  if items.length() == 1 {
    return items[0]
  }
  let id = self.fresh_id()
  let seed = compose_seed("stack", items)
  Evaluated::Evaluated(
    @pattern.PatternDoc::stack(id~, docs=items.map(item => item.doc)),
    seed,
  )
}

///|
fn[A] EvalContext::weighted_doc(
  self : EvalContext,
  slots : @pattern.WeightedSlots[Evaluated[A]],
) -> Evaluated[A] raise @pattern.PatternDocError {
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
fn[A] EvalContext::reverse_doc(
  self : EvalContext,
  item : Evaluated[A],
) -> Evaluated[A] raise @pattern.PatternDocError {
  let id = self.fresh_id()
  let seed = compose_seed("rev", [item])
  Evaluated::Evaluated(item.doc.rev(id~), seed)
}

///|
fn[A] EvalContext::fast_doc(
  self : EvalContext,
  item : Evaluated[A],
  scale : @pattern.TimeScale,
) -> Evaluated[A] raise @pattern.PatternDocError {
  let factor = scale.factor()
  let id = self.fresh_id()
  let seed = compose_seed("fast", [item], params="\{factor.num}:\{factor.den}")
  Evaluated::Evaluated(item.doc.fast(id~, factor=scale), seed)
}

///|
fn[A] EvalContext::slow_doc(
  self : EvalContext,
  item : Evaluated[A],
  scale : @pattern.TimeScale,
) -> Evaluated[A] raise @pattern.PatternDocError {
  let factor = scale.factor()
  let id = self.fresh_id()
  let seed = compose_seed("slow", [item], params="\{factor.num}:\{factor.den}")
  Evaluated::Evaluated(item.doc.slow(id~, factor=scale), seed)
}

///|
fn[A] EvalContext::iter_doc(
  self : EvalContext,
  item : Evaluated[A],
  cycles : @time.CycleCount,
) -> Evaluated[A] raise @pattern.PatternDocError {
  let id = self.fresh_id()
  let seed = compose_seed("iter", [item], params="\{cycles.count()}")
  Evaluated::Evaluated(item.doc.iter(id~, cycles~), seed)
}

///|
fn[A] EvalContext::ply_doc(
  self : EvalContext,
  item : Evaluated[A],
  count : @pattern.PlyCount,
) -> Evaluated[A] raise @pattern.PatternDocError {
  let id = self.fresh_id()
  let seed = compose_seed("ply", [item], params="\{count.value()}")
  Evaluated::Evaluated(item.doc.ply(id~, count~), seed)
}

///|
fn[A] EvalContext::euclid_doc(
  self : EvalContext,
  item : Evaluated[A],
  rhythm : @rhythm.Rhythm,
) -> Evaluated[A] raise @pattern.PatternDocError {
  let id = self.fresh_id()
  let seed = compose_seed("euclid", [item], params="\{rhythm}")
  Evaluated::Evaluated(item.doc.euclid(id~, rhythm~), seed)
}

///|
fn[A] EvalContext::degrade_doc(
  self : EvalContext,
  item : Evaluated[A],
  probability : @pattern.Probability,
  step : Int32?,
) -> Evaluated[A] raise @pattern.PatternDocError {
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
fn[A] EvalContext::every_doc(
  self : EvalContext,
  base : Evaluated[A],
  changed : Evaluated[A],
  cycles : @time.CycleCount,
) -> Evaluated[A] raise @pattern.PatternDocError {
  let id = self.fresh_id()
  let seed = compose_seed("every", [base, changed], params="\{cycles.count()}")
  Evaluated::Evaluated(
    base.doc.every(id~, n=cycles, transformed=changed.doc),
    seed,
  )
}

///|
fn[A] EvalContext::eval_degrade(
  self : EvalContext,
  item : Evaluated[A],
  probability : @pattern.Probability,
  step : Int32?,
) -> Evaluated[A] raise @pattern.PatternDocError {
  match self.mode {
    Exact => self.degrade_doc(item, probability, step)
    AudibleUpperBound =>
      if probability.value() >= 1.0 {
        self.silence_doc()
      } else {
        item
      }
  }
}

///|
fn[L, A] EvalContext::eval_tree(
  self : EvalContext,
  tree : PatternTree[L],
  eval_leaf : (L) -> Evaluated[A] raise @pattern.PatternDocError,
) -> Evaluated[A] raise @pattern.PatternDocError {
  match tree {
    Silence => self.silence_doc()
    Leaf(leaf) => eval_leaf(leaf)
    Sequence(children) =>
      self.sequence_doc(
        Array::makei(children.length(), i => {
          self.eval_tree(children[i], eval_leaf)
        }),
      )
    Stack(children) =>
      self.stack_doc(
        Array::makei(children.length(), i => {
          self.eval_tree(children[i], eval_leaf)
        }),
      )
    Weighted(slots) => {
      let items = slots.map(child => self.eval_tree(child, eval_leaf))
      self.weighted_doc(items)
    }
    Reverse(child) => self.reverse_doc(self.eval_tree(child, eval_leaf))
    Fast(child, scale) => self.fast_doc(self.eval_tree(child, eval_leaf), scale)
    Slow(child, scale) => self.slow_doc(self.eval_tree(child, eval_leaf), scale)
    Iter(child, cycles) =>
      self.iter_doc(self.eval_tree(child, eval_leaf), cycles)
    Ply(child, count) => self.ply_doc(self.eval_tree(child, eval_leaf), count)
    Euclid(child, rhythm) =>
      self.euclid_doc(self.eval_tree(child, eval_leaf), rhythm)
    Degrade(child, p, step) =>
      self.eval_degrade(self.eval_tree(child, eval_leaf), p, step)
    Every(base, changed, cycles) =>
      self.every_doc(
        self.eval_tree(base, eval_leaf),
        self.eval_tree(changed, eval_leaf),
        cycles,
      )
  }
}

///|
fn EvalContext::eval_voice(
  self : EvalContext,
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
fn EvalContext::eval_control(
  self : EvalContext,
  tree : PatternTree[ControlLeaf],
) -> Evaluated[@pattern.ControlMap] raise @pattern.PatternDocError {
  self.eval_tree(tree, leaf => {
    match leaf {
      Value(key, value) => {
        let id = self.fresh_id()
        Evaluated::Evaluated(
          @pattern.PatternDoc::control_atom(id~, key~, value~),
          @identity.ContentSeed::from_text("control:\{key}:\{value}"),
        )
      }
      SliceIndex(count, index) => {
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
      }
      Signal(key, shape, low~, high~, rate~) => {
        let signature = signal_signature(shape, low, high, rate)
        let id = self.fresh_id()
        let shaped_doc = match (shape, self.mode) {
          (Ramp, AudibleUpperBound) => {
            let value = if key is GateRatio {
              if low == 0.0 && high == 0.0 {
                0.0
              } else {
                1.0
              }
            } else {
              high
            }
            @pattern.PatternDoc::control_atom(id~, key~, value~)
          }
          (Ramp, Exact) =>
            @pattern.PatternDoc::once(
              id~,
              key~,
              f=scaled_signal(shape, low, high),
              signature~,
            )
          (_, _) =>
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
fn EvalContext::eval_score(
  self : EvalContext,
  expr : PatternExpr,
) -> Evaluated[ScoreEvent] raise @pattern.PatternDocError {
  if self.score_memo.get(expr) is Some(cached) {
    return cached
  }
  let result = match expr.kind {
    Reference(site, target) => {
      let inner = self.eval_score(target)
      let id = self.claim_reference_id(site)
      Evaluated::Evaluated(
        @pattern.PatternDoc::reference(id~, definition=inner.doc),
        inner.seed,
      )
    }
    Silence => self.silence_doc()
    Hit(drum) => self.sound_doc(Hit(drum))
    Sample(sample) =>
      self.sound_doc(Play(sample, pitch=sample.root_pitch().midi()))
    Note(pitch) => self.sound_doc(Note(@sound.Instrument::default(), pitch~))
    Chord(notes) => {
      let id = self.fresh_id()
      let content = "chord:\{notes.map(n => n.to_string()).join(":")}"
      let note_docs : Array[@pattern.PatternDoc[ScoreEvent]] = []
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
    Sequence(children) =>
      self.sequence_doc(
        Array::makei(children.length(), i => self.eval_score(children[i])),
      )
    Stack(children) =>
      self.stack_doc(
        Array::makei(children.length(), i => self.eval_score(children[i])),
      )
    Weighted(slots) => {
      let items = slots.map(child => self.eval_score(child))
      self.weighted_doc(items)
    }
    Reverse(child) => self.reverse_doc(self.eval_score(child))
    Fast(child, scale) => self.fast_doc(self.eval_score(child), scale)
    Slow(child, scale) => self.slow_doc(self.eval_score(child), scale)
    Iter(child, cycles) => self.iter_doc(self.eval_score(child), cycles)
    Ply(child, count) => self.ply_doc(self.eval_score(child), count)
    Euclid(child, rhythm) => self.euclid_doc(self.eval_score(child), rhythm)
    Degrade(child, p, step) =>
      self.eval_degrade(self.eval_score(child), p, step)
    Every(base, changed, cycles) =>
      self.every_doc(self.eval_score(base), self.eval_score(changed), cycles)
    Jux(base, changed) => {
      let left = self.eval_score(base)
      let right = self.eval_score(changed)
      let id = self.fresh_id()
      let seed = compose_seed("jux", [left, right])
      Evaluated::Evaluated(left.doc.jux(id~, transformed=right.doc), seed)
    }
    Instruments(base, voices) => {
      let left = self.eval_score(base)
      let right = self.eval_voice(voices)
      let id = self.fresh_id()
      let seed = @identity.ContentSeed::compose(
        "instruments",
        [left.seed, right.seed],
        s => s,
      )
      let merged = Evaluated::Evaluated(
        @pattern.PatternDoc::merge_values(
          id~,
          left=left.doc,
          right=right.doc,
          apply=assign_voice,
        ),
        seed,
      )
      if self.mode is AudibleUpperBound && has_partial_degrade(voices) {
        self.stack_doc([left, merged])
      } else {
        merged
      }
    }
    Slice(base, indices, count) => {
      let left = self.eval_score(base)
      let right = self.eval_control(indices)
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
    SetControl(child, setting) => {
      let left = self.eval_score(child)
      let key = setting.key()
      let value = setting.value()
      let control_id = self.fresh_id()
      let right = @pattern.PatternDoc::control_atom(id=control_id, key~, value~)
      let id = self.fresh_id()
      let seed = compose_seed("merge_control", [left], params="\{key}:\{value}")
      Evaluated::Evaluated(
        @pattern.PatternDoc::merge_control(id~, left=left.doc, right~),
        seed,
      )
    }
    ModulateControl(base, values, key) => {
      let left = self.eval_score(base)
      let right = self.eval_control(values)
      let id = self.fresh_id()
      let seed = @identity.ContentSeed::compose(
        "merge_control",
        [left.seed, right.seed],
        s => s,
        params=key.name(),
      )
      let merged = Evaluated::Evaluated(
        @pattern.PatternDoc::merge_control(id~, left=left.doc, right=right.doc),
        seed,
      )
      if self.mode is AudibleUpperBound && has_partial_degrade(values) {
        self.stack_doc([left, merged])
      } else {
        merged
      }
    }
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
  let ctx = EvalContext(mode=Exact)
  ctx.eval_score(self).doc.lower()
}

///|
const ONSET_WORK_LIMIT : Double = 4096.0

///|
fn event_is_heard(event : ScoreEvent) -> Bool {
  event.controls.get(Hold) is Some(_) ||
  !(event.controls.get(GateRatio) is Some(0.0))
}

///|
fn collect_voice_tree_samples(
  tree : PatternTree[VoiceLeaf],
  seen_samples : Set[Int32],
  visit : (@sound.Sample) -> Unit,
) -> Unit {
  match tree {
    Silence | Leaf(Instrument(_)) => ()
    Leaf(Sample(sample)) =>
      if seen_samples.insert_and_check(sample.number()) {
        visit(sample)
      }
    Sequence(children) | Stack(children) =>
      for child in children {
        collect_voice_tree_samples(child, seen_samples, visit)
      }
    Weighted(slots) =>
      for child in slots.members() {
        collect_voice_tree_samples(child, seen_samples, visit)
      }
    Reverse(child)
    | Fast(child, _)
    | Slow(child, _)
    | Iter(child, _)
    | Ply(child, _)
    | Euclid(child, _)
    | Degrade(child, _, _) =>
      collect_voice_tree_samples(child, seen_samples, visit)
    Every(base, changed, _) => {
      collect_voice_tree_samples(base, seen_samples, visit)
      collect_voice_tree_samples(changed, seen_samples, visit)
    }
  }
}

///|
/// Conservative leaf sweep used only when `repeating_controlled_onsets` exceeds
/// `ONSET_WORK_LIMIT` or overflows rational time.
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
    Silence | Hit(_) | Note(_) | Chord(_) => ()
    Sample(sample) =>
      if seen_samples.insert_and_check(sample.number()) {
        visit(sample)
      }
    Sequence(children) | Stack(children) =>
      for child in children {
        collect_reachable_samples(child, seen_exprs, seen_samples, visit)
      }
    Weighted(slots) =>
      for child in slots.members() {
        collect_reachable_samples(child, seen_exprs, seen_samples, visit)
      }
    Reference(_, child)
    | Reverse(child)
    | Fast(child, _)
    | Slow(child, _)
    | Iter(child, _)
    | Ply(child, _)
    | Euclid(child, _)
    | Degrade(child, _, _)
    | Slice(child, _, _)
    | SetControl(child, _)
    | ModulateControl(child, _, _) =>
      collect_reachable_samples(child, seen_exprs, seen_samples, visit)
    Every(base, changed, _) | Jux(base, changed) => {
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
/// Visit every distinct sample that can sound in `self`, evaluated once via
/// `AudibleUpperBound` periodicity analysis in deterministic onset order.
#internal(score_compilation)
pub fn PatternExpr::each_heard_sample(
  self : PatternExpr,
  visit : (@sound.Sample) -> Unit,
) -> Unit {
  let ctx = EvalContext(mode=AudibleUpperBound)
  let doc = ctx.eval_score(self).doc catch {
      _ => {
        collect_reachable_samples(self, Set([]), Set([]), visit)
        return
      }
    }
  let events = doc.repeating_controlled_onsets(within=cost => {
    cost.work <= ONSET_WORK_LIMIT &&
    cost.events <= ONSET_WORK_LIMIT &&
    cost.depth <= 64
  }) catch {
    _ => None
  }
  let seen : Set[Int32] = Set([])
  match events {
    Some(events) =>
      for event in events {
        if event_is_heard(event) && event.sound is Play(sample, ..) {
          if seen.insert_and_check(sample.number()) {
            visit(sample)
          }
        }
      }
    None => collect_reachable_samples(self, Set([]), seen, visit)
  }
}
