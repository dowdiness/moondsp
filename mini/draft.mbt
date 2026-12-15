///|
const DRAFT_SOURCE_LIMIT : Int32 = 8192

///|
const DRAFT_IDENTITY_MAX : Int64 = 9007199254740991L

///|
/// The last epoch a Draft took; Draft epochs count up from 1.
let draft_epoch_counter : Ref[Int64] = Ref(0L)

///|
/// The last epoch a text input took; text epochs count down from
/// `DRAFT_IDENTITY_MAX`, so no Draft, in this instance or another that counts
/// from 1, takes one.
let text_epoch_counter : Ref[Int64] = Ref(DRAFT_IDENTITY_MAX + 1L)

///|
/// An opaque document epoch and revision. Only Draft issues versions.
#derive(Eq, Debug)
pub struct DraftVersion {
  priv epoch : @identity.SourceEpoch
  priv revision : Int64
}

///|
fn DraftVersion::DraftVersion(
  epoch : @identity.SourceEpoch,
  revision : Int64,
) -> DraftVersion {
  { epoch, revision, }
}

///|
pub extend DraftVersion with Eq::{equal, not_equal}

///|
pub extend DraftVersion with Debug::{to_repr}

///|
/// Half-open UTF-16 source coordinates.
#valtype
#derive(Eq, Debug)
pub struct SourceRange {
  priv first : Int32
  priv last : Int32
}

///|
fn SourceRange::SourceRange(span : MiniSpan) -> SourceRange {
  { first: span.start, last: span.end, }
}

///|
pub fn SourceRange::start(self : SourceRange) -> Int32 {
  self.first
}

///|
pub fn SourceRange::end(self : SourceRange) -> Int32 {
  self.last
}

///|
pub extend SourceRange with Eq::{equal, not_equal}

///|
pub extend SourceRange with Debug::{to_repr}

///|
/// A replacement in the transaction's old document, not an intermediate text.
pub struct TextEdit {
  priv from : Int32
  priv to : Int32
  priv inserted : String
}

///|
pub fn TextEdit::TextEdit(
  from~ : Int32,
  to~ : Int32,
  inserted~ : String,
) -> TextEdit {
  { from, to, inserted, }
}

///|
pub struct EditTransaction {
  priv base : DraftVersion
  priv edits : Array[TextEdit]
}

///|
pub fn EditTransaction::EditTransaction(
  base~ : DraftVersion,
  edits~ : Array[TextEdit],
) -> EditTransaction {
  { base, edits: edits.copy(), }
}

///|
#derive(Eq, Debug)
pub(all) suberror DraftEditError {
  WrongBase
  InvalidEdit(String)
  IdentityExhausted
}

///|
pub extend DraftEditError with Eq::{equal, not_equal}

///|
pub extend DraftEditError with Debug::{to_repr}

///|
#derive(Eq, Debug)
pub struct DraftDiagnostic {
  priv at : DraftVersion
  priv found : SourceProblem
}

///|
pub extend DraftDiagnostic with Eq::{equal, not_equal}

///|
pub extend DraftDiagnostic with Debug::{to_repr}

///|
fn DraftDiagnostic::DraftDiagnostic(
  at : DraftVersion,
  found : SourceProblem,
) -> DraftDiagnostic {
  { at, found, }
}

///|
pub fn DraftDiagnostic::version(self : DraftDiagnostic) -> DraftVersion {
  self.at
}

///|
pub fn DraftDiagnostic::problem(self : DraftDiagnostic) -> SourceProblem {
  self.found
}

///|
pub struct DraftState {
  priv input : String
  priv at : DraftVersion
  priv error : DraftDiagnostic?
  priv advisories : Array[SourceWarning]
}

///|
fn DraftState::DraftState(
  input : String,
  at : DraftVersion,
  error : DraftDiagnostic?,
  advisories : Array[SourceWarning],
) -> DraftState {
  { input, at, error, advisories, }
}

///|
pub fn DraftState::text(self : DraftState) -> String {
  self.input
}

///|
pub fn DraftState::version(self : DraftState) -> DraftVersion {
  self.at
}

///|
pub fn DraftState::diagnostic(self : DraftState) -> DraftDiagnostic? {
  self.error
}

///|
/// Advisory notices about the current draft text, in source order. Empty when
/// the text does not parse.
pub fn DraftState::warnings(self : DraftState) -> Array[SourceWarning] {
  self.advisories.copy()
}

///|
#derive(Eq, Debug)
pub(all) enum OriginUnavailable {
  SourceReset
  AtomRetired
  BrokenReference
}

///|
pub extend OriginUnavailable with Eq::{equal, not_equal}

