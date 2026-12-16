///|
/// Structured layer-name metadata recorded while building a `PatternDoc`, so
/// admission diagnostics resolve culprit layers directly without parsing node
/// IDs.
priv struct LayerIndex {
  binding_names : Map[String, String]
  user_stacks : Map[String, Unit]
}

///|
fn LayerIndex::empty() -> LayerIndex {
  { binding_names: Map([]), user_stacks: Map([]), }
}

///|
/// Per-score voicing planning budgets.
const MAX_SCORE_PLANS : Int32 = 32

///|
const MAX_SCORE_EVALUATIONS : Int32 = 16384

///|
priv struct ScorePlanner {
  mut plans : Int32
  mut evaluations : Int32
}

///|
pub struct MiniDocBuilder {
  priv counters : Map[String, Int32]
  priv expression_docs : Map[Int32, ScoreDoc]
  priv origins : ScoreOrigins?
  /// Musical content by node ID. Unlike IDs it omits occurrences and binding
  /// names, so equal expressions get equal content wherever they are written.
  priv contents : Map[String, Content]
  priv layers : LayerIndex
}

///|
/// A node's content, kept as the seed it gives rather than as text. The text
/// of a node embeds its children's, so it grows exponentially through
/// bindings that use each other twice; the seed of a concatenation composes
/// from its parts in constant time.
priv struct Content {
  /// The seed: `17·131^n + Σ c_i·131^(n−1−i)`, mod 2^30, over the n units.
  seed : Int64
  /// `131^n` mod 2^30.
  power : Int64
  /// The number of UTF-16 units, n.
  length : Int64
}

///|
const CONTENT_MASK : Int64 = 0x3fffffffL

///|
fn Content::of(text : String) -> Content {
  let mut seed = 17L
  let mut power = 1L
  for index in 0..<text.length() {
    seed = (seed * 131L + text[index].to_int().to_int64()) & CONTENT_MASK
    power = (power * 131L) & CONTENT_MASK
  }
  { seed, power, length: text.length().to_int64(), }
}

///|
/// The content of this text followed by `next`'s.
fn Content::then(self : Content, next : Content) -> Content {
  // Shifting this seed past `next` multiplies it by 131^|next|, and `next`
  // contributes its seed less its own initial 17.
  let tail = (next.seed - 17L * next.power) & CONTENT_MASK
  {
    seed: (self.seed * next.power + tail) & CONTENT_MASK,
    power: (self.power * next.power) & CONTENT_MASK,
    length: self.length + next.length,
  }
}

///|
fn mini_doc_id_fragment_char_allowed(c : UInt16) -> Bool {
  (c >= 'a' && c <= 'z') ||
  (c >= 'A' && c <= 'Z') ||
  (c >= '0' && c <= '9') ||
  c == '_' ||
  c == '-' ||
  c == '.' ||
  c == ':'
}

///|
fn mini_doc_id_fragment(value : String) -> String {
  let result = StringBuilder()
  for i in 0..<value.length() {
    let c = value[i]
    if mini_doc_id_fragment_char_allowed(c) {
      result.write_view(value[i:i + 1])
    } else {
      result.write_string("_x\{c.to_int()}_")
    }
  }
  result.to_string()
}

///|
fn MiniDocBuilder::with_origins(origins : ScoreOrigins?) -> MiniDocBuilder {
  {
    counters: Map([]),
    expression_docs: Map([]),
    origins,
    contents: Map([]),
    layers: LayerIndex::empty(),
  }
}

///|
/// Create a mini `PatternDoc` semantic builder for external frontends.
pub fn MiniDocBuilder::MiniDocBuilder() -> MiniDocBuilder {
  MiniDocBuilder::with_origins(None)
}

///|
/// Build a sound atom with a caller-supplied stable node ID.
pub fn MiniDocBuilder::sound_atom(
  self : MiniDocBuilder,
  id : @identity.PatternNodeId,
  name : String,
  catalog~ : @sound.Catalog = @sound.Catalog::standard(),
) -> Result[ScoreDoc, String] {
  match SoundName::parse(name, catalog) {
    Some(sound) => Ok(self.sound_doc(id, sound.sound()))
    None => Err("unknown drum or sample name '\{name}'")
  }
}

///|
/// Build a note atom with a caller-supplied stable node ID.
pub fn MiniDocBuilder::note_atom(
  self : MiniDocBuilder,
  id : @identity.PatternNodeId,
  text : String,
) -> Result[ScoreDoc, String] {
  parse_mini_doc_builder_note_text(text).map(pitch => {
    self.sound_doc(id, Note(@sound.Instrument::default(), pitch~))
  })
}

