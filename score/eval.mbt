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
  is_silence : Bool
}

///|
fn[A] Evaluated::Evaluated(
  doc : @pattern.PatternDoc[A],
  seed : @identity.ContentSeed,
  is_silence~ : Bool = false,
) -> Evaluated[A] {
  { doc, seed, is_silence, }
}

///|
priv struct SequentialIds {
  mut next : Int32
}

///|
fn SequentialIds::next_id(self : SequentialIds) -> @identity.PatternNodeId {
  let serial = self.next
  self.next = serial + 1
  @identity.PatternNodeId::generated(serial)
}

///|
priv struct StructuralIds {
  anchors : SourceAnchors
  atom_counters : Map[String, Int32]
  used_ids : Map[String, Int32]
}

///|
fn encode_structural_id(
  raw : String,
) -> @identity.PatternNodeId raise @pattern.PatternDocError {
  @identity.PatternNodeId::from_string(raw) catch {
    _ => raise @pattern.MissingNode(raw)
  }
}

///|
fn StructuralIds::claim_unique(
  self : StructuralIds,
  id : @identity.PatternNodeId,
) -> @identity.PatternNodeId {
  let key = id.value()
  let count = self.used_ids.get(key).unwrap_or(0)
  self.used_ids[key] = count + 1
  if count == 0 {
    id
  } else {
    id.copy(count)
  }
}

///|
fn StructuralIds::atom_id(
  self : StructuralIds,
  kind : String,
  value : String,
) -> @identity.PatternNodeId raise @pattern.PatternDocError {
  let key = "\{kind}:\{value}"
  let occurrence = self.atom_counters.get(key).unwrap_or(0)
  self.atom_counters[key] = occurrence + 1
  let encoded = @identity.encode_name(value)
  self.claim_unique(encode_structural_id("s:\{kind}:\{encoded}:\{occurrence}"))
}

///|
/// Strategy for assigning `@identity.PatternNodeId` during `PatternExpr` lowering.
/// Unanchored `@score.Pattern` evaluation uses cheap sequential IDs; anchored
/// live-reload compilation uses deterministic structural IDs matching `ScoreWriter`.
priv enum NodeIdPolicy {
  Sequential(SequentialIds)
  Structural(StructuralIds)
}

///|
fn NodeIdPolicy::NodeIdPolicy(anchors? : SourceAnchors) -> NodeIdPolicy {
  match anchors {
    None => Sequential({ next: 0, })
    Some(anchors) =>
      Structural({ anchors, atom_counters: Map([]), used_ids: Map([]), })
  }
}

///|
fn NodeIdPolicy::anchors(self : NodeIdPolicy) -> SourceAnchors? {
  match self {
    Sequential(_) => None
    Structural(state) => Some(state.anchors)
  }
}

///|
fn NodeIdPolicy::fresh_id(
  self : NodeIdPolicy,
) -> @identity.PatternNodeId raise @pattern.PatternDocError {
  match self {
    Sequential(seq) => seq.next_id()
    Structural(state) => state.atom_id("gen", "node")
  }
}

///|
fn NodeIdPolicy::silence_id(
  self : NodeIdPolicy,
) -> @identity.PatternNodeId raise @pattern.PatternDocError {
  match self {
    Sequential(seq) => seq.next_id()
    Structural(_) => encode_structural_id("s:silence")
  }
}

///|
fn NodeIdPolicy::leaf_id(
  self : NodeIdPolicy,
  expr : PatternExpr,
  kind~ : String,
  fallback_value~ : String,
) -> @identity.PatternNodeId raise @pattern.PatternDocError {
  match self {
    Sequential(seq) => seq.next_id()
    Structural(state) =>
      match state.anchors.node_id_for(expr) {
        Some(authored) => state.claim_unique(authored)
        None => state.atom_id(kind, fallback_value)
      }
  }
}