///|
pub extend OriginUnavailable with Debug::{to_repr}

///|
#derive(Eq, Debug)
pub(all) enum OriginLocation {
  Located(SourceRange, Array[SourceRange])
  Unavailable(OriginUnavailable)
}

///|
pub extend OriginLocation with Eq::{equal, not_equal}

///|
pub extend OriginLocation with Debug::{to_repr}

///|
priv struct LiveAtom {
  id : @identity.SourceAtomId
  kind : String
  span : MiniSpan
}

///|
fn LiveAtom::LiveAtom(
  id : @identity.SourceAtomId,
  kind : String,
  span : MiniSpan,
) -> LiveAtom {
  { id, kind, span, }
}

///|
priv struct LiveLiteral {
  id : @identity.SourceFrameId
  kind : String
  span : MiniSpan
}

///|
fn LiveLiteral::LiveLiteral(
  id : @identity.SourceFrameId,
  kind : String,
  span : MiniSpan,
) -> LiveLiteral {
  { id, kind, span, }
}

///|
priv struct LiveDefinition {
  id : @identity.DefinitionId
  name : String
  span : MiniSpan
  visible_after : Int32
}

///|
fn LiveDefinition::LiveDefinition(
  id : @identity.DefinitionId,
  fact : RecognizedDefinition,
) -> LiveDefinition {
  { id, name: fact.name, span: fact.span, visible_after: fact.visible_after, }
}

///|
priv enum LiveBinding {
  Bound(@identity.ReferenceBindingId, @identity.DefinitionId)
  Unresolved(ReferenceProblem)
}

///|
priv struct LiveReference {
  id : @identity.ReferenceId
  name : String
  span : MiniSpan
  binding : LiveBinding
}

///|
fn LiveReference::LiveReference(
  id : @identity.ReferenceId,
  fact : RecognizedReference,
  binding : LiveBinding,
) -> LiveReference {
  { id, name: fact.name, span: fact.span, binding, }
}

///|
/// Immutable current facts, not an edit history. Arrays never escape this package.
priv struct SourceMap {
  epoch : @identity.SourceEpoch
  serial : Int64
  atoms : Array[LiveAtom]
  literals : Array[LiveLiteral]
  definitions : Array[LiveDefinition]
  references : Array[LiveReference]
}

///|
fn SourceMap::SourceMap(
  epoch : @identity.SourceEpoch,
  serial : Int64,
  atoms : Array[LiveAtom],
  literals : Array[LiveLiteral],
  definitions : Array[LiveDefinition],
  references : Array[LiveReference],
) -> SourceMap {
  { epoch, serial, atoms, literals, definitions, references, }
}

///|
fn SourceMap::empty(epoch : @identity.SourceEpoch) -> SourceMap {
  SourceMap(epoch, 0L, [], [], [], [])
}

///|
fn next_draft_epoch() -> @identity.SourceEpoch raise DraftEditError {
  let next = draft_epoch_counter.val + 1L
  guard next < text_epoch_counter.val else { raise IdentityExhausted }
  let epoch = @identity.SourceEpoch::SourceEpoch(next) catch {
    _ => raise IdentityExhausted
  }
  draft_epoch_counter.val = next
  epoch
}

///|
fn next_text_epoch() -> @identity.SourceEpoch raise DraftEditError {
  let next = text_epoch_counter.val - 1L
  guard next > draft_epoch_counter.val else { raise IdentityExhausted }
  let epoch = @identity.SourceEpoch::SourceEpoch(next) catch {
    _ => raise IdentityExhausted
  }
  text_epoch_counter.val = next
  epoch
}

///|
fn next_draft_serial(counter : Ref[Int64]) -> Int64 raise DraftEditError {
  guard counter.val < DRAFT_IDENTITY_MAX else { raise IdentityExhausted }
  counter.val = counter.val + 1L
  counter.val
}

///|
fn draft_span_key(kind : String, span : MiniSpan) -> String {
  "\{kind}:\{span.start}:\{span.end}"
}

///|
/// Endpoint insertions map outward; the subsequent full-extent match detects
/// lexical merges. Any replacement of the token itself ends its lifetime.
fn draft_map_untouched(span : MiniSpan, edits : Array[TextEdit]) -> MiniSpan? {
  let mut delta = 0
  for edit in edits {
    if edit.from == edit.to {
      guard !(edit.from > span.start && edit.from < span.end) else {
        return None
      }
      if edit.from <= span.start {
        delta += edit.inserted.length()
      }
    } else {
      guard !(edit.from < span.end && edit.to > span.start) else { return None }
      if edit.to <= span.start {
        delta += edit.inserted.length() - (edit.to - edit.from)
      }
    }
  }
  Some({ start: span.start + delta, end: span.end + delta, })
}