///|
fn MiniDocBuilder::chord_tone_id(
  self : MiniDocBuilder,
  chord_id : @identity.PatternNodeId,
  tone_index : Int32,
  midi : Int32,
) -> @identity.PatternNodeId raise SourceProblem {
  self.id("mini:chord-tone:\{chord_id.value()}:\{tone_index}:\{midi}")
}

///|
fn MiniDocBuilder::chord_doc_from_notes(
  self : MiniDocBuilder,
  id : @identity.PatternNodeId,
  notes : Array[Int32],
  source_atom? : @identity.SourceAtomId,
) -> ScoreDoc raise SourceProblem {
  self.contents[id.value()] = Content::of(
    "chord:\{notes.map(note => "\{note}").join(":")}",
  )
  let note_docs : Array[ScoreDoc] = []
  for tone_index, midi in notes {
    let note_id = self.chord_tone_id(id, tone_index, midi)
    note_docs.push(
      self.sound_doc(
        note_id,
        Note(@sound.Instrument::default(), pitch=midi.to_double()),
        source_atom?,
      ),
    )
  }
  @pattern.PatternDoc::stack(id~, docs=note_docs) catch {
    _ => raise Internal("internal mini PatternDoc construction failed")
  }
}

///|
/// Build a chord atom with a caller-supplied stable node ID.
/// Expands the chord name into a stack of note docs.
pub fn MiniDocBuilder::chord_atom(
  self : MiniDocBuilder,
  id : @identity.PatternNodeId,
  name : String,
) -> Result[ScoreDoc, String] {
  let atom = @pattern.parse_chord_atom(name) catch {
    err => return Err("invalid chord '\{name}': \{err}")
  }
  let voicing = atom.voicing() catch {
    _ => return Err("invalid chord '\{name}': out of MIDI range")
  }
  let notes = voicing.pitches().map(pitch => pitch.number())
  let doc = self.chord_doc_from_notes(id, notes) catch {
    problem => return Err(problem.to_string())
  }
  Ok(doc)
}

///|
fn parse_mini_doc_builder_note_text(text : String) -> Result[Double, String] {
  // Try parsing as a number first
  let mut pos = 0
  if pos < text.length() && text[pos] == '-' {
    pos += 1
  }
  let mut has_digit = false
  while pos < text.length() && text[pos] >= '0' && text[pos] <= '9' {
    pos += 1
    has_digit = true
  }
  if pos < text.length() && text[pos] == '.' {
    pos += 1
    while pos < text.length() && text[pos] >= '0' && text[pos] <= '9' {
      pos += 1
      has_digit = true
    }
  }
  if has_digit && pos == text.length() {
    return Ok(parse_double_manual(text, 0, text.length()))
  }
  // Not a valid number — try note name (e.g., "C4", "F#3", "Bb")
  match @pattern.note_name_to_midi(text) {
    Some(midi) => Ok(midi)
    None => Err("invalid note: '\{text}' is not a number or note name")
  }
}

///|
/// Build a mini fast transform using production root-ID rules.
pub fn[A] MiniDocBuilder::fast(
  self : MiniDocBuilder,
  doc : @pattern.PatternDoc[A],
  factor : @pattern.TimeScale,
) -> Result[@pattern.PatternDoc[A], String] {
  let doc = self.fast_doc(doc, factor) catch {
    problem => return Err(problem.to_string())
  }
  Ok(doc)
}

///|
/// Build a mini slow transform using production root-ID rules.
pub fn[A] MiniDocBuilder::slow(
  self : MiniDocBuilder,
  doc : @pattern.PatternDoc[A],
  factor : @pattern.TimeScale,
) -> Result[@pattern.PatternDoc[A], String] {
  let doc = self.slow_doc(doc, factor) catch {
    problem => return Err(problem.to_string())
  }
  Ok(doc)
}

///|
/// Build a mini rev transform using production root-ID rules.
pub fn[A] MiniDocBuilder::rev(
  self : MiniDocBuilder,
  doc : @pattern.PatternDoc[A],
) -> Result[@pattern.PatternDoc[A], String] {
  let doc = self.rev_doc(doc) catch {
    problem => return Err(problem.to_string())
  }
  Ok(doc)
}

///|
/// Build a mini iter transform using production root-ID rules.
pub fn[A] MiniDocBuilder::iter(
  self : MiniDocBuilder,
  doc : @pattern.PatternDoc[A],
  cycles : @time.CycleCount,
) -> Result[@pattern.PatternDoc[A], String] {
  let doc = self.iter_doc(doc, cycles) catch {
    problem => return Err(problem.to_string())
  }
  Ok(doc)
}