///|
fn NodeIdPolicy::atom_id(
  self : NodeIdPolicy,
  kind : String,
  value : String,
) -> @identity.PatternNodeId raise @pattern.PatternDocError {
  match self {
    Sequential(seq) => seq.next_id()
    Structural(state) => state.atom_id(kind, value)
  }
}

///|
fn structural_id_key(
  kind : String,
  inputs : Array[@identity.PatternNodeId],
  params~ : String = "",
) -> String {
  let parts = inputs.map(input => input.value())
  if params != "" {
    parts.push(@identity.encode_name(params))
  }
  "s:\{kind}:\{parts.join(":")}"
}

///|
fn NodeIdPolicy::is_structural(self : NodeIdPolicy) -> Bool {
  self is Structural(_)
}

///|
fn NodeIdPolicy::structural_id(
  self : NodeIdPolicy,
  kind : String,
  inputs : Array[@identity.PatternNodeId],
  params~ : String = "",
) -> @identity.PatternNodeId raise @pattern.PatternDocError {
  match self {
    Sequential(seq) => seq.next_id()
    Structural(state) =>
      state.claim_unique(
        encode_structural_id(structural_id_key(kind, inputs, params~)),
      )
  }
}

///|
fn NodeIdPolicy::branch_id(
  self : NodeIdPolicy,
  kind : String,
  base : @identity.PatternNodeId,
  changed : @identity.PatternNodeId,
  params~ : String = "",
) -> @identity.PatternNodeId raise @pattern.PatternDocError {
  match self {
    Sequential(seq) => seq.next_id()
    Structural(state) => {
      let left = base.value()
      let right = changed.value()
      let pair = match right.find(left) {
        Some(start) => "range:\{start}:\{left.length()}:\{right}"
        None => "pair:\{left.length()}:\{left}:\{right}"
      }
      let encoded_params = @identity.encode_name(params)
      state.claim_unique(
        encode_structural_id("s:\{kind}:\{encoded_params}:\{pair}"),
      )
    }
  }
}

///|
fn NodeIdPolicy::chord_tone_id(
  self : NodeIdPolicy,
  chord_id : @identity.PatternNodeId,
  tone_index~ : Int32,
  midi~ : Int32,
) -> @identity.PatternNodeId raise @pattern.PatternDocError {
  match self {
    Sequential(seq) => seq.next_id()
    Structural(state) =>
      state.claim_unique(
        encode_structural_id("\{chord_id.value()}:tone:\{tone_index}:\{midi}"),
      )
  }
}

///|
/// Per-evaluation state for lowering a `PatternExpr` DAG to `@pattern.PatternDoc`.
priv struct SilenceCache[B] {
  mut leaf : Evaluated[B]?
  structures : Map[String, Evaluated[B]]
}

///|
fn[B] SilenceCache::SilenceCache() -> SilenceCache[B] {
  { leaf: None, structures: Map([]), }
}

///|
priv struct EvalContext[A] {
  ids : NodeIdPolicy
  reference_counts : Map[String, Int32]
  score_memo : Map[PatternExpr, Evaluated[A]]
  shared_silence : SilenceCache[A]
}