///|
/// A literal frame owns its complete content. Even boundary insertions retire
/// it, unlike token mappings that intentionally survive endpoint insertion.
fn draft_map_untouched_literal(
  span : MiniSpan,
  edits : Array[TextEdit],
) -> MiniSpan? {
  let mut delta = 0
  for edit in edits {
    if edit.from == edit.to {
      guard !(edit.from >= span.start && edit.from <= span.end) else {
        return None
      }
      if edit.from < span.start {
        delta += edit.inserted.length()
      }
    } else {
      guard !(edit.from < span.end && edit.to > span.start) else { return None }
      if edit.to <= span.start {
        delta += edit.inserted.length() - (edit.to - edit.from)
      }
    }
  }
  Some({ start: span.start + delta, end: span.end + delta, })
}

///|
fn SourceMap::advance(
  self : SourceMap,
  facts : SourceRecognition,
  edits : Array[TextEdit],
) -> SourceMap raise DraftEditError {
  let old_atoms : Map[String, LiveAtom] = Map([])
  let old_literals : Map[String, LiveLiteral] = Map([])
  let old_definitions : Map[String, LiveDefinition] = Map([])
  let old_references : Map[String, LiveReference] = Map([])
  for atom in self.atoms {
    if draft_map_untouched(atom.span, edits) is Some(span) {
      old_atoms[draft_span_key(atom.kind, span)] = atom
    }
  }
  for literal in self.literals {
    if draft_map_untouched_literal(literal.span, edits) is Some(span) {
      old_literals[draft_span_key(literal.kind, span)] = literal
    }
  }
  for definition in self.definitions {
    if draft_map_untouched(definition.span, edits) is Some(span) {
      old_definitions[draft_span_key(definition.name, span)] = definition
    }
  }
  for reference in self.references {
    if draft_map_untouched(reference.span, edits) is Some(span) {
      old_references[draft_span_key(reference.name, span)] = reference
    }
  }
  let counter = Ref(self.serial)
  let atoms : Array[LiveAtom] = []
  for fact in facts.atoms {
    let id = match old_atoms.get(draft_span_key(fact.kind, fact.span)) {
      Some(old) => old.id
      None =>
        @identity.SourceAtomId::SourceAtomId(
          self.epoch,
          next_draft_serial(counter),
        ) catch {
          _ => raise IdentityExhausted
        }
    }
    atoms.push(LiveAtom(id, fact.kind, fact.span))
  }
  let literals : Array[LiveLiteral] = []
  for fact in facts.literals {
    let id = match old_literals.get(draft_span_key(fact.kind, fact.span)) {
      Some(old) => old.id
      None =>
        @identity.SourceFrameId::SourceFrameId(
          self.epoch,
          next_draft_serial(counter),
        ) catch {
          _ => raise IdentityExhausted
        }
    }
    literals.push(LiveLiteral(id, fact.kind, fact.span))
  }
  let definitions : Array[LiveDefinition] = []
  for fact in facts.definitions {
    let id = match old_definitions.get(draft_span_key(fact.name, fact.span)) {
      Some(old) => old.id
      None =>
        @identity.DefinitionId::DefinitionId(
          self.epoch,
          next_draft_serial(counter),
        ) catch {
          _ => raise IdentityExhausted
        }
    }
    definitions.push(LiveDefinition(id, fact))
  }
  let references : Array[LiveReference] = []
  for fact in facts.references {
    let old = old_references.get(draft_span_key(fact.name, fact.span))
    let id = match old {
      Some(old) => old.id
      None =>
        @identity.ReferenceId::ReferenceId(
          self.epoch,
          next_draft_serial(counter),
        ) catch {
          _ => raise IdentityExhausted
        }
    }
    let target = unique_definition(
      definitions
      .iter()
      .filter(definition => {
        definition.name == fact.name &&
        definition.visible_after <= fact.span.start
      }),
      fact.opaque_scope,
    )
    let binding = match target {
      Err(reason) => Unresolved(reason)
      Ok(target) => {
        let preserved = match old {
          Some({ binding: Bound(binding, definition), .. }) if definition ==
            target.id => Some(binding)
          _ => None
        }
        let binding = match preserved {
          Some(binding) => binding
          None =>
            @identity.ReferenceBindingId::ReferenceBindingId(
              self.epoch,
              next_draft_serial(counter),
            ) catch {
              _ => raise IdentityExhausted
            }
        }
        Bound(binding, target.id)
      }
    }
    references.push(LiveReference(id, fact, binding))
  }
  SourceMap(self.epoch, counter.val, atoms, literals, definitions, references)
}