///|
/// Build a mini ply transform using production root-ID rules.
pub fn[A] MiniDocBuilder::ply(
  self : MiniDocBuilder,
  doc : @pattern.PatternDoc[A],
  count : @pattern.PlyCount,
) -> Result[@pattern.PatternDoc[A], String] {
  let doc = self.ply_doc(doc, count) catch {
    problem => return Err(problem.to_string())
  }
  Ok(doc)
}

///|
/// Build a mini euclid transform using production root-ID rules.
pub fn[A] MiniDocBuilder::euclid(
  self : MiniDocBuilder,
  doc : @pattern.PatternDoc[A],
  rhythm : @pattern.EuclidRhythm,
) -> Result[@pattern.PatternDoc[A], String] {
  let doc = self.euclid_doc(doc, rhythm) catch {
    problem => return Err(problem.to_string())
  }
  Ok(doc)
}

///|
/// Build a mini degrade transform using production root-ID and seed rules.
/// A notation `?` passes its `step`, the count of earlier `?` in its string.
pub fn[A] MiniDocBuilder::degrade(
  self : MiniDocBuilder,
  doc : @pattern.PatternDoc[A],
  p : @pattern.Probability,
  step? : Int32,
) -> Result[@pattern.PatternDoc[A], String] {
  let doc = self.degrade_doc(doc, p, step?) catch {
    problem => return Err(problem.to_string())
  }
  Ok(doc)
}

///|
/// Merge `key = value` into `doc` using production root-ID rules.
pub fn[A] MiniDocBuilder::control(
  self : MiniDocBuilder,
  doc : @pattern.PatternDoc[A],
  key : @control.Control,
  value : Double,
) -> Result[@pattern.PatternDoc[A], String] {
  let doc = self.scalar_control_doc(doc, key, value) catch {
    problem => return Err(problem.to_string())
  }
  Ok(doc)
}

///|
/// Build a mini every transform using production root-ID rules.
pub fn[A] MiniDocBuilder::every(
  self : MiniDocBuilder,
  doc : @pattern.PatternDoc[A],
  n : @time.CycleCount,
  transformed : @pattern.PatternDoc[A],
) -> Result[@pattern.PatternDoc[A], String] {
  let doc = self.every_doc(doc, n, transformed) catch {
    problem => return Err(problem.to_string())
  }
  Ok(doc)
}

///|
/// Build a mini jux transform using production root-ID rules.
pub fn[A : @pattern.WithControls] MiniDocBuilder::jux(
  self : MiniDocBuilder,
  doc : @pattern.PatternDoc[A],
  transformed : @pattern.PatternDoc[A],
) -> Result[@pattern.PatternDoc[A], String] {
  let doc = self.jux_doc(doc, transformed) catch {
    problem => return Err(problem.to_string())
  }
  Ok(doc)
}

///|
/// Build a mini sequence document using production root-ID rules.
pub fn[A] MiniDocBuilder::sequence(
  self : MiniDocBuilder,
  docs : Array[@pattern.PatternDoc[A]],
) -> Result[@pattern.PatternDoc[A], String] {
  let doc = self.sequence_doc(docs) catch {
    problem => return Err(problem.to_string())
  }
  Ok(doc)
}

///|
/// Build a mini stack document using production root-ID rules.
pub fn[A] MiniDocBuilder::stack(
  self : MiniDocBuilder,
  docs : Array[@pattern.PatternDoc[A]],
) -> Result[@pattern.PatternDoc[A], String] {
  let doc = self.stack_doc(docs) catch {
    problem => return Err(problem.to_string())
  }
  Ok(doc)
}

///|
fn MiniDocBuilder::id(
  self : MiniDocBuilder,
  value : String,
) -> @identity.PatternNodeId raise SourceProblem {
  ignore(self)
  @identity.PatternNodeId::from_string(value) catch {
    _ => raise Internal("internal mini id was invalid: \{value}")
  }
}

///|
fn atom_name(
  counters : Map[String, Int32],
  kind : String,
  value : String,
) -> String {
  let key = "\{kind}:\{value}"
  let occurrence = counters.get(key).unwrap_or(0)
  counters[key] = occurrence + 1
  "mini:\{kind}:\{mini_doc_id_fragment(value)}:\{occurrence}"
}

///|
fn MiniDocBuilder::atom_id(
  self : MiniDocBuilder,
  kind : String,
  value : String,
) -> @identity.PatternNodeId raise SourceProblem {
  self.id(atom_name(self.counters, kind, value))
}

///|
fn MiniDocBuilder::source_atom(
  self : MiniDocBuilder,
  span : MiniSpan,
) -> @identity.SourceAtomId? {
  self.origins.map(origins => origins.atoms[span.start])
}

