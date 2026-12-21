///|
/// Voice payload evaluated for `PatternExprKind::Instruments`.
priv enum EvalVoice {
  Instrument(@sound.Instrument)
  Sample(@sound.Sample, SourceOrder?)
}

///|
fn EvalVoice::name(self : EvalVoice) -> String {
  match self {
    Instrument(instrument) => instrument.name()
    Sample(sample, _) => sample.name()
  }
}

///|
fn assign_voice(event : ScoreEvent, voice : EvalVoice) -> ScoreEvent {
  match event.sound {
    Note(_, pitch~) | Play(_, pitch~) =>
      match voice {
        Instrument(instrument) => { ..event, sound: Note(instrument, pitch~), }
        Sample(sample, _) => { ..event, sound: Play(sample, pitch~), }
      }
    Hit(_) => event
  }
}

///|
/// Score payload evaluated by `EvalContext[E]` so both playback lowering
/// (`ScoreEvent`) and heard-sample analysis (`HeardEvent`) share one evaluator
/// without duplicating timing, voice, or control semantics.
priv trait ScorePayload: @pattern.WithControls {
  fn from_sound(@sound.Sound, SourceOrder?) -> Self
  fn with_voice(Self, EvalVoice) -> Self
}

///|
impl ScorePayload for ScoreEvent with fn from_sound(sound, _) {
  ScoreEvent(sound)
}

///|
impl ScorePayload for ScoreEvent with fn with_voice(self, voice) {
  assign_voice(self, voice)
}

///|
/// Score event paired with the `SourceOrder` of the leaf that supplied its
/// active sample so `each_heard_sample` preserves source order without adding
/// metadata to `ScoreEvent`.
priv struct HeardEvent {
  event : ScoreEvent
  source_order : SourceOrder?
}

///|
impl @pattern.WithControls for HeardEvent with fn controls(self) {
  @pattern.WithControls::controls(self.event)
}

///|
impl @pattern.WithControls for HeardEvent with fn with_controls(self, controls) {
  { ..self, event: @pattern.WithControls::with_controls(self.event, controls), }
}

///|
impl ScorePayload for HeardEvent with fn from_sound(sound, source_order) {
  { event: ScoreEvent(sound), source_order, }
}