///|
fn[A] EvalContext::EvalContext(anchors? : SourceAnchors) -> EvalContext[A] {
  {
    ids: NodeIdPolicy(anchors?),
    reference_counts: Map([]),
    score_memo: Map([]),
    shared_silence: SilenceCache(),
  }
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
fn[A] EvalContext::fresh_id(
  self : EvalContext[A],
) -> @identity.PatternNodeId raise @pattern.PatternDocError {
  self.ids.fresh_id()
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
fn[A, B] EvalContext::make_silence_doc(
  self : EvalContext[A],
) -> Evaluated[B] raise @pattern.PatternDocError {
  Evaluated::Evaluated(
    @pattern.PatternDoc::silence(id=self.ids.silence_id()),
    @identity.ContentSeed::from_text("silence"),
    is_silence=true,
  )
}

///|
fn[A] EvalContext::shared_silence_doc(
  self : EvalContext[A],
) -> Evaluated[A] raise @pattern.PatternDocError {
  match self.shared_silence.leaf {
    Some(cached) => cached
    None => {
      let created : Evaluated[A] = self.make_silence_doc()
      self.shared_silence.leaf = Some(created)
      created
    }
  }
}

///|
fn[A, B] EvalContext::cached_silence_structure(
  self : EvalContext[A],
  silence_cache : SilenceCache[B]?,
  kind : String,
  inputs : Array[@identity.PatternNodeId],
  params~ : String = "",
  build : (@identity.PatternNodeId) -> Evaluated[B] raise @pattern.PatternDocError,
) -> Evaluated[B] raise @pattern.PatternDocError {
  if self.ids.is_structural() && silence_cache is Some(cache) {
    let key = structural_id_key(kind, inputs, params~)
    match cache.structures.get(key) {
      Some(cached) => cached
      None => {
        let created = build(encode_structural_id(key))
        cache.structures[key] = created
        created
      }
    }
  } else {
    build(self.ids.structural_id(kind, inputs, params~))
  }
}

///|
fn[A : ScoreValue] sound_doc(
  sound : @sound.Sound,
  id~ : @identity.PatternNodeId,
  source_atom? : @identity.SourceAtomId,
) -> Evaluated[A] {
  let content = sound.content()
  Evaluated::Evaluated(
    @pattern.PatternDoc::atom(
      id~,
      source_atom?,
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
  silence_cache? : SilenceCache[B],
) -> Evaluated[B] raise @pattern.PatternDocError {
  let factor = scale.factor()
  let params = "\{factor.num}:\{factor.den}"
  let seed = if A::is_exact() {
    compose_seed("fast", [item], params~)
  } else {
    unused_seed
  }
  if item.is_silence {
    return self.cached_silence_structure(
      silence_cache,
      "fast",
      [item.doc.root()],
      params~,
      id => {
        Evaluated::Evaluated(
          item.doc.fast(id~, factor=scale),
          seed,
          is_silence=true,
        )
      },
    )
  }
  let id = self.ids.structural_id("fast", [item.doc.root()], params~)
  Evaluated::Evaluated(item.doc.fast(id~, factor=scale), seed)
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
      id=self.ids.structural_id("instruments", [left.doc.root(), right.root()]),
      left=left.doc,
      right~,
      apply~,
    ),
    seed,
  )
}

///|
/// Cursor consuming source-ordered node IDs for the leaves of a
/// `PatternTree` in exact left-to-right `PatternTree::fold` order.
priv struct TreeIdCursor {
  ids : ReadOnlyArray[@identity.PatternNodeId]
  mut index : Int32
}

///|
fn TreeIdCursor::from_opt(
  ids : ReadOnlyArray[@identity.PatternNodeId]?,
) -> TreeIdCursor? {
  ids.map(ids => { ids, index: 0, })
}

///|
fn TreeIdCursor::next(self : TreeIdCursor) -> @identity.PatternNodeId? {
  if self.index < self.ids.length() {
    let id = self.ids[self.index]
    self.index = self.index + 1
    Some(id)
  } else {
    None
  }
}

///|
/// One-level algebra lowering `PatternStructure[Evaluated[B]]` to `Evaluated[B]`.
fn[A : ScoreValue, B] EvalContext::eval_structure(
  self : EvalContext[A],
  structure : PatternStructure[Evaluated[B]],
  silence_cache? : SilenceCache[B],
) -> Evaluated[B] raise @pattern.PatternDocError {
  match structure {
    Silence =>
      match silence_cache {
        Some(cache) =>
          match cache.leaf {
            Some(cached) => cached
            None => {
              let created : Evaluated[B] = self.make_silence_doc()
              cache.leaf = Some(created)
              created
            }
          }
        None => self.make_silence_doc()
      }
    Sequence(items) => {
      let docs = items.iter().map(item => item.doc).collect()
      let roots = docs.map(doc => doc.root())
      let seed = if A::is_exact() {
        compose_seed("seq", items.iter().collect())
      } else {
        unused_seed
      }
      if items.iter().all(item => item.is_silence) {
        return self.cached_silence_structure(silence_cache, "seq", roots, id => {
          Evaluated::Evaluated(
            @pattern.PatternDoc::sequence(id~, docs~),
            seed,
            is_silence=true,
          )
        })
      }
      let id = self.ids.structural_id("seq", roots)
      Evaluated::Evaluated(@pattern.PatternDoc::sequence(id~, docs~), seed)
    }
    Stack([only]) => only
    Stack(items) => {
      let docs = items.iter().map(item => item.doc).collect()
      let roots = docs.map(doc => doc.root())
      let seed = if A::is_exact() {
        compose_seed("stack", items.iter().collect())
      } else {
        unused_seed
      }
      if items.iter().all(item => item.is_silence) {
        return self.cached_silence_structure(silence_cache, "stack", roots, id => {
          Evaluated::Evaluated(
            @pattern.PatternDoc::stack(id~, docs~),
            seed,
            is_silence=true,
          )
        })
      }
      let id = self.ids.structural_id("stack", roots)
      Evaluated::Evaluated(@pattern.PatternDoc::stack(id~, docs~), seed)
    }
    Weighted(items) => {
      let params = items.weights().map(w => "\{w}").join(":")
      let seed = if A::is_exact() {
        compose_seed("weighted_seq", items.members(), params~)
      } else {
        unused_seed
      }
      let slots = items.map(item => item.doc)
      let roots = slots.members().map(doc => doc.root())
      if items.members().iter().all(item => item.is_silence) {
        return self.cached_silence_structure(
          silence_cache,
          "weighted_seq",
          roots,
          params~,
          id => {
            Evaluated::Evaluated(
              @pattern.PatternDoc::sequence_weighted(id~, slots~),
              seed,
              is_silence=true,
            )
          },
        )
      }
      let id = self.ids.structural_id("weighted_seq", roots, params~)
      Evaluated::Evaluated(
        @pattern.PatternDoc::sequence_weighted(id~, slots~),
        seed,
      )
    }
    Reverse(item) => {
      let seed = if A::is_exact() {
        compose_seed("rev", [item])
      } else {
        unused_seed
      }
      if item.is_silence {
        return self.cached_silence_structure(
          silence_cache,
          "rev",
          [item.doc.root()],
          id => Evaluated::Evaluated(item.doc.rev(id~), seed, is_silence=true),
        )
      }
      Evaluated::Evaluated(
        item.doc.rev(id=self.ids.structural_id("rev", [item.doc.root()])),
        seed,
      )
    }
    Fast(item, scale) => self.fast_doc(item, scale, silence_cache?)
    Slow(item, scale) => {
      let factor = scale.factor()
      let params = "\{factor.num}:\{factor.den}"
      let seed = if A::is_exact() {
        compose_seed("slow", [item], params~)
      } else {
        unused_seed
      }
      if item.is_silence {
        return self.cached_silence_structure(
          silence_cache,
          "slow",
          [item.doc.root()],
          params~,
          id => {
            Evaluated::Evaluated(
              item.doc.slow(id~, factor=scale),
              seed,
              is_silence=true,
            )
          },
        )
      }
      let id = self.ids.structural_id("slow", [item.doc.root()], params~)
      Evaluated::Evaluated(item.doc.slow(id~, factor=scale), seed)
    }
    Iter(item, cycles) => {
      let params = "\{cycles.count()}"
      let seed = if A::is_exact() {
        compose_seed("iter", [item], params~)
      } else {
        unused_seed
      }
      if item.is_silence {
        return self.cached_silence_structure(
          silence_cache,
          "iter",
          [item.doc.root()],
          params~,
          id => {
            Evaluated::Evaluated(
              item.doc.iter(id~, cycles~),
              seed,
              is_silence=true,
            )
          },
        )
      }
      Evaluated::Evaluated(
        item.doc.iter(
          id=self.ids.structural_id("iter", [item.doc.root()], params~),
          cycles~,
        ),
        seed,
      )
    }
    Ply(item, count) => {
      let params = "\{count.value()}"
      let seed = if A::is_exact() {
        compose_seed("ply", [item], params~)
      } else {
        unused_seed
      }
      if item.is_silence {
        return self.cached_silence_structure(
          silence_cache,
          "ply",
          [item.doc.root()],
          params~,
          id => {
            Evaluated::Evaluated(
              item.doc.ply(id~, count~),
              seed,
              is_silence=true,
            )
          },
        )
      }
      Evaluated::Evaluated(
        item.doc.ply(
          id=self.ids.structural_id("ply", [item.doc.root()], params~),
          count~,
        ),
        seed,
      )
    }
    Euclid(item, rhythm) => {
      let params = "\{rhythm}"
      let seed = if A::is_exact() {
        compose_seed("euclid", [item], params~)
      } else {
        unused_seed
      }
      if item.is_silence {
        return self.cached_silence_structure(
          silence_cache,
          "euclid",
          [item.doc.root()],
          params~,
          id => {
            Evaluated::Evaluated(
              item.doc.euclid(id~, rhythm~),
              seed,
              is_silence=true,
            )
          },
        )
      }
      Evaluated::Evaluated(
        item.doc.euclid(
          id=self.ids.structural_id("euclid", [item.doc.root()], params~),
          rhythm~,
        ),
        seed,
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
        if item.is_silence {
          return self.cached_silence_structure(
            silence_cache,
            "degrade",
            [item.doc.root()],
            params~,
            id => {
              Evaluated::Evaluated(
                item.doc.degrade_by(id~, p=probability, seed=rng_seed),
                seed,
                is_silence=true,
              )
            },
          )
        }
        let id = self.ids.structural_id("degrade", [item.doc.root()], params~)
        Evaluated::Evaluated(
          item.doc.degrade_by(id~, p=probability, seed=rng_seed),
          seed,
        )
      } else if probability.value() >= 1.0 {
        self.make_silence_doc()
      } else {
        item
      }
    Every(left, right, cycles) =>
      Evaluated::Evaluated(
        left.doc.every(
          id=self.ids.branch_id(
            "every",
            left.doc.root(),
            right.doc.root(),
            params="\{cycles.count()}",
          ),
          n=cycles,
          transformed=right.doc,
        ),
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
  tree_ids : ReadOnlyArray[@identity.PatternNodeId]?,
) -> Evaluated[VoiceLeaf] raise @pattern.PatternDocError {
  let cursor = TreeIdCursor::from_opt(tree_ids)
  let silence_cache : SilenceCache[VoiceLeaf] = SilenceCache()
  tree.fold(combine=s => self.eval_structure(s, silence_cache~), leaf=voice => {
    let content = "instrument:\{voice.name()}"
    let id = match cursor.bind(c => c.next()) {
      Some(authored) => authored
      None => self.ids.atom_id("instrument", voice.name())
    }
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
        self.make_silence_doc()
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
  tree_ids : ReadOnlyArray[@identity.PatternNodeId]?,
) -> Evaluated[@pattern.ControlMap] raise @pattern.PatternDocError {
  let cursor = TreeIdCursor::from_opt(tree_ids)
  let silence_cache : SilenceCache[@pattern.ControlMap] = SilenceCache()
  tree.fold(combine=s => self.eval_structure(s, silence_cache~), leaf=index => {
    let begin = index.to_double() / count.to_double()
    let end_ = if index + 1 == count {
      1.0
    } else {
      (index + 1).to_double() / count.to_double()
    }
    let content = "slice:\{count}:\{index}"
    let controls = @pattern.ControlMap::single(Begin, begin).set(End, end_)
    let id = match cursor.bind(c => c.next()) {
      Some(authored) => authored
      None => self.ids.atom_id("slice", "\{count}:\{index}")
    }
    Evaluated::Evaluated(
      @pattern.PatternDoc::atom(id~, value=controls, content~),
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
  signal_source : @identity.SourceAtomId?,
  tree_ids : ReadOnlyArray[@identity.PatternNodeId]?,
) -> Evaluated[@pattern.ControlMap] raise @pattern.PatternDocError {
  let cursor = TreeIdCursor::from_opt(tree_ids)
  let silence_cache : SilenceCache[@pattern.ControlMap] = SilenceCache()
  tree.fold(combine=s => self.eval_structure(s, silence_cache~), leaf=leaf => {
    match leaf {
      Value(value) => {
        let id = match cursor.bind(c => c.next()) {
          Some(authored) => authored
          None => self.ids.atom_id("control", "\{key}:\{value}")
        }
        Evaluated::Evaluated(
          @pattern.PatternDoc::control_atom(id~, key~, value~),
          @identity.ContentSeed::from_text("control:\{key}:\{value}"),
        )
      }
      Signal(shape, low~, high~, rate~) => {
        let signature = signal_signature(shape, low, high, rate)
        let id = match cursor.bind(c => c.next()) {
          Some(authored) => authored
          None => self.ids.atom_id("signal", "\{key}:\{signature}")
        }
        let shaped_doc = match shape {
          Ramp =>
            @pattern.PatternDoc::once(
              id~,
              key~,
              f=scaled_signal(shape, low, high),
              signature~,
              source=signal_source,
            )
          _ =>
            @pattern.PatternDoc::continuous(
              id~,
              key~,
              f=scaled_signal(shape, low, high),
              signature~,
              period=Some(@pattern.Period::one()),
              source=signal_source,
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
    ReadOnlyArray[@identity.PatternNodeId]?,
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
    @identity.SourceAtomId?,
    ReadOnlyArray[@identity.PatternNodeId]?,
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
impl ScoreValue for ScoreEvent with fn eval_instruments(
  ctx,
  left,
  voices,
  tree_ids,
) {
  let right = ctx.eval_voice(voices, tree_ids)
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
  let params = "\{key}:\{value}"
  let control_id = ctx.ids.structural_id("control", [left.doc.root()], params~)
  let right = @pattern.PatternDoc::control_atom(id=control_id, key~, value~)
  let seed = compose_seed("merge_control", [left], params~)
  let id = ctx.ids.structural_id("merge_control", [left.doc.root()], params~)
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
  signal_source,
  control_ids,
) {
  let right = ctx.eval_control(values, key, signal_source, control_ids)
  let seed = @identity.ContentSeed::compose(
    "merge_control",
    [left.seed, right.seed],
    s => s,
    params=key.name(),
  )
  let id = ctx.ids.structural_id(
    "merge_control",
    [left.doc.root(), right.doc.root()],
    params=key.name(),
  )
  Evaluated::Evaluated(
    @pattern.PatternDoc::merge_control(id~, left=left.doc, right=right.doc),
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
impl ScoreValue for CandidateEvent with fn eval_instruments(
  ctx,
  left,
  voices,
  _tree_ids,
) {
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
  _signal_source,
  _control_ids,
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
    | SetControl(base, _)
    | ModulateControl(base, _, _) => push_if_missing(base)
    Hit(_) | Sample(_) | Note(_) | Chord(_) => ()
  }
}

///|
fn[A : ScoreValue] EvalContext::evaluate_node(
  self : EvalContext[A],
  expr : PatternExpr,
) -> Evaluated[A] raise @pattern.PatternDocError {
  let anchors = self.ids.anchors()
  let source_atom = anchors.bind(a => a.atom_for(expr))
  let evaluated = match expr.kind {
    Combine(Silence) => self.shared_silence_doc()
    Combine(Degrade(_, p, _)) if !A::is_exact() && p.value() >= 1.0 =>
      self.make_silence_doc()
    Combine(structure) =>
      self.eval_structure(
        structure.map(child => self.score_memo[child]),
        silence_cache=self.shared_silence,
      )
    Reference(site, target, label~) => {
      let inner = self.score_memo[target]
      let id = self.claim_reference_id(site)
      let doc = match anchors.bind(a => a.binding_for(expr)) {
        None =>
          @pattern.PatternDoc::reference(id~, definition=inner.doc, label?)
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
          )
        }
      }
      Evaluated::Evaluated(doc, inner.seed)
    }
    Hit(drum) => {
      let sound : @sound.Sound = Hit(drum)
      let id = self.ids.leaf_id(
        expr,
        kind="sound",
        fallback_value=sound.content(),
      )
      sound_doc(sound, id~, source_atom?)
    }
    Sample(sample) => {
      let sound : @sound.Sound = Play(sample, pitch=sample.root_pitch().midi())
      let id = self.ids.leaf_id(
        expr,
        kind="sound",
        fallback_value=sound.content(),
      )
      sound_doc(sound, id~, source_atom?)
    }
    Note(pitch) => {
      let sound : @sound.Sound = Note(@sound.Instrument::default(), pitch~)
      let id = self.ids.leaf_id(
        expr,
        kind="note",
        fallback_value=pitch.to_string(),
      )
      sound_doc(sound, id~, source_atom?)
    }
    Chord(notes) => {
      let fallback_chord = notes.map(n => n.to_string()).join("-")
      let chord_id = self.ids.leaf_id(
        expr,
        kind="chord",
        fallback_value=fallback_chord,
      )
      let note_docs : Array[@pattern.PatternDoc[A]] = []
      for tone_index, midi in notes {
        let tone_id = self.ids.chord_tone_id(chord_id, tone_index~, midi~)
        note_docs.push(
          sound_doc(
            Note(@sound.Instrument::default(), pitch=midi.to_double()),
            id=tone_id,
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
          id=chord_id,
          docs=note_docs,
          attributable=false,
        ),
        seed,
      )
    }
    Jux(base, changed) => {
      let left = self.score_memo[base]
      let right = self.score_memo[changed]
      Evaluated::Evaluated(
        left.doc.jux(
          id=self.ids.branch_id("jux", left.doc.root(), right.doc.root()),
          transformed=right.doc,
        ),
        if A::is_exact() {
          compose_seed("jux", [left, right])
        } else {
          unused_seed
        },
      )
    }
    Instruments(base, voices) => {
      let tree_ids = anchors.bind(a => a.tree_ids_for(expr))
      A::eval_instruments(self, self.score_memo[base], voices, tree_ids)
    }
    Slice(base, indices, count) => {
      let left = self.score_memo[base]
      let tree_ids = anchors.bind(a => a.tree_ids_for(expr))
      let right = self.eval_slice(indices, count, tree_ids)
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
      let id = self.ids.structural_id(
        "slice",
        [left.doc.root(), right.doc.root()],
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
      A::eval_set_control(self, self.score_memo[child], setting)
    ModulateControl(base, values, key) => {
      let signal_source = anchors.bind(a => a.signal_for(expr))
      let tree_ids = anchors.bind(a => a.tree_ids_for(expr))
      A::eval_modulate_control(
        self,
        self.score_memo[base],
        values,
        key,
        signal_source,
        tree_ids,
      )
    }
  }
  match anchors.bind(a => a.frame_for(expr)) {
    Some(frame) if !evaluated.is_silence =>
      Evaluated::Evaluated(
        evaluated.doc.with_source_frame(frame~),
        evaluated.seed,
      )
    _ => evaluated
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
fn collect_voice_tree_samples(
  tree : PatternTree[VoiceLeaf],
  seen_samples : Set[Int32],
  visit : (@sound.Sample) -> Unit raise?,
) -> Unit raise? {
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
/// Outer time transform or scalar audibility control preserved when
/// decomposing a `Stack` on `ONSET_WORK_LIMIT` overflow.
#derive(Eq, Hash)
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
  visit : (@sound.Sample) -> Unit raise?,
) -> Unit raise? {
  let seen_heard : Set[(PatternExpr, OuterOps)] = Set([])
  let seen_reachable : Set[(PatternExpr, Bool)] = Set([])
  let hold_memo : Map[PatternExpr, Bool] = Map([])
  let seen_samples : Set[Int32] = Set([])

  fn may_set_hold(expr : PatternExpr) -> Bool {
    hold_memo.get_or_init(expr, () => {
      match expr.kind {
        Hit(_) | Sample(_) | Note(_) | Chord(_) => false
        Combine(structure) => structure.any_child(may_set_hold)
        Reference(_, child, ..) | Slice(child, _, _) | Instruments(child, _) =>
          may_set_hold(child)
        Jux(base, changed) => may_set_hold(base) || may_set_hold(changed)
        SetControl(child, setting) =>
          setting.key() is Hold || may_set_hold(child)
        ModulateControl(child, _, key) => key is Hold || may_set_hold(child)
      }
    })
  }

  fn collect_reachable(expr : PatternExpr, outer_held : Bool) -> Unit raise? {
    guard seen_reachable.insert_and_check((expr, outer_held)) else { return }
    match expr.kind {
      Hit(_) | Note(_) | Chord(_) => ()
      Sample(sample) =>
        if seen_samples.insert_and_check(sample.number()) {
          visit(sample)
        }
      Combine(structure) =>
        structure.each_child(child => collect_reachable(child, outer_held))
      Reference(_, child, ..) | Slice(child, _, _) =>
        collect_reachable(child, outer_held)
      SetControl(child, setting) =>
        match setting.key() {
          Hold => collect_reachable(child, true)
          GateRatio if setting.value() == 0.0 &&
            !outer_held &&
            !may_set_hold(child) => ()
          _ => collect_reachable(child, outer_held)
        }
      ModulateControl(child, _, key) =>
        collect_reachable(child, outer_held || key is Hold)
      Jux(base, changed) => {
        collect_reachable(base, outer_held)
        collect_reachable(changed, outer_held)
      }
      Instruments(base, voices) => {
        collect_reachable(base, outer_held)
        collect_voice_tree_samples(voices, seen_samples, visit)
      }
    }
  }

  fn collect_heard(expr : PatternExpr, outer : OuterContext) -> Unit raise? {
    guard seen_heard.insert_and_check((expr, outer.ops)) else { return }
    if outer.gate is Closed && !may_set_hold(expr) {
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
          Combine(Ply(child, count)) =>
            collect_heard(child, outer.push(Ply(count)))
          Combine(Euclid(child, rhythm)) =>
            collect_heard(child, outer.push(Euclid(rhythm)))
          Reference(_, child, ..) => collect_heard(child, outer)
          Jux(base, changed) if !outer.has_time_transform => {
            collect_heard(base, outer)
            collect_heard(changed, outer)
          }
          SetControl(child, setting) => {
            let next_outer = match setting.key() {
              Hold => outer.push(Held)
              GateRatio if setting.value() == 0.0 => outer.push(ClosedGate)
              _ => outer
            }
            collect_heard(child, next_outer)
          }
          ModulateControl(child, _, key) if !(key is (GateRatio | Hold)) =>
            collect_heard(child, outer)
          _ => collect_reachable(expr, outer.gate is Held)
        }
    }
  }

  collect_heard(self, OuterContext::empty())
}