///|
fn MiniDocBuilder::node_id(
  self : MiniDocBuilder,
  kind : String,
  inputs : Array[@identity.PatternNodeId],
  params : String,
) -> @identity.PatternNodeId raise SourceProblem {
  let parts = inputs.map(input => input.value())
  if params != "" {
    parts.push(params)
  }
  let id = self.id("mini:\{kind}:\{parts.join(":")}")
  self.record_content(id, kind, inputs, params)
  id
}

///|
/// A parsed callback wraps its receiver. Identify that receiver by its range
/// inside the transformed ID, so nesting never copies it twice. The public
/// builder can also combine two independent documents.
fn MiniDocBuilder::branch_id(
  self : MiniDocBuilder,
  kind : String,
  base : @identity.PatternNodeId,
  changed : @identity.PatternNodeId,
  params : String,
) -> @identity.PatternNodeId raise SourceProblem {
  let left = base.value()
  let right = changed.value()
  let pair = match right.find(left) {
    Some(start) => "range:\{start}:\{left.length()}:\{right}"
    None => "pair:\{left.length()}:\{left}:\{right}"
  }
  let id = self.id("mini:\{kind}:\{params}:\{pair}")
  self.record_content(id, kind, [base, changed], params)
  id
}

///|
fn MiniDocBuilder::record_content(
  self : MiniDocBuilder,
  id : @identity.PatternNodeId,
  kind : String,
  inputs : Array[@identity.PatternNodeId],
  params : String,
) -> Unit {
  self.contents[id.value()] = Content::compose(
    kind,
    inputs,
    input => self.content(input),
    params,
  )
}

///|
fn[A] Content::compose(
  kind : String,
  inputs : Array[A],
  content_of : (A) -> Content,
  params : String,
) -> Content {
  let mut content = Content::of("\{kind}(")
  for input in inputs {
    let input_content = content_of(input)
    content = content
      .then(Content::of("\{input_content.length}:"))
      .then(input_content)
  }
  content.then(Content::of(";\{params})"))
}

///|
/// A document another builder or parser made has no content key here, so its
/// root ID stands in: its seeds then follow that ID, as before content keys.
fn MiniDocBuilder::content(
  self : MiniDocBuilder,
  root : @identity.PatternNodeId,
) -> Content {
  match self.contents.get(root.value()) {
    Some(content) => content
    None => Content::of("doc:\{root.value()}")
  }
}

///|
fn[A] MiniDocBuilder::rest_doc(
  self : MiniDocBuilder,
  id : @identity.PatternNodeId,
) -> @pattern.PatternDoc[A] {
  self.contents[id.value()] = Content::of("silence")
  @pattern.PatternDoc::silence(id~)
}

///|
fn MiniDocBuilder::control_doc(
  self : MiniDocBuilder,
  id : @identity.PatternNodeId,
  key : @control.Control,
  value : Double,
) -> @pattern.PatternDoc[@pattern.ControlMap] {
  self.contents[id.value()] = Content::of("control:\{key}:\{value}")
  @pattern.PatternDoc::control_atom(id~, key~, value~)
}

///|
/// An atom that plays `sound`.
fn MiniDocBuilder::sound_doc(
  self : MiniDocBuilder,
  id : @identity.PatternNodeId,
  sound : @sound.Sound,
  source_atom? : @identity.SourceAtomId,
) -> ScoreDoc {
  let content = sound.content()
  self.contents[id.value()] = Content::of(content)
  @pattern.PatternDoc::atom(
    id~,
    source_atom?,
    value=@score.ScoreEvent(sound),
    content~,
  )
}

///|
/// One instrument `.s` names. It has no source atom: highlighting follows
/// the notes it plays.
fn MiniDocBuilder::instrument_doc(
  self : MiniDocBuilder,
  voice : VoiceName,
  _span : MiniSpan,
) -> @pattern.PatternDoc[VoiceName] raise SourceProblem {
  let id = self.atom_id("instrument", voice.name())
  let content = "instrument:\{voice.name()}"
  self.contents[id.value()] = Content::of(content)
  @pattern.PatternDoc::atom(id~, value=voice, content~)
}

///|
fn MiniDocBuilder::reference_doc(
  self : MiniDocBuilder,
  id : @identity.PatternNodeId,
  name : String,
  start : Int32,
  definition : ScoreDoc,
) -> ScoreDoc raise SourceProblem {
  self.contents[id.value()] = self.content(definition.root())
  self.layers.binding_names[id.value()] = name
  match self.origins {
    None => @pattern.PatternDoc::reference(id~, definition~)
    Some(origins) => {
      let edge = origins.references[start]
      let resolved_reference = @pattern.ResolvedReference::ResolvedReference(
        definition~,
        definition_id=edge.definition,
        reference=edge.reference,
        binding=edge.binding,
      ) catch {
        _ => raise Internal("exact reference epoch mismatch at \{start}")
      }
      @pattern.PatternDoc::reference_with_binding(id~, resolved_reference~)
    }
  }
}