///|
fn SourceMap::atom_at(
  self : SourceMap,
  kind : String,
  start : Int32,
  end : Int32,
) -> @identity.SourceAtomId? {
  for atom in self.atoms {
    if atom.kind == kind && atom.span.start == start && atom.span.end == end {
      return Some(atom.id)
    }
  }
  None
}

///|
fn SourceMap::frame_at(
  self : SourceMap,
  content_from : Int32,
  content_to : Int32,
) -> @identity.SourceFrameId? {
  for literal in self.literals {
    if literal.span.start == content_from && literal.span.end == content_to {
      return Some(literal.id)
    }
  }
  None
}

///|
fn SourceMap::frame_range(self : SourceMap, serial : Int64) -> SourceRange? {
  for literal in self.literals {
    if literal.id.serial() == serial {
      return Some(SourceRange(literal.span))
    }
  }
  None
}

///|
fn SourceMap::resolve_reference(
  self : SourceMap,
  start : Int32,
  end : Int32,
  definition_span : MiniSpan,
  definition : ScoreDoc,
) -> @pattern.ResolvedReference[@score.ScoreEvent] raise SourceProblem {
  for reference in self.references {
    if reference.span.start == start && reference.span.end == end {
      let (binding, target) = match reference.binding {
        Bound(binding, target) => (binding, target)
        Unresolved(reason) => {
          let message = match reason {
            UndefinedName => "undefined target"
            DuplicateName => "duplicate target"
            OpaqueScope => "opaque preceding scope"
          }
          raise Internal("exact reference at \{start}: \{message}")
        }
      }
      for declared in self.definitions {
        if declared.id == target &&
          declared.span.start == definition_span.start &&
          declared.span.end == definition_span.end {
          return @pattern.ResolvedReference::ResolvedReference(
            definition~,
            definition_id=target,
            reference=reference.id,
            binding~,
          ) catch {
            _ => raise Internal("exact reference epoch mismatch at \{start}")
          }
        }
      }
    }
  }
  raise Internal("missing exact reference witness at \{start}")
}

///|
/// Frozen authoring input: text, its catalog, Draft version, and the source map its
/// events take their origins from. It contains no runtime closure or
/// serialized AST.
pub struct PlaybackInput {
  priv input : String
  priv catalog : @sound.Catalog
  priv at : DraftVersion
  priv sources : SourceMap
}

///|
fn PlaybackInput::PlaybackInput(
  input : String,
  at : DraftVersion,
  sources : SourceMap,
  catalog : @sound.Catalog,
) -> PlaybackInput {
  { input, at, sources, catalog, }
}

///|
/// `input` as a Draft with no history would prepare it, for a caller that
/// keeps no Draft. Its events carry origins in `input`, in an epoch no Draft
/// takes, so no Draft locates them. Problems in the source are reported by
/// `compile`.
pub fn PlaybackInput::text(
  input : String,
  catalog~ : @sound.Catalog = @sound.Catalog::standard(),
) -> PlaybackInput raise DraftEditError {
  let (at, _, sources) = fresh_sources(input, next_text_epoch(), catalog)
  PlaybackInput(input, at, sources, catalog)
}

///|
/// What a compiled input plays: a tracked pattern, or a song of tracked
/// sections and whether it repeats.
pub(all) enum CompiledMaterial {
  Pattern(@pattern.TrackedPatternSnapshot[@score.ScoreEvent])
  Song(@song.Song[@pattern.TrackedPatternSnapshot[@score.ScoreEvent]], Bool)
}

///|
/// What this frozen input plays for a player querying at most `window` per
/// block, independently of any subsequent Draft edits: it is refused when
/// that player cannot afford it.
pub fn PlaybackInput::playable_within(
  self : PlaybackInput,
  window : @pattern.QueryWindow,
) -> Playable raise SourceProblem {
  parse_source(self.input, origins=self.sources, catalog=self.catalog).admit(
    window,
  ).playable
}

///|
/// What an admitted input plays: a pattern looping forever, or a song of
/// tracked sections and whether it repeats.
pub enum AdmittedMaterial {
  Loop(@pattern.LoopingPattern[@score.ScoreEvent, @pattern.EventOrigin])
  Song(@song.Song[@pattern.TrackedPatternSnapshot[@score.ScoreEvent]], Bool)
}

