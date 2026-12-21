///|
/// Rolling content seed matching `mini`'s `Degrade` seeding so evaluating a
/// `PatternExpr` directly drops the exact same events as parsing Mini text.
priv struct ContentSeed {
  seed : Int64
  power : Int64
  length : Int64
}

///|
const CONTENT_SEED_MASK : Int64 = 0x3fffffffL

///|
fn ContentSeed::of(text : String) -> ContentSeed {
  let mut seed = 17L
  let mut power = 1L
  for index in 0..<text.length() {
    seed = (seed * 131L + text[index].to_int().to_int64()) & CONTENT_SEED_MASK
    power = (power * 131L) & CONTENT_SEED_MASK
  }
  { seed, power, length: text.length().to_int64(), }
}

///|
fn ContentSeed::then(self : ContentSeed, next : ContentSeed) -> ContentSeed {
  let tail = (next.seed - 17L * next.power) & CONTENT_SEED_MASK
  {
    seed: (self.seed * next.power + tail) & CONTENT_SEED_MASK,
    power: (self.power * next.power) & CONTENT_SEED_MASK,
    length: self.length + next.length,
  }
}

///|
fn ContentSeed::compose(
  kind : String,
  children : Array[ContentSeed],
  params : String,
) -> ContentSeed {
  let mut acc = ContentSeed::of("\{kind}(")
  for child in children {
    acc = acc.then(ContentSeed::of("\{child.length}:")).then(child)
  }
  acc.then(ContentSeed::of(";\{params})"))
}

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
fn apply_voice(event : ScoreEvent, voice : EvalVoice) -> ScoreEvent {
  match event.sound {
    Note(_, pitch~) | Play(_, pitch~) =>
      match voice {
        Instrument(instrument) => { ..event, sound: Note(instrument, pitch~), }
        Sample(sample) => { ..event, sound: Play(sample, pitch~), }
      }
    Hit(_) => event
  }
}