///|
fn[A] MiniDocBuilder::sequence_doc(
  self : MiniDocBuilder,
  docs : Array[@pattern.PatternDoc[A]],
) -> @pattern.PatternDoc[A] raise SourceProblem {
  if docs.length() == 1 {
    return docs[0]
  }
  let id = self.node_id("seq", docs.map(doc => doc.root()), "")
  @pattern.PatternDoc::sequence(id~, docs~) catch {
    _ => raise Internal("internal mini PatternDoc construction failed")
  }
}

///|
fn[A] MiniDocBuilder::weighted_sequence_doc(
  self : MiniDocBuilder,
  slots : @pattern.WeightedSlots[@pattern.PatternDoc[A]],
) -> @pattern.PatternDoc[A] raise SourceProblem {
  let id = self.node_id(
    "weighted_seq",
    slots.members().map(doc => doc.root()),
    slots.weights().map(weight => "\{weight}").join(":"),
  )
  @pattern.PatternDoc::sequence_weighted(id~, slots~) catch {
    _ => raise Internal("internal mini PatternDoc construction failed")
  }
}

///|
fn[A] MiniDocBuilder::stack_doc(
  self : MiniDocBuilder,
  docs : Array[@pattern.PatternDoc[A]],
) -> @pattern.PatternDoc[A] raise SourceProblem {
  if docs.length() == 1 {
    return docs[0]
  }
  let id = self.node_id("stack", docs.map(doc => doc.root()), "")
  self.layers.user_stacks[id.value()] = ()
  @pattern.PatternDoc::stack(id~, docs~) catch {
    _ => raise Internal("internal mini PatternDoc construction failed")
  }
}

///|
fn[A] MiniDocBuilder::fast_doc(
  self : MiniDocBuilder,
  doc : @pattern.PatternDoc[A],
  scale : @pattern.TimeScale,
) -> @pattern.PatternDoc[A] raise SourceProblem {
  let factor = scale.factor()
  let id = self.node_id("fast", [doc.root()], "\{factor.num}:\{factor.den}")
  doc.fast(id~, factor=scale) catch {
    _ => raise Internal("internal mini PatternDoc construction failed")
  }
}

///|
fn[A] MiniDocBuilder::slow_doc(
  self : MiniDocBuilder,
  doc : @pattern.PatternDoc[A],
  scale : @pattern.TimeScale,
) -> @pattern.PatternDoc[A] raise SourceProblem {
  let factor = scale.factor()
  let id = self.node_id("slow", [doc.root()], "\{factor.num}:\{factor.den}")
  doc.slow(id~, factor=scale) catch {
    _ => raise Internal("internal mini PatternDoc construction failed")
  }
}

///|
fn[A] MiniDocBuilder::rev_doc(
  self : MiniDocBuilder,
  doc : @pattern.PatternDoc[A],
) -> @pattern.PatternDoc[A] raise SourceProblem {
  let id = self.node_id("rev", [doc.root()], "")
  doc.rev(id~) catch {
    _ => raise Internal("internal mini PatternDoc construction failed")
  }
}

///|
fn[A] MiniDocBuilder::iter_doc(
  self : MiniDocBuilder,
  doc : @pattern.PatternDoc[A],
  cycles : @time.CycleCount,
) -> @pattern.PatternDoc[A] raise SourceProblem {
  let id = self.node_id("iter", [doc.root()], "\{cycles.count()}")
  doc.iter(id~, cycles~) catch {
    _ => raise Internal("internal mini PatternDoc construction failed")
  }
}

///|
fn[A] MiniDocBuilder::ply_doc(
  self : MiniDocBuilder,
  doc : @pattern.PatternDoc[A],
  count : @pattern.PlyCount,
) -> @pattern.PatternDoc[A] raise SourceProblem {
  let id = self.node_id("ply", [doc.root()], "\{count.value()}")
  doc.ply(id~, count~) catch {
    _ => raise Internal("internal mini PatternDoc construction failed")
  }
}

///|
fn[A] MiniDocBuilder::euclid_doc(
  self : MiniDocBuilder,
  doc : @pattern.PatternDoc[A],
  rhythm : @pattern.EuclidRhythm,
) -> @pattern.PatternDoc[A] raise SourceProblem {
  let id = self.node_id(
    "euclid",
    [doc.root()],
    "\{rhythm.pulses()}:\{rhythm.steps()}:\{rhythm.rotation()}",
  )
  doc.euclid(id~, rhythm~) catch {
    _ => raise Internal("internal mini PatternDoc construction failed")
  }
}