///|
/// Material a player querying at most `window` per block can afford, the
/// tempo its source declares, and the outline of its song parts.
pub struct Playable {
  catalog : @sound.Catalog
  priv material : AdmittedMaterial
  priv bpm : Double
  priv delay : DelayConfig
  priv master : MasterConfig
  priv window : @pattern.QueryWindow
  priv outline : Array[PartOutline]
  priv solo_sources : SoloSources?
  priv warnings : Array[SourceWarning]
}

///|
pub fn Playable::material(self : Playable) -> AdmittedMaterial {
  self.material
}

///|
pub fn Playable::bpm(self : Playable) -> Double {
  self.bpm
}

///|
pub fn Playable::delay(self : Playable) -> DelayConfig {
  self.delay
}

///|
pub fn Playable::master(self : Playable) -> MasterConfig {
  self.master
}

///|
pub fn Playable::window(self : Playable) -> @pattern.QueryWindow {
  self.window
}

///|
/// A song's authored parts in declaration order, followed by generated fills.
/// A pattern has none.
pub fn Playable::outline(self : Playable) -> Array[PartOutline] {
  self.outline
}

///|
/// Advisory notices found while reading the score, in source order.
pub fn Playable::warnings(self : Playable) -> Array[SourceWarning] {
  self.warnings.copy()
}

///|
/// Lower this frozen input without asking what a player could afford, for
/// callers that inspect its material instead of playing it.
pub fn PlaybackInput::lower(
  self : PlaybackInput,
) -> CompiledMaterial raise SourceProblem {
  parse_source(self.input, origins=self.sources, catalog=self.catalog).lower()
}

///|
/// The tracked material this source plays.
fn PlaySource::lower(self : PlaySource) -> CompiledMaterial raise SourceProblem {
  match self.body() {
    Pattern(doc) => {
      check_doc_lowerable(doc, self.layers)
      Pattern(doc.lower_tracked() catch { error => raise lowering(error) })
    }
    Arrangement(song, repeat) =>
      Song(
        song.map(doc => {
          check_doc_lowerable(doc, self.layers)
          doc.lower_tracked() catch {
            error => raise lowering(error)
          }
        }),
        repeat,
      )
  }
}

///|
/// The parser rejects every source it cannot lower, so a lowering failure is
/// a compiler bug.
fn lowering(error : @pattern.PatternDocError) -> SourceProblem {
  let message = match error {
    MissingNode(id) => "missing node \{id}"
    DuplicateNodeId(id) => "duplicate node \{id}"
    EmptyPatternDocs => "empty document list"
    MissingAtomOrigin(id) => "missing atom origin \{id.value()}"
    MissingReferenceBinding(id) => "missing reference binding \{id.value()}"
    UnsupportedControl(id) => "unsupported control provider \{id.value()}"
  }
  Internal("lowering: \{message}")
}

///|
/// Single owner of current text, causal source lifetimes and bounded parse state.
/// Playback acceptance and run eligibility belong to the caller, not this owner.
pub struct Draft {
  priv mut input : String
  priv mut catalog : @sound.Catalog
  priv mut at : DraftVersion
  priv mut mode : MiniSourceMode?
  priv mut sources : SourceMap
  /// What the current text means, for the player once that is known.
  priv mut analysis : DraftAnalysis
}

///|
/// Whether a player is known decides what the text is analysed for. Once a
/// player is known it stays known across edits and resets.
priv enum DraftAnalysis {
  /// No player is known yet, so the text is only parsed.
  Unchecked(DraftParse)
  /// The text is checked for the player querying at most the window.
  Checked(@pattern.QueryWindow, DraftVerdict)
}

///|
priv enum DraftParse {
  Unparsable(DraftDiagnostic)
  Parsed(PlaySource)
}

///|
/// What the text means for a known player.
priv enum DraftVerdict {
  /// The text does not parse.
  Unparsable(DraftDiagnostic)
  /// It parses, but the player cannot afford it.
  TooCostly(PlaySource, DraftDiagnostic)
  /// It parses and the player can afford it.
  Affordable(AdmittedSource)
}

///|
fn DraftAnalysis::diagnostic(self : DraftAnalysis) -> DraftDiagnostic? {
  match self {
    Unchecked(Unparsable(diagnostic))
    | Checked(_, Unparsable(diagnostic))
    | Checked(_, TooCostly(_, diagnostic)) => Some(diagnostic)
    Unchecked(Parsed(_)) | Checked(_, Affordable(_)) => None
  }
}

///|
fn DraftAnalysis::query_window(self : DraftAnalysis) -> @pattern.QueryWindow? {
  match self {
    Unchecked(_) => None
    Checked(window, _) => Some(window)
  }
}