///|
fn signal_value_fn(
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
fn drop_salt(step : Int32?) -> String {
  match step {
    None => ""
    Some(step) => ":step:\{step}"
  }
}

///|
/// Per-evaluation state with three statically typed DAG memo tables so
/// `PatternExpr` evaluates directly without an untyped `EvalValue` wrapper.
priv struct EvalContext {
  mut next_id : Int32
  contents : Map[String, ContentSeed]
  score_memo : Map[PatternExpr, @pattern.PatternDoc[ScoreEvent]]
  voice_memo : Map[PatternExpr, @pattern.PatternDoc[EvalVoice]]
  control_memo : Map[PatternExpr, @pattern.PatternDoc[@pattern.ControlMap]]
}

///|
fn EvalContext::EvalContext() -> EvalContext {
  {
    next_id: 0,
    contents: Map([]),
    score_memo: Map([]),
    voice_memo: Map([]),
    control_memo: Map([]),
  }
}

///|
fn EvalContext::fresh_id(
  self : EvalContext,
) -> @identity.PatternNodeId raise @pattern.PatternDocError {
  let serial = self.next_id
  self.next_id = serial + 1
  @identity.PatternNodeId::from_string("e\{serial}") catch {
    _ =>
      raise @pattern.PatternDocError::UnsupportedControl(
        @identity.PatternNodeId::from_string("e0") catch {
          _ => abort("unreachable node id")
        },
      )
  }
}

///|
fn EvalContext::content(
  self : EvalContext,
  id : @identity.PatternNodeId,
) -> ContentSeed {
  self.contents.get(id.value()).unwrap_or(ContentSeed::of(""))
}

///|
fn EvalContext::set_content(
  self : EvalContext,
  id : @identity.PatternNodeId,
  seed : ContentSeed,
) -> Unit {
  self.contents[id.value()] = seed
}

///|
fn EvalContext::compose_content(
  self : EvalContext,
  id : @identity.PatternNodeId,
  kind : String,
  children : Array[@identity.PatternNodeId],
  params : String,
) -> Unit {
  self.set_content(
    id,
    ContentSeed::compose(kind, children.map(c => self.content(c)), params),
  )
}

///|
fn EvalContext::silence_doc(
  self : EvalContext,
) -> @pattern.PatternDoc[ScoreEvent] raise @pattern.PatternDocError {
  let id = self.fresh_id()
  self.set_content(id, ContentSeed::of("silence"))
  @pattern.PatternDoc::silence(id~)
}

///|
fn EvalContext::sound_doc(
  self : EvalContext,
  sound : @sound.Sound,
) -> @pattern.PatternDoc[ScoreEvent] raise @pattern.PatternDocError {
  let id = self.fresh_id()
  let content = sound.content()
  self.set_content(id, ContentSeed::of(content))
  @pattern.PatternDoc::atom(id~, value=ScoreEvent(sound), content~)
}

///|
fn[A] EvalContext::sequence_doc(
  self : EvalContext,
  docs : Array[@pattern.PatternDoc[A]],
) -> @pattern.PatternDoc[A] raise @pattern.PatternDocError {
  if docs.length() == 1 {
    return docs[0]
  }
  let id = self.fresh_id()
  self.compose_content(id, "seq", docs.map(d => d.root()), "")
  @pattern.PatternDoc::sequence(id~, docs~)
}

///|
fn[A] EvalContext::stack_doc(
  self : EvalContext,
  docs : Array[@pattern.PatternDoc[A]],
) -> @pattern.PatternDoc[A] raise @pattern.PatternDocError {
  if docs.length() == 1 {
    return docs[0]
  }
  let id = self.fresh_id()
  self.compose_content(id, "stack", docs.map(d => d.root()), "")
  @pattern.PatternDoc::stack(id~, docs~)
}

///|
fn[A] EvalContext::weighted_doc(
  self : EvalContext,
  slots : @pattern.WeightedSlots[@pattern.PatternDoc[A]],
) -> @pattern.PatternDoc[A] raise @pattern.PatternDocError {
  let id = self.fresh_id()
  let params = slots.weights().map(w => "\{w}").join(":")
  self.compose_content(
    id,
    "weighted_seq",
    slots.members().map(d => d.root()),
    params,
  )
  @pattern.PatternDoc::sequence_weighted(id~, slots~)
}

///|
fn[A] EvalContext::reverse_doc(
  self : EvalContext,
  doc : @pattern.PatternDoc[A],
) -> @pattern.PatternDoc[A] raise @pattern.PatternDocError {
  let id = self.fresh_id()
  self.compose_content(id, "rev", [doc.root()], "")
  doc.rev(id~)
}

///|
fn[A] EvalContext::fast_doc(
  self : EvalContext,
  doc : @pattern.PatternDoc[A],
  scale : @pattern.TimeScale,
) -> @pattern.PatternDoc[A] raise @pattern.PatternDocError {
  let factor = scale.factor()
  let id = self.fresh_id()
  self.compose_content(id, "fast", [doc.root()], "\{factor.num}:\{factor.den}")
  doc.fast(id~, factor=scale)
}

///|
fn[A] EvalContext::slow_doc(
  self : EvalContext,
  doc : @pattern.PatternDoc[A],
  scale : @pattern.TimeScale,
) -> @pattern.PatternDoc[A] raise @pattern.PatternDocError {
  let factor = scale.factor()
  let id = self.fresh_id()
  self.compose_content(id, "slow", [doc.root()], "\{factor.num}:\{factor.den}")
  doc.slow(id~, factor=scale)
}

///|
fn[A] EvalContext::iter_doc(
  self : EvalContext,
  doc : @pattern.PatternDoc[A],
  cycles : @time.CycleCount,
) -> @pattern.PatternDoc[A] raise @pattern.PatternDocError {
  let id = self.fresh_id()
  self.compose_content(id, "iter", [doc.root()], "\{cycles.count()}")
  doc.iter(id~, cycles~)
}

///|
fn[A] EvalContext::ply_doc(
  self : EvalContext,
  doc : @pattern.PatternDoc[A],
  count : @pattern.PlyCount,
) -> @pattern.PatternDoc[A] raise @pattern.PatternDocError {
  let id = self.fresh_id()
  self.compose_content(id, "ply", [doc.root()], "\{count.value()}")
  doc.ply(id~, count~)
}

///|
fn[A] EvalContext::euclid_doc(
  self : EvalContext,
  doc : @pattern.PatternDoc[A],
  rhythm : @rhythm.Rhythm,
) -> @pattern.PatternDoc[A] raise @pattern.PatternDocError {
  let id = self.fresh_id()
  self.compose_content(id, "euclid", [doc.root()], "\{rhythm}")
  doc.euclid(id~, rhythm~)
}

///|
fn[A] EvalContext::degrade_doc(
  self : EvalContext,
  doc : @pattern.PatternDoc[A],
  probability : @pattern.Probability,
  step : Int32?,
) -> @pattern.PatternDoc[A] raise @pattern.PatternDocError {
  let salt = drop_salt(step)
  let seed = self.content(doc.root()).then(ContentSeed::of(salt)).seed.to_int()
  let id = self.fresh_id()
  self.compose_content(
    id,
    "degrade",
    [doc.root()],
    "\{probability.value()}\{salt}",
  )
  doc.degrade_by(id~, p=probability, seed~)
}

///|
fn[A] EvalContext::every_doc(
  self : EvalContext,
  base : @pattern.PatternDoc[A],
  changed : @pattern.PatternDoc[A],
  cycles : @time.CycleCount,
) -> @pattern.PatternDoc[A] raise @pattern.PatternDocError {
  let id = self.fresh_id()
  self.compose_content(
    id,
    "every",
    [base.root(), changed.root()],
    "\{cycles.count()}",
  )
  base.every(id~, n=cycles, transformed=changed)
}

///|
fn EvalContext::eval_control(
  self : EvalContext,
  expr : PatternExpr,
) -> @pattern.PatternDoc[@pattern.ControlMap] raise @pattern.PatternDocError {
  if self.control_memo.get(expr) is Some(cached) {
    return cached
  }
  let doc = match expr.kind {
    Silence => {
      let id = self.fresh_id()
      self.set_content(id, ContentSeed::of("silence"))
      @pattern.PatternDoc::silence(id~)
    }
    ControlValue(key, value) => {
      let id = self.fresh_id()
      self.set_content(id, ContentSeed::of("control:\{key}:\{value}"))
      @pattern.PatternDoc::control_atom(id~, key~, value~)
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
      self.set_content(id, ContentSeed::of(content))
      let controls = @pattern.ControlMap::single(Begin, begin).set(End, end_)
      @pattern.PatternDoc::atom(id~, value=controls, content~)
    }
    Signal(key, shape, low~, high~, rate~) => {
      let signature = signal_signature(shape, low, high, rate)
      let id = self.fresh_id()
      self.set_content(id, ContentSeed::of("signal:\{key}:\{signature}"))
      let shaped = match shape {
        Ramp =>
          @pattern.PatternDoc::once(
            id~,
            key~,
            f=signal_value_fn(shape, low, high),
            signature~,
          )
        _ =>
          @pattern.PatternDoc::continuous(
            id~,
            key~,
            f=signal_value_fn(shape, low, high),
            signature~,
            period=Some(@pattern.Period::one()),
          )
      }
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
      let docs = slots.map(child => self.eval_control(child))
      self.weighted_doc(docs)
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
    | ModulateControl(_, _, _) => {
      let id = self.fresh_id()
      @pattern.PatternDoc::silence(id~)
    }
  }
  self.control_memo.set(expr, doc)
  doc
}

///|
fn EvalContext::eval_voice(
  self : EvalContext,
  expr : PatternExpr,
) -> @pattern.PatternDoc[EvalVoice] raise @pattern.PatternDocError {
  if self.voice_memo.get(expr) is Some(cached) {
    return cached
  }
  let doc = match expr.kind {
    Silence => {
      let id = self.fresh_id()
      self.set_content(id, ContentSeed::of("silence"))
      @pattern.PatternDoc::silence(id~)
    }
    VoiceInstrument(instrument) => {
      let id = self.fresh_id()
      let voice = EvalVoice::Instrument(instrument)
      let content = "instrument:\{voice.name()}"
      self.set_content(id, ContentSeed::of(content))
      @pattern.PatternDoc::atom(id~, value=voice, content~)
    }
    VoiceSample(sample) => {
      let id = self.fresh_id()
      let voice = EvalVoice::Sample(sample)
      let content = "instrument:\{voice.name()}"
      self.set_content(id, ContentSeed::of(content))
      @pattern.PatternDoc::atom(id~, value=voice, content~)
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
      let docs = slots.map(child => self.eval_voice(child))
      self.weighted_doc(docs)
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
    | ModulateControl(_, _, _) => {
      let id = self.fresh_id()
      @pattern.PatternDoc::silence(id~)
    }
  }
  self.voice_memo.set(expr, doc)
  doc
}

///|
fn EvalContext::eval_score(
  self : EvalContext,
  expr : PatternExpr,
) -> @pattern.PatternDoc[ScoreEvent] raise @pattern.PatternDocError {
  if self.score_memo.get(expr) is Some(cached) {
    return cached
  }
  let doc = match expr.kind {
    Silence => self.silence_doc()
    Hit(drum) => self.sound_doc(Hit(drum))
    Sample(sample) =>
      self.sound_doc(Play(sample, pitch=sample.root_pitch().midi()))
    Note(pitch) => self.sound_doc(Note(@sound.Instrument::default(), pitch~))
    Chord(notes) => {
      let id = self.fresh_id()
      let content = "chord:\{notes.map(n => n.to_string()).join(":")}"
      self.set_content(id, ContentSeed::of(content))
      let note_docs : Array[@pattern.PatternDoc[ScoreEvent]] = []
      for midi in notes {
        note_docs.push(
          self.sound_doc(
            Note(@sound.Instrument::default(), pitch=midi.to_double()),
          ),
        )
      }
      @pattern.PatternDoc::stack(id~, docs=note_docs)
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
      let docs = slots.map(child => self.eval_score(child))
      self.weighted_doc(docs)
    }
    Reverse(child) => self.reverse_doc(self.eval_score(child))
    Fast(child, scale) => self.fast_doc(self.eval_score(child), scale)
    Slow(child, scale) => self.slow_doc(self.eval_score(child), scale)
    Iter(child, cycles) => self.iter_doc(self.eval_score(child), cycles)
    Ply(child, count) => self.ply_doc(self.eval_score(child), count)
    Euclid(child, rhythm) => self.euclid_doc(self.eval_score(child), rhythm)
    Degrade(child, p, step) => self.degrade_doc(self.eval_score(child), p, step)
    Every(base, changed, cycles) =>
      self.every_doc(self.eval_score(base), self.eval_score(changed), cycles)
    Jux(base, changed) => {
      let left = self.eval_score(base)
      let right = self.eval_score(changed)
      let id = self.fresh_id()
      self.compose_content(id, "jux", [left.root(), right.root()], "")
      left.jux(id~, transformed=right)
    }
    Instruments(base, voices) => {
      let left = self.eval_score(base)
      let right = self.eval_voice(voices)
      let id = self.fresh_id()
      self.compose_content(id, "instruments", [left.root(), right.root()], "")
      @pattern.PatternDoc::merge_values(id~, left~, right~, apply=apply_voice)
    }
    Slice(base, indices, count) => {
      let left = self.eval_score(base)
      let right = self.eval_control(indices)
      let id = self.fresh_id()
      self.compose_content(id, "slice", [left.root(), right.root()], "\{count}")
      @pattern.PatternDoc::merge_control_right(id~, left~, right~)
    }
    SetControl(child, setting) => {
      let left = self.eval_score(child)
      let key = setting.key()
      let value = setting.value()
      let control_id = self.fresh_id()
      self.set_content(control_id, ContentSeed::of("control:\{key}:\{value}"))
      let right = @pattern.PatternDoc::control_atom(id=control_id, key~, value~)
      let id = self.fresh_id()
      self.compose_content(
        id,
        "merge_control",
        [left.root()],
        "\{key}:\{value}",
      )
      @pattern.PatternDoc::merge_control(id~, left~, right~)
    }
    ModulateControl(base, values, key) => {
      let left = self.eval_score(base)
      let right = self.eval_control(values)
      let id = self.fresh_id()
      self.compose_content(
        id,
        "merge_control",
        [left.root(), right.root()],
        key.name(),
      )
      @pattern.PatternDoc::merge_control(id~, left~, right~)
    }
    VoiceInstrument(_)
    | VoiceSample(_)
    | ControlValue(_, _)
    | SliceIndex(_, _)
    | Signal(_, _, ..) => self.silence_doc()
  }
  self.score_memo.set(expr, doc)
  doc
}

///|
/// Evaluate this unified `PatternExpr` directly into a `PatternSnapshot`
/// through `@pattern.PatternDoc` using three statically typed domain memo
/// tables (score, voice, control).
#internal(score_compilation)
pub fn PatternExpr::to_snapshot(
  self : PatternExpr,
) -> @pattern.PatternSnapshot[ScoreEvent, Unit] raise @pattern.PatternDocError {
  let ctx = EvalContext()
  ctx.eval_score(self).lower()
}

///|
fn collect_expr_heard_samples(
  expr : PatternExpr,
  gate_closed : Bool,
  seen : Set[(PatternExpr, Bool)],
  visit : (@sound.Sample) -> Unit,
) -> Unit {
  if !seen.insert_and_check((expr, gate_closed)) {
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
    Sample(sample) | VoiceSample(sample) => if !gate_closed { visit(sample) }
    Sequence(children) | Stack(children) =>
      for child in children {
        collect_expr_heard_samples(child, gate_closed, seen, visit)
      }
    Weighted(slots) =>
      for child in slots.members() {
        collect_expr_heard_samples(child, gate_closed, seen, visit)
      }
    Reverse(child)
    | Fast(child, _)
    | Slow(child, _)
    | Iter(child, _)
    | Ply(child, _)
    | Euclid(child, _)
    | Degrade(child, _, _)
    | Slice(child, _, _)
    | ModulateControl(child, _, _) =>
      collect_expr_heard_samples(child, gate_closed, seen, visit)
    Every(base, changed, _) | Jux(base, changed) => {
      collect_expr_heard_samples(base, gate_closed, seen, visit)
      collect_expr_heard_samples(changed, gate_closed, seen, visit)
    }
    Instruments(base, voices) => {
      collect_expr_heard_samples(base, gate_closed, seen, visit)
      collect_expr_heard_samples(voices, gate_closed, seen, visit)
    }
    SetControl(child, setting) => {
      let next_closed = gate_closed ||
        (setting.key() is GateRatio && setting.value() == 0.0)
      collect_expr_heard_samples(child, next_closed, seen, visit)
    }
  }
}

///|
/// Visit every sample reachable in `self` without entering branches muted by
/// a zero `GateRatio`, deduplicating `(expr, gate_closed)` visits in O(1).
#internal(score_compilation)
pub fn PatternExpr::each_heard_sample(
  self : PatternExpr,
  visit : (@sound.Sample) -> Unit,
) -> Unit {
  collect_expr_heard_samples(self, false, Set([]), visit)
}