///|
fn drop_salt(step : Int32?) -> String {
  // Seed by content so a named pattern drops the events its inline form does.
  // Like Strudel, each `?` of a notation string draws its own seed; the seed
  // never depends on `p`, so a higher probability drops a superset.
  match step {
    None => ""
    Some(step) => ":step:\{step}"
  }
}

///|
fn[A] MiniDocBuilder::degrade_doc(
  self : MiniDocBuilder,
  doc : @pattern.PatternDoc[A],
  p : @pattern.Probability,
  step? : Int32,
) -> @pattern.PatternDoc[A] raise SourceProblem {
  let salt = drop_salt(step)
  let seed = self.content(doc.root()).then(Content::of(salt)).seed.to_int()
  let id = self.node_id("degrade", [doc.root()], "\{p.value()}\{salt}")
  doc.degrade_by(id~, p~, seed~) catch {
    _ => raise Internal("internal mini PatternDoc construction failed")
  }
}

///|
fn[A] MiniDocBuilder::every_doc(
  self : MiniDocBuilder,
  doc : @pattern.PatternDoc[A],
  n : @time.CycleCount,
  transformed : @pattern.PatternDoc[A],
) -> @pattern.PatternDoc[A] raise SourceProblem {
  let id = self.branch_id(
    "every",
    doc.root(),
    transformed.root(),
    "\{n.count()}",
  )
  doc.every(id~, n~, transformed~) catch {
    _ => raise Internal("internal mini PatternDoc construction failed")
  }
}

///|
fn[A : @pattern.WithControls] MiniDocBuilder::jux_doc(
  self : MiniDocBuilder,
  doc : @pattern.PatternDoc[A],
  transformed : @pattern.PatternDoc[A],
) -> @pattern.PatternDoc[A] raise SourceProblem {
  let id = self.branch_id("jux", doc.root(), transformed.root(), "")
  doc.jux(id~, transformed~) catch {
    _ => raise Internal("internal mini PatternDoc construction failed")
  }
}

///|
fn[A : @pattern.WithControls] MiniDocBuilder::slice_doc(
  self : MiniDocBuilder,
  doc : @pattern.PatternDoc[A],
  count : Int32,
  slices : @pattern.PatternDoc[@pattern.ControlMap],
) -> @pattern.PatternDoc[A] raise SourceProblem {
  let id = self.node_id("slice", [doc.root(), slices.root()], "\{count}")
  @pattern.PatternDoc::merge_control_right(id~, left=doc, right=slices) catch {
    _ => raise Internal("internal mini PatternDoc construction failed")
  }
}

///|
fn[A] MiniDocBuilder::scalar_control_doc(
  self : MiniDocBuilder,
  doc : @pattern.PatternDoc[A],
  key : @control.Control,
  value : Double,
) -> @pattern.PatternDoc[A] raise SourceProblem {
  let control_id = self.id("mini:control:\{doc.root().value()}:\{key}:\{value}")
  let control_doc = self.control_doc(control_id, key, value)
  let id = self.node_id("merge_control", [doc.root()], "\{key}:\{value}")
  @pattern.PatternDoc::merge_control(id~, left=doc, right=control_doc) catch {
    _ => raise Internal("internal mini PatternDoc construction failed")
  }
}

///|
/// Merge the control `value` gives `key` into `doc`.
fn[A] MiniDocBuilder::control_value_doc(
  self : MiniDocBuilder,
  doc : @pattern.PatternDoc[A],
  key : @control.Control,
  value : ControlValue,
) -> @pattern.PatternDoc[A] raise SourceProblem {
  let control_doc = match value {
    Number(value) => return self.scalar_control_doc(doc, key, value)
    Steps(notation) =>
      self.notation_doc(notation, (builder, number, span) => {
        builder.control_number_doc(key, number, span)
      })
    Signal(signal) => {
      let signature = signal.signature()
      let id = self.atom_id("signal", "\{key}:\{signature}")
      self.contents[id.value()] = Content::of("signal:\{key}:\{signature}")
      let source = signal.span.bind(span => self.source_atom(span))
      let shaped = match signal.shape {
        // A ramp rises once, from when its material enters.
        Ramp =>
          @pattern.PatternDoc::once(
            id~,
            key~,
            f=signal.function(),
            signature~,
            source~,
          )
        _ =>
          @pattern.PatternDoc::continuous(
            id~,
            key~,
            f=signal.function(),
            signature~,
            period=Some(@pattern.Period::one()),
            source~,
          )
      }
      if signal.rate == @pattern.TimeScale::unit() {
        shaped
      } else {
        self.fast_doc(shaped, signal.rate)
      }
    }
  }
  // The provider's node and content, not its spelling, identify the merge.
  let id = self.node_id(
    "merge_control",
    [doc.root(), control_doc.root()],
    key.name(),
  )
  @pattern.PatternDoc::merge_control(id~, left=doc, right=control_doc) catch {
    _ => raise Internal("internal mini PatternDoc construction failed")
  }
}