///|
/// The parse the analysis was made from, so a new player can check it.
fn DraftAnalysis::parse(self : DraftAnalysis) -> DraftParse {
  match self {
    Unchecked(parse) => parse
    Checked(_, Unparsable(diagnostic)) => Unparsable(diagnostic)
    Checked(_, TooCostly(source, _)) | Checked(_, Affordable({ source, .. })) =>
      Parsed(source)
  }
}

///|
fn draft_recognize(
  input : String,
  catalog : @sound.Catalog,
) -> SourceRecognition? {
  if input.length() > DRAFT_SOURCE_LIMIT {
    None
  } else {
    Some(recognize_mini_source(input, catalog~))
  }
}

///|
fn draft_tracking(
  facts : SourceRecognition?,
  previous : MiniSourceMode?,
) -> MiniSourceMode? {
  match facts {
    None => None
    Some({ mode: Some(mode), .. }) => Some(mode)
    Some({ mode: None, .. }) =>
      if previous == Some(Song) {
        Some(Song)
      } else {
        Some(Pattern)
      }
  }
}

///|
fn draft_parse(
  input : String,
  at : DraftVersion,
  sources : SourceMap,
  catalog : @sound.Catalog,
) -> DraftParse {
  // Text too long to track is too long to parse, which refuses it.
  try parse_source(input, origins=sources, catalog~) catch {
    problem => Unparsable(DraftDiagnostic(at, problem))
  } noraise {
    source => Parsed(source)
  }
}

///|
/// What `parse` means for the player with `query_window`, if one is known:
/// every problem the author can cause, decided while editing so that preparing
/// playback never finds a new one. Exact lowering is not repeated here: the
/// parser already rejects every source it cannot lower, so a failure there is
/// a compiler bug that `playable_within` still reports.
fn draft_analysis(
  parse : DraftParse,
  at : DraftVersion,
  query_window : @pattern.QueryWindow?,
) -> DraftAnalysis {
  match query_window {
    None => Unchecked(parse)
    Some(window) => Checked(window, draft_verdict(parse, at, window))
  }
}

///|
fn draft_verdict(
  parse : DraftParse,
  at : DraftVersion,
  window : @pattern.QueryWindow,
) -> DraftVerdict {
  match parse {
    Unparsable(diagnostic) => Unparsable(diagnostic)
    Parsed(source) =>
      try source.admit(window) catch {
        problem => TooCostly(source, DraftDiagnostic(at, problem))
      } noraise {
        admitted => Affordable(admitted)
      }
  }
}

///|
/// Draft checks syntax; `check_playback_within` adds the
/// player's limits once the player is known.
pub fn Draft::Draft(
  input : String,
  catalog~ : @sound.Catalog = @sound.Catalog::standard(),
) -> Draft raise DraftEditError {
  Draft::starting_with(input, None, catalog)
}

///|
/// A new version, tracking mode and source map in `epoch` for `input`.
fn fresh_sources(
  input : String,
  epoch : @identity.SourceEpoch,
  catalog : @sound.Catalog,
) -> (DraftVersion, MiniSourceMode?, SourceMap) raise DraftEditError {
  let facts = draft_recognize(input, catalog)
  let mode = draft_tracking(facts, Some(Pattern))
  let empty = SourceMap::empty(epoch)
  let sources = match facts {
    Some(facts) => empty.advance(facts, [])
    None => empty
  }
  (DraftVersion(epoch, 0L), mode, sources)
}

///|
fn Draft::starting_with(
  input : String,
  query_window : @pattern.QueryWindow?,
  catalog : @sound.Catalog,
) -> Draft raise DraftEditError {
  let (at, mode, sources) = fresh_sources(input, next_draft_epoch(), catalog)
  let analysis = draft_analysis(
    draft_parse(input, at, sources, catalog),
    at,
    query_window,
  )
  { input, at, mode, sources, analysis, catalog, }
}

///|
pub fn Draft::state(self : Draft) -> DraftState {
  DraftState(self.input, self.at, self.analysis.diagnostic(), self.warnings())
}

///|
/// Advisory notices found in the current text, in source order; empty when
/// the text does not parse.
pub fn Draft::warnings(self : Draft) -> Array[SourceWarning] {
  match self.analysis.parse() {
    Parsed(source) => source.warnings.copy()
    Unparsable(_) => []
  }
}

///|
/// From now on, also reject what a player querying at most `window` would
/// refuse, and give what this text plays for that player. The text is checked
/// again but keeps its version, as it is unchanged.
pub fn Draft::check_playback_within(
  self : Draft,
  window : @pattern.QueryWindow,
) -> Result[Playable, DraftDiagnostic] {
  let verdict = draft_verdict(self.analysis.parse(), self.at, window)
  self.analysis = Checked(window, verdict)
  match verdict {
    Unparsable(diagnostic) | TooCostly(_, diagnostic) => Err(diagnostic)
    Affordable({ playable, .. }) => Ok(playable)
  }
}