///|
impl ScorePayload for HeardEvent with fn with_voice(self, voice) {
  match self.event.sound {
    Note(_, pitch~) | Play(_, pitch~) =>
      match voice {
        Instrument(instrument) =>
          {
            event: { ..self.event, sound: Note(instrument, pitch~), },
            source_order: None,
          }
        Sample(sample, source_order) =>
          {
            event: { ..self.event, sound: Play(sample, pitch~), },
            source_order,
          }
      }
    Hit(_) => self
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
/// Per-evaluation state with three statically typed DAG memo tables so
/// `PatternExpr` evaluates directly without an untyped `EvalValue` wrapper.
priv struct EvalContext[E] {
  mut next_id : Int32
  upper_bound : Bool
  reference_counts : Map[String, Int32]
  score_memo : Map[PatternExpr, Evaluated[E]]
  voice_memo : Map[PatternExpr, Evaluated[EvalVoice]]
  control_memo : Map[PatternExpr, Evaluated[@pattern.ControlMap]]
}

///|
fn[E] EvalContext::EvalContext(upper_bound~ : Bool = false) -> EvalContext[E] {
  {
    next_id: 0,
    upper_bound,
    reference_counts: Map([]),
    score_memo: Map([]),
    voice_memo: Map([]),
    control_memo: Map([]),
  }
}

///|
fn[E] EvalContext::claim_reference_id(
  self : EvalContext[E],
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
fn[E] EvalContext::fresh_id(self : EvalContext[E]) -> @identity.PatternNodeId {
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
fn[E, A] EvalContext::silence_doc(self : EvalContext[E]) -> Evaluated[A] {
  let id = self.fresh_id()
  Evaluated::Evaluated(
    @pattern.PatternDoc::silence(id~),
    @identity.ContentSeed::from_text("silence"),
  )
}

///|
fn[E : ScorePayload] EvalContext::sound_doc(
  self : EvalContext[E],
  sound : @sound.Sound,
  source_order : SourceOrder?,
) -> Evaluated[E] {
  let id = self.fresh_id()
  let content = sound.content()
  Evaluated::Evaluated(
    @pattern.PatternDoc::atom(
      id~,
      value=E::from_sound(sound, source_order),
      content~,
    ),
    @identity.ContentSeed::from_text(content),
  )
}

///|
fn[E, A] EvalContext::sequence_doc(
  self : EvalContext[E],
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
fn[E, A] EvalContext::stack_doc(
  self : EvalContext[E],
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
fn[E, A] EvalContext::weighted_doc(
  self : EvalContext[E],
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
fn[E, A] EvalContext::reverse_doc(
  self : EvalContext[E],
  item : Evaluated[A],
) -> Evaluated[A] raise @pattern.PatternDocError {
  let id = self.fresh_id()
  let seed = compose_seed("rev", [item])
  Evaluated::Evaluated(item.doc.rev(id~), seed)
}

///|
fn[E, A] EvalContext::fast_doc(
  self : EvalContext[E],
  item : Evaluated[A],
  scale : @pattern.TimeScale,
) -> Evaluated[A] raise @pattern.PatternDocError {
  let factor = scale.factor()
  let id = self.fresh_id()
  let seed = compose_seed("fast", [item], params="\{factor.num}:\{factor.den}")
  Evaluated::Evaluated(item.doc.fast(id~, factor=scale), seed)
}

///|
fn[E, A] EvalContext::slow_doc(
  self : EvalContext[E],
  item : Evaluated[A],
  scale : @pattern.TimeScale,
) -> Evaluated[A] raise @pattern.PatternDocError {
  let factor = scale.factor()
  let id = self.fresh_id()
  let seed = compose_seed("slow", [item], params="\{factor.num}:\{factor.den}")
  Evaluated::Evaluated(item.doc.slow(id~, factor=scale), seed)
}

///|
fn[E, A] EvalContext::iter_doc(
  self : EvalContext[E],
  item : Evaluated[A],
  cycles : @time.CycleCount,
) -> Evaluated[A] raise @pattern.PatternDocError {
  let id = self.fresh_id()
  let seed = compose_seed("iter", [item], params="\{cycles.count()}")
  Evaluated::Evaluated(item.doc.iter(id~, cycles~), seed)
}

///|
fn[E, A] EvalContext::ply_doc(
  self : EvalContext[E],
  item : Evaluated[A],
  count : @pattern.PlyCount,
) -> Evaluated[A] raise @pattern.PatternDocError {
  let id = self.fresh_id()
  let seed = compose_seed("ply", [item], params="\{count.value()}")
  Evaluated::Evaluated(item.doc.ply(id~, count~), seed)
}

///|
fn[E, A] EvalContext::euclid_doc(
  self : EvalContext[E],
  item : Evaluated[A],
  rhythm : @rhythm.Rhythm,
) -> Evaluated[A] raise @pattern.PatternDocError {
  let id = self.fresh_id()
  let seed = compose_seed("euclid", [item], params="\{rhythm}")
  Evaluated::Evaluated(item.doc.euclid(id~, rhythm~), seed)
}

///|
fn[E, A] EvalContext::degrade_doc(
  self : EvalContext[E],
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
fn[E, A] EvalContext::every_doc(
  self : EvalContext[E],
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
fn[E] EvalContext::eval_control(
  self : EvalContext[E],
  expr : PatternExpr,
) -> Evaluated[@pattern.ControlMap] raise @pattern.PatternDocError {
  if self.control_memo.get(expr) is Some(cached) {
    return cached
  }
  let result = match expr.kind {
    Silence => self.silence_doc()
    ControlValue(key, value) => {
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
      let shaped_doc = match shape {
        Ramp if self.upper_bound => {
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
    Sequence(children) =>
      self.sequence_doc(
        Array::makei(children.length(), i => self.eval_control(children[i])),
      )
    Stack(children) =>
      self.stack_doc(
        Array::makei(children.length(), i => self.eval_control(children[i])),
      )
    Weighted(slots) => {
      let items = slots.map(child => self.eval_control(child))
      self.weighted_doc(items)
    }
    Reverse(child) => self.reverse_doc(self.eval_control(child))
    Fast(child, scale) => self.fast_doc(self.eval_control(child), scale)
    Slow(child, scale) => self.slow_doc(self.eval_control(child), scale)
    Iter(child, cycles) => self.iter_doc(self.eval_control(child), cycles)
    Ply(child, count) => self.ply_doc(self.eval_control(child), count)
    Euclid(child, rhythm) => self.euclid_doc(self.eval_control(child), rhythm)
    Degrade(child, p, step) =>
      self.degrade_doc(self.eval_control(child), p, step)
    Every(base, changed, cycles) =>
      self.every_doc(
        self.eval_control(base),
        self.eval_control(changed),
        cycles,
      )
    Hit(_)
    | Sample(_)
    | Note(_)
    | Chord(_)
    | VoiceInstrument(_)
    | VoiceSample(_)
    | Jux(_, _)
    | Instruments(_, _)
    | Slice(_, _, _)
    | SetControl(_, _)
    | ModulateControl(_, _, _)
    | Reference(_, _) => self.silence_doc()
  }
  self.control_memo.set(expr, result)
  result
}

///|
fn[E] EvalContext::eval_voice(
  self : EvalContext[E],
  expr : PatternExpr,
) -> Evaluated[EvalVoice] raise @pattern.PatternDocError {
  if self.voice_memo.get(expr) is Some(cached) {
    return cached
  }
  let result = match expr.kind {
    Silence => self.silence_doc()
    VoiceInstrument(instrument) => {
      let id = self.fresh_id()
      let voice = EvalVoice::Instrument(instrument)
      let content = "instrument:\{voice.name()}"
      Evaluated::Evaluated(
        @pattern.PatternDoc::atom(id~, value=voice, content~),
        @identity.ContentSeed::from_text(content),
      )
    }
    VoiceSample(sample) => {
      let id = self.fresh_id()
      let voice = EvalVoice::Sample(sample, expr.source_order)
      let content = "instrument:\{voice.name()}"
      Evaluated::Evaluated(
        @pattern.PatternDoc::atom(id~, value=voice, content~),
        @identity.ContentSeed::from_text(content),
      )
    }
    Sequence(children) =>
      self.sequence_doc(
        Array::makei(children.length(), i => self.eval_voice(children[i])),
      )
    Stack(children) =>
      self.stack_doc(
        Array::makei(children.length(), i => self.eval_voice(children[i])),
      )
    Weighted(slots) => {
      let items = slots.map(child => self.eval_voice(child))
      self.weighted_doc(items)
    }
    Reverse(child) => self.reverse_doc(self.eval_voice(child))
    Fast(child, scale) => self.fast_doc(self.eval_voice(child), scale)
    Slow(child, scale) => self.slow_doc(self.eval_voice(child), scale)
    Iter(child, cycles) => self.iter_doc(self.eval_voice(child), cycles)
    Ply(child, count) => self.ply_doc(self.eval_voice(child), count)
    Euclid(child, rhythm) => self.euclid_doc(self.eval_voice(child), rhythm)
    Degrade(child, p, step) => self.degrade_doc(self.eval_voice(child), p, step)
    Every(base, changed, cycles) =>
      self.every_doc(self.eval_voice(base), self.eval_voice(changed), cycles)
    Hit(_)
    | Sample(_)
    | Note(_)
    | Chord(_)
    | ControlValue(_, _)
    | SliceIndex(_, _)
    | Signal(_, _, ..)
    | Jux(_, _)
    | Instruments(_, _)
    | Slice(_, _, _)
    | SetControl(_, _)
    | ModulateControl(_, _, _)
    | Reference(_, _) => self.silence_doc()
  }
  self.voice_memo.set(expr, result)
  result
}

///|
fn[E : ScorePayload] EvalContext::eval_score(
  self : EvalContext[E],
  expr : PatternExpr,
) -> Evaluated[E] raise @pattern.PatternDocError {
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
    Hit(drum) => self.sound_doc(Hit(drum), None)
    Sample(sample) =>
      self.sound_doc(
        Play(sample, pitch=sample.root_pitch().midi()),
        expr.source_order,
      )
    Note(pitch) =>
      self.sound_doc(Note(@sound.Instrument::default(), pitch~), None)
    Chord(notes) => {
      let id = self.fresh_id()
      let content = "chord:\{notes.map(n => n.to_string()).join(":")}"
      let note_docs : Array[@pattern.PatternDoc[E]] = []
      for midi in notes {
        note_docs.push(
          self.sound_doc(
            Note(@sound.Instrument::default(), pitch=midi.to_double()),
            None,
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
      if self.upper_bound {
        if p.value() >= 1.0 {
          self.silence_doc()
        } else {
          self.eval_score(child)
        }
      } else {
        self.degrade_doc(self.eval_score(child), p, step)
      }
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
      Evaluated::Evaluated(
        @pattern.PatternDoc::merge_values(
          id~,
          left=left.doc,
          right=right.doc,
          apply=E::with_voice,
        ),
        seed,
      )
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
      Evaluated::Evaluated(
        @pattern.PatternDoc::merge_control(id~, left=left.doc, right=right.doc),
        seed,
      )
    }
    VoiceInstrument(_)
    | VoiceSample(_)
    | ControlValue(_, _)
    | SliceIndex(_, _)
    | Signal(_, _, ..) => self.silence_doc()
  }
  self.score_memo.set(expr, result)
  result
}

///|
/// Evaluate this unified `PatternExpr` directly into a `PatternSnapshot`
/// through `@pattern.PatternDoc` using three statically typed domain memo
/// tables (score, voice, control).
#internal(score_compilation)
pub fn PatternExpr::to_snapshot(
  self : PatternExpr,
) -> @pattern.PatternSnapshot[ScoreEvent, Unit] raise @pattern.PatternDocError {
  let ctx : EvalContext[ScoreEvent] = EvalContext()
  ctx.eval_score(self).doc.lower()
}

///|
/// Three-state gate mirroring `mini/solo.mbt`: an explicit `Hold` supplies a
/// duration and keeps the sound audible even when `GateRatio` is zero.
#derive(Eq, Hash)
priv enum Gate {
  Natural
  Closed
  Held
}

///|
const ONSET_WORK_LIMIT : Double = 4096.0

///|
fn event_is_heard(event : ScoreEvent, outer_gate : Gate) -> Bool {
  if outer_gate is Held || event.controls.get(Hold) is Some(_) {
    return true
  }
  !(outer_gate is Closed || event.controls.get(GateRatio) is Some(0.0))
}

///|
/// Deduplicates heard samples and orders them by source offset within each
/// parsed Mini document while preserving host-side composition order across
/// independently parsed documents or programmatic patterns.
priv struct SampleOrderer {
  mut next_seen : Int32
  doc_rank : Map[Int32, Int32]
  earliest : Map[Int32, (Int32, Int32, @sound.Sample)]
}

///|
fn SampleOrderer::SampleOrderer() -> SampleOrderer {
  { next_seen: 0, doc_rank: Map([]), earliest: Map([]), }
}

///|
fn SampleOrderer::record(
  self : SampleOrderer,
  sample : @sound.Sample,
  source_order : SourceOrder?,
) -> Unit {
  let seen = self.next_seen
  self.next_seen = seen + 1
  let (rank, sub_order) = match source_order {
    Some({ document, offset, }) => {
      let group_rank = match self.doc_rank.get(document) {
        Some(existing) => existing
        None => {
          self.doc_rank[document] = seen
          seen
        }
      }
      (group_rank, offset)
    }
    None => (seen, 0)
  }
  let key = sample.number()
  match self.earliest.get(key) {
    Some((prev_rank, prev_sub, _)) if prev_rank < rank ||
      (prev_rank == rank && prev_sub <= sub_order) => ()
    _ => self.earliest[key] = (rank, sub_order, sample)
  }
}

///|
fn SampleOrderer::emit(
  self : SampleOrderer,
  visit : (@sound.Sample) -> Unit,
) -> Unit {
  let ordered = self.earliest.values().collect()
  ordered.sort_by((a, b) => {
    let cmp = a.0.compare(b.0)
    if cmp != 0 {
      cmp
    } else {
      a.1.compare(b.1)
    }
  })
  for entry in ordered {
    visit(entry.2)
  }
}

///|
fn repeating_heard_samples(
  expr : PatternExpr,
  outer_gate : Gate,
) -> Array[(@sound.Sample, SourceOrder?)]? {
  let ctx : EvalContext[HeardEvent] = EvalContext(upper_bound=true)
  let doc = ctx.eval_score(expr).doc catch { _ => return None }
  let events = doc.repeating_controlled_onsets(within=cost => {
    cost.work <= ONSET_WORK_LIMIT &&
    cost.events <= ONSET_WORK_LIMIT &&
    cost.depth <= 64
  }) catch {
    _ => return None
  }
  match events {
    None => None
    Some(events) => {
      let samples : Array[(@sound.Sample, SourceOrder?)] = []
      for heard in events {
        if event_is_heard(heard.event, outer_gate) &&
          heard.event.sound is Play(sample, ..) {
          samples.push((sample, heard.source_order))
        }
      }
      Some(samples)
    }
  }
}

///|
fn has_hold_control(expr : PatternExpr, seen : Set[PatternExpr]) -> Bool {
  if !seen.insert_and_check(expr) {
    return false
  }
  match expr.kind {
    SetControl(_, setting) if setting.key() is Hold => true
    ModulateControl(_, _, Hold) => true
    Silence
    | Hit(_)
    | Sample(_)
    | Note(_)
    | Chord(_)
    | VoiceInstrument(_)
    | VoiceSample(_)
    | ControlValue(_, _)
    | SliceIndex(_, _)
    | Signal(_, _, ..) => false
    Sequence(children) | Stack(children) =>
      children.iter().any(child => has_hold_control(child, seen))
    Weighted(slots) =>
      slots.members().iter().any(child => has_hold_control(child, seen))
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
    | ModulateControl(child, _, _)
    | Instruments(child, _) => has_hold_control(child, seen)
    Every(base, changed, cycles) =>
      if cycles.count() == 1 {
        has_hold_control(changed, seen)
      } else {
        has_hold_control(base, seen) || has_hold_control(changed, seen)
      }
    Jux(base, changed) =>
      has_hold_control(base, seen) || has_hold_control(changed, seen)
  }
}

///|
fn collect_expr_heard_samples(
  expr : PatternExpr,
  gate : Gate,
  seen : Set[(PatternExpr, Gate)],
  orderer : SampleOrderer,
) -> Unit {
  if !seen.insert_and_check((expr, gate)) {
    return
  }
  match expr.kind {
    Silence
    | Hit(_)
    | Note(_)
    | Chord(_)
    | VoiceInstrument(_)
    | ControlValue(_, _)
    | SliceIndex(_, _)
    | Signal(_, _, ..) => ()
    Sample(sample) | VoiceSample(sample) =>
      if !(gate is Closed) {
        orderer.record(sample, expr.source_order)
      }
    Sequence(children) | Stack(children) =>
      for child in children {
        collect_expr_heard_samples(child, gate, seen, orderer)
      }
    Weighted(slots) =>
      for child in slots.members() {
        collect_expr_heard_samples(child, gate, seen, orderer)
      }
    Degrade(_, p, _) if p.value() >= 1.0 => ()
    Reference(_, child)
    | Reverse(child)
    | Fast(child, _)
    | Slow(child, _)
    | Iter(child, _)
    | Ply(child, _)
    | Euclid(child, _)
    | Degrade(child, _, _)
    | Slice(child, _, _) =>
      collect_expr_heard_samples(child, gate, seen, orderer)
    ModulateControl(child, _, key) => {
      let next_gate = if key is Hold { Held } else { gate }
      collect_expr_heard_samples(child, next_gate, seen, orderer)
    }
    Every(base, changed, cycles) =>
      if cycles.count() == 1 {
        collect_expr_heard_samples(changed, gate, seen, orderer)
      } else {
        collect_expr_heard_samples(base, gate, seen, orderer)
        collect_expr_heard_samples(changed, gate, seen, orderer)
      }
    Jux(base, changed) => {
      collect_expr_heard_samples(base, gate, seen, orderer)
      collect_expr_heard_samples(changed, gate, seen, orderer)
    }
    Instruments(base, voices) =>
      match repeating_heard_samples(expr, gate) {
        Some(samples) =>
          for item in samples {
            orderer.record(item.0, item.1)
          }
        None => {
          collect_expr_heard_samples(base, gate, seen, orderer)
          let voice_gate = if gate is Closed && has_hold_control(base, Set([])) {
            Held
          } else {
            gate
          }
          collect_expr_heard_samples(voices, voice_gate, seen, orderer)
        }
      }
    SetControl(child, setting) => {
      let next_gate = match setting.key() {
        Hold => Held
        GateRatio if setting.value() == 0.0 =>
          if gate is Held {
            Held
          } else {
            Closed
          }
        _ => gate
      }
      collect_expr_heard_samples(child, next_gate, seen, orderer)
    }
  }
}

///|
/// Visit every distinct sample reachable in `self` that can actually sound,
/// ordered by source position within each Mini document and by host-side
/// composition order across independently parsed documents.
#internal(score_compilation)
pub fn PatternExpr::each_heard_sample(
  self : PatternExpr,
  visit : (@sound.Sample) -> Unit,
) -> Unit {
  let orderer = SampleOrderer()
  match repeating_heard_samples(self, Natural) {
    Some(samples) =>
      for item in samples {
        orderer.record(item.0, item.1)
      }
    None => collect_expr_heard_samples(self, Natural, Set([]), orderer)
  }
  orderer.emit(visit)
}