///|
fn parse_doc_with_layers(
  input : String,
  catalog : @sound.Catalog,
) -> (ScoreDoc, LayerIndex, Construction) raise SourceProblem {
  guard !input.is_empty() else { raise Mistake(0, "empty input") }
  let p = Parser(input, catalog~)
  p.parse_bindings()
  let root = p.resolve_layers()
  let builder = MiniDocBuilder()
  builder.build_expressions(p.expressions, Pattern(root))
  (builder.expression_docs[root.0], builder.layers, p.construction)
}

///|
/// Parse one or more top-level pattern layers separated by newlines.
/// Each layer may optionally start with `$:`.
fn Parser::resolve_layers(self : Parser) -> ExprId raise SourceProblem {
  let roots : Array[ExprId] = []
  while true {
    self.skip_whitespace()
    if self.at_dollar_prefix() {
      let dollar_at = self.pos
      self.pos += 2
      self.skip_whitespace()
      guard !self.at_end() && !self.at_dollar_prefix() else {
        raise Mistake(dollar_at, "$: requires an expression")
      }
    }
    let root = self.resolve_material()
    self.record_layer_references(root)
    roots.push(root)
    let saw_newline = self.skip_whitespace_saw_newline()
    if self.at_end() {
      break
    }
    guard saw_newline else {
      raise Mistake(
        self.pos,
        "unexpected trailing input '\{self.input[self.pos:].to_owned()}'",
      )
    }
  }
  if roots.length() == 1 {
    roots[0]
  } else {
    let start = self.expressions[roots[0].0].span.start
    self.append_expression({ start, end: self.pos, }, Stack(roots))
  }
}

///|
/// Parse a mini-notation string into an identity-bearing pattern document.
///
/// IDs are deterministic from the parsed structure and ignore whitespace-only
/// edits.
pub fn parse_doc(
  input : String,
  catalog~ : @sound.Catalog = @sound.Catalog::standard(),
) -> ScoreDoc raise SourceProblem {
  parse_doc_with_layers(input, catalog).0
}

///|
/// Parse a mini-notation string into a lowered pattern snapshot.
pub fn parse_snapshot(
  input : String,
  catalog~ : @sound.Catalog = @sound.Catalog::standard(),
) -> @pattern.UntrackedPatternSnapshot[@score.ScoreEvent] raise SourceProblem {
  let (doc, layers, construction) = parse_doc_with_layers(input, catalog)
  check_doc_lowerable(doc, layers)
  construction.require_lowerable()
  doc.lower() catch {
    error => raise lowering(error)
  }
}

///|
fn Parser::read_quoted_string_with_start(
  self : Parser,
) -> (String, Int32) raise SourceProblem {
  self.expect_char('"')
  let start = self.pos
  while !self.at_end() && self.input[self.pos] != '"' {
    self.pos += 1
  }
  let content = self.input[start:self.pos].to_owned()
  self.expect_char('"')
  (content, start)
}

///|
/// Builds the document of one notation; `word_doc` builds each word's.
priv struct NotationDocReader[W, A] {
  builder : MiniDocBuilder
  word_doc : (MiniDocBuilder, W, MiniSpan) -> @pattern.PatternDoc[A] raise SourceProblem
}

///|
/// The document this notation plays, building each word's with `word_doc`.
fn[W, A] MiniDocBuilder::notation_doc(
  self : MiniDocBuilder,
  syntax : NotationSyntax[W],
  word_doc : (MiniDocBuilder, W, MiniSpan) -> @pattern.PatternDoc[A] raise SourceProblem,
) -> @pattern.PatternDoc[A] raise SourceProblem {
  NotationDocReader::{ builder: self, word_doc, }.layers(syntax.layers)
}

///|
fn[W, A] NotationDocReader::layers(
  self : NotationDocReader[W, A],
  layers : Array[NotationLayer[W]],
) -> @pattern.PatternDoc[A] raise SourceProblem {
  self.builder.stack_doc(layers.map(layer => self.layer(layer)))
}