///|
fn draft_utf16_boundary(text : String, offset : Int32) -> Bool {
  guard offset > 0 && offset < text.length() else { return true }
  let before = text[offset - 1].to_int()
  let after = text[offset].to_int()
  !(before >= 0xD800 && before <= 0xDBFF && after >= 0xDC00 && after <= 0xDFFF)
}

///|
fn draft_validate_edits(
  text : String,
  edits : Array[TextEdit],
) -> Array[TextEdit] raise DraftEditError {
  let active : Array[TextEdit] = []
  let mut previous_end = 0
  let mut size = text.length().to_int64()
  for edit in edits {
    guard edit.from >= previous_end &&
      edit.from <= edit.to &&
      edit.to <= text.length() else {
      raise InvalidEdit(
        "edits must be sorted, non-overlapping, in-range old-document ranges",
      )
    }
    guard draft_utf16_boundary(text, edit.from) &&
      draft_utf16_boundary(text, edit.to) else {
      raise InvalidEdit("edit boundary splits a UTF-16 surrogate pair")
    }
    previous_end = edit.to
    size = size +
      edit.inserted.length().to_int64() -
      (edit.to - edit.from).to_int64()
    if edit.from != edit.to || !edit.inserted.is_empty() {
      active.push(edit)
    }
  }
  guard size <= 2147483647L else {
    raise InvalidEdit("edited text length overflows Int")
  }
  active
}

///|
fn draft_apply_edits(text : String, edits : Array[TextEdit]) -> String {
  let output = StringBuilder()
  let mut offset = 0
  for edit in edits {
    output.write_stringview(text[offset:edit.from])
    output.write_string(edit.inserted)
    offset = edit.to
  }
  output.write_stringview(text[offset:])
  output.to_string()
}

///|
fn Draft::advance(
  self : Draft,
  input : String,
  edits : Array[TextEdit],
  catalog : @sound.Catalog,
) -> DraftState raise DraftEditError {
  guard self.at.revision < DRAFT_IDENTITY_MAX else { raise IdentityExhausted }
  let facts = draft_recognize(input, catalog)
  let mode = draft_tracking(facts, self.mode)
  let baseline = if mode == self.mode {
    self.sources
  } else {
    SourceMap::empty(next_draft_epoch())
  }
  let sources = match facts {
    Some(facts) => baseline.advance(facts, edits)
    None => baseline
  }
  let at = DraftVersion(self.at.epoch, self.at.revision + 1L)
  let analysis = draft_analysis(
    draft_parse(input, at, sources, catalog),
    at,
    self.analysis.query_window(),
  )
  // Commit only after all validation and checked identity allocation succeeded.
  self.input = input
  self.catalog = catalog
  self.at = at
  self.mode = mode
  self.sources = sources
  self.analysis = analysis
  self.state()
}

///|
pub fn Draft::edit(
  self : Draft,
  transaction : EditTransaction,
) -> Result[DraftState, DraftEditError] {
  guard transaction.base == self.at else { return Err(WrongBase) }
  try {
    let edits = draft_validate_edits(self.input, transaction.edits)
    guard !edits.is_empty() else { return Ok(self.state()) }
    Ok(self.advance(draft_apply_edits(self.input, edits), edits, self.catalog))
  } catch {
    error => Err(error)
  }
}

///|
pub fn Draft::catalog(self : Draft) -> @sound.Catalog {
  self.catalog
}

///|
/// New names can reveal atoms in a damaged literal. Recognize the unchanged
/// text again, preserving the identities of already represented origins.
pub fn Draft::extend_catalog(
  self : Draft,
  next : @sound.Catalog,
) -> Result[DraftState, DraftEditError] {
  guard next.extends_layout(self.catalog) else {
    return Err(InvalidEdit("sample catalog must extend the current layout"))
  }
  if next.samples().length() == self.catalog.samples().length() {
    return Ok(self.state())
  }
  Ok(self.advance(self.input, [], next)) catch {
    error => Err(error)
  }
}

///|
/// A replacement document explicitly ends every prior source lifetime.
pub fn Draft::reset(
  self : Draft,
  input : String,
) -> Result[DraftState, DraftEditError] {
  try
    Draft::starting_with(input, self.analysis.query_window(), self.catalog)
  catch {
    error => Err(error)
  } noraise {
    fresh => {
      self.input = fresh.input
      self.at = fresh.at
      self.mode = fresh.mode
      self.sources = fresh.sources
      self.analysis = fresh.analysis
      Ok(self.state())
    }
  }
}