///|
fn[W, A] NotationDocReader::layer(
  self : NotationDocReader[W, A],
  layer : NotationLayer[W],
) -> @pattern.PatternDoc[A] raise SourceProblem {
  match layer.steps {
    EqualSlots(steps) =>
      self.builder.sequence_doc(steps.map(step => self.step(step)))
    RelativeDurations(slots) =>
      self.builder.weighted_sequence_doc(slots.map(step => self.step(step)))
  }
}

///|
fn[W, A] NotationDocReader::step(
  self : NotationDocReader[W, A],
  step : NotationStep[W],
) -> @pattern.PatternDoc[A] raise SourceProblem {
  let builder = self.builder
  let mut doc = match step.body {
    Rest(_) => builder.rest_doc(builder.atom_id("rest", "~"))
    Word(word, span) => (self.word_doc)(builder, word, span)
    Group(layers, _) => self.layers(layers)
  }
  for modifier in step.modifiers {
    doc = match modifier.kind {
      Euclid(Some(rhythm), ..) => builder.euclid_doc(doc, rhythm)
      Euclid(None, ..) => builder.rest_doc(builder.atom_id("rest", "euclid"))
      Repeat(n) => builder.fast_doc(doc, @pattern.TimeScale::whole(n))
      Slow(n) => builder.slow_doc(doc, @pattern.TimeScale::whole(n))
      Degrade(draw~) => builder.degrade_doc(doc, notation_drop, step=draw)
    }
  }
  doc
}

///|
/// The document of a quoted pattern literal, framed by its source literal.
fn[W, A] MiniDocBuilder::literal_doc(
  self : MiniDocBuilder,
  notation : NotationSyntax[W],
  word_doc : (MiniDocBuilder, W, MiniSpan) -> @pattern.PatternDoc[A] raise SourceProblem,
) -> @pattern.PatternDoc[A] raise SourceProblem {
  let doc = self.notation_doc(notation, word_doc)
  match self.origins {
    Some(origins) =>
      doc.with_source_frame(frame=origins.frames[notation.content.start]) catch {
        _ => raise Internal("internal source-frame construction failed")
      }
    None => doc
  }
}

///|
fn MiniDocBuilder::sound_name_doc(
  self : MiniDocBuilder,
  sound : SoundName,
  span : MiniSpan,
) -> ScoreDoc raise SourceProblem {
  let id = self.atom_id("sound", sound.name())
  self.sound_doc(id, sound.sound(), source_atom?=self.source_atom(span))
}

///|
fn MiniDocBuilder::pitch_doc(
  self : MiniDocBuilder,
  pitch : Pitch,
  span : MiniSpan,
) -> ScoreDoc raise SourceProblem {
  let id = self.atom_id("note", pitch.text)
  self.sound_doc(
    id,
    Note(@sound.Instrument::default(), pitch=pitch.midi),
    source_atom?=self.source_atom(span),
  )
}

///|
fn MiniDocBuilder::voiced_chord_doc(
  self : MiniDocBuilder,
  chord : VoicedChord,
  span : MiniSpan,
) -> ScoreDoc raise SourceProblem {
  let id = self.atom_id("chord", chord.name)
  self.chord_doc_from_notes(
    id,
    chord.notes,
    source_atom?=self.source_atom(span),
  )
}

///|
fn MiniDocBuilder::control_number_doc(
  self : MiniDocBuilder,
  key : @control.Control,
  number : ControlNumber,
  _span : MiniSpan,
) -> @pattern.PatternDoc[@pattern.ControlMap] raise SourceProblem {
  let id = self.atom_id("control", "\{key}:\{number.text}")
  self.control_doc(id, key, number.value)
}

///|
fn MiniDocBuilder::slice_index_doc(
  self : MiniDocBuilder,
  count : Int32,
  index : Int32,
  _span : MiniSpan,
) -> @pattern.PatternDoc[@pattern.ControlMap] raise SourceProblem {
  let begin = index.to_double() / count.to_double()
  let end_ = if index + 1 == count {
    1.0
  } else {
    (index + 1).to_double() / count.to_double()
  }
  let id = self.atom_id("slice", "\{count}:\{index}")
  let controls = @pattern.ControlMap::single(Begin, begin).set(End, end_)
  let content = "slice:\{count}:\{index}"
  self.contents[id.value()] = Content::of(content)
  @pattern.PatternDoc::atom(id~, value=controls, content~)
}

///|
/// A document of score events, as Mini builds from a score expression.
type ScoreDoc = @pattern.PatternDoc[@score.ScoreEvent]

///|
/// The chance a notation `?` drops each event.
let notation_drop : @pattern.Probability = try! Probability(0.5)