///|
pub fn Draft::prepare_playback(
  self : Draft,
) -> Result[PlaybackInput, DraftDiagnostic] {
  match self.analysis.diagnostic() {
    Some(diagnostic) => Err(diagnostic)
    None => Ok(PlaybackInput(self.input, self.at, self.sources, self.catalog))
  }
}

///|
/// Locate every immutable binding in an origin's path, never a partial path.
pub fn Draft::locate_origin(
  self : Draft,
  origin : @pattern.EventOrigin,
) -> OriginLocation {
  guard self.mode is Some(_) && origin.atom().epoch() == self.sources.epoch else {
    return Unavailable(SourceReset)
  }
  let mut atom_span : MiniSpan? = None
  for atom in self.sources.atoms {
    if atom.id == origin.atom() {
      atom_span = Some(atom.span)
      break
    }
  }
  guard atom_span is Some(span) else { return Unavailable(AtomRetired) }
  let reference_ranges : Array[SourceRange] = []
  for edge in origin.bindings() {
    let mut found = false
    for reference in self.sources.references {
      if reference.id == edge.reference() {
        if reference.binding is Bound(binding, definition) &&
          binding == edge.id() &&
          definition == edge.definition() {
          reference_ranges.push(SourceRange(reference.span))
          found = true
        }
        break
      }
    }
    guard found else { return Unavailable(BrokenReference) }
  }
  Located(SourceRange(span), reference_ranges)
}

///|
/// Checked scalar-wire lookup view over a `Draft`'s current source map.
/// Returned by `Draft::wire_lookup()` for authoring adapters that resolve
/// serialized epoch/serial wire identities back to source ranges.
#valtype
pub struct WireLookup {
  priv draft : Draft
}

///|
/// Return a checked scalar-wire lookup view over this draft's current source map.
pub fn Draft::wire_lookup(self : Draft) -> WireLookup {
  { draft: self, }
}

///|
/// Resolve a serialized onset origin. `path` is flattened as reference,
/// binding, and definition serial triples in outer-to-inner order.
pub fn WireLookup::locate_origin(
  self : WireLookup,
  atom_epoch : Int64,
  atom_serial : Int64,
  path : Array[Int64],
) -> OriginLocation {
  let draft = self.draft
  guard draft.mode is Some(_) && path.length() % 3 == 0 else {
    return Unavailable(SourceReset)
  }
  guard atom_epoch == draft.sources.epoch.serial() else {
    return Unavailable(SourceReset)
  }
  let mut atom_span : MiniSpan? = None
  for atom in draft.sources.atoms {
    if atom.id.serial() == atom_serial {
      atom_span = Some(atom.span)
      break
    }
  }
  guard atom_span is Some(span) else { return Unavailable(AtomRetired) }
  let references : Array[SourceRange] = []
  for index in 0..<(path.length() / 3) {
    let reference_serial = path[index * 3]
    let binding_serial = path[index * 3 + 1]
    let definition_serial = path[index * 3 + 2]
    let mut found = false
    for reference in draft.sources.references {
      if reference.id.serial() == reference_serial {
        if reference.binding is Bound(binding, definition) &&
          binding.serial() == binding_serial &&
          definition.serial() == definition_serial {
          references.push(SourceRange(reference.span))
          found = true
        }
        break
      }
    }
    guard found else { return Unavailable(BrokenReference) }
  }
  Located(SourceRange(span), references)
}

///|
/// Resolve a serialized literal-frame identity only while that exact frame is
/// still present in the current source map.
pub fn WireLookup::locate_frame(
  self : WireLookup,
  frame_epoch : Int64,
  frame_serial : Int64,
) -> SourceRange? {
  let draft = self.draft
  guard draft.mode is Some(_) else { return None }
  guard frame_epoch == draft.sources.epoch.serial() else { return None }
  draft.sources.frame_range(frame_serial)
}

///|
/// Resolve a serialized signal identity only while that exact signal is still
/// present in the current source map; editing a signal's text retires it.
pub fn WireLookup::locate_signal(
  self : WireLookup,
  epoch : Int64,
  serial : Int64,
) -> SourceRange? {
  let draft = self.draft
  guard draft.mode is Some(_) && epoch == draft.sources.epoch.serial() else {
    return None
  }
  for atom in draft.sources.atoms {
    if atom.kind == "signal" && atom.id.serial() == serial {
      return Some(SourceRange(atom.span))
    }
  }
  None
}
