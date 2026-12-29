///|
/// The longest text that is read, in UTF-16 code units.
const MAX_SOURCE_LENGTH : Int32 = 8192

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
struct DraftVersion {
  epoch : @identity.SourceEpoch
  revision : Int64
}

///|
fn DraftVersion::DraftVersion(
  epoch : @identity.SourceEpoch,
  revision : Int64,
) -> DraftVersion {
  { epoch, revision, }
}

///|
/// Half-open UTF-16 source coordinates.
#valtype
#derive(Eq, Debug)
pub struct SourceRange {
  start : Int32
  end : Int32
}

///|
fn SourceRange::SourceRange(span : MiniSpan) -> SourceRange {
  { start: span.start, end: span.end, }
}

///|
/// A replacement in the transaction's old document, not an intermediate text.
struct TextEdit {
  from : Int32
  to : Int32
  inserted : String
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
struct EditTransaction {
  base : DraftVersion
  edits : Array[TextEdit]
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
#derive(Eq, Debug)
pub struct DraftDiagnostic {
  version : DraftVersion
  problem : SourceProblem
}

///|
fn DraftDiagnostic::DraftDiagnostic(
  at : DraftVersion,
  found : SourceProblem,
) -> DraftDiagnostic {
  { version: at, problem: found, }
}

///|
struct DraftState {
  input : String
  at : DraftVersion
  error : DraftDiagnostic?
  advisories : Array[SourceWarning]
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
  Untracked
}

///|
#derive(Eq, Debug)
pub(all) enum OriginLocation {
  Located(SourceRange, Array[SourceRange])
  Unavailable(OriginUnavailable)
}

///|
priv struct LiveAtom {
  id : @identity.SourceAtomId
  kind : String
  span : MiniSpan
  /// Otherwise a mistake elsewhere keeps the parser from it.
  is_read : Bool
}

///|
fn LiveAtom::LiveAtom(
  id : @identity.SourceAtomId,
  kind : String,
  span : MiniSpan,
) -> LiveAtom {
  { id, kind, span, is_read: true, }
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
  /// Those that are read, in the order of the parser, and then those that cannot be.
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
/// The atoms of the score that the text is.
fn SourceMap::read_atoms(self : SourceMap) -> Iter[LiveAtom] {
  self.atoms.iter().filter(atom => atom.is_read)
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
/// What `edits` did not touch, at its place after them.
fn SourceMap::moved(self : SourceMap, edits : Array[TextEdit]) -> SourceMap {
  {
    ..self,
    atoms: self.atoms.filter_map(atom => {
      draft_map_untouched(atom.span, edits).map(span => { ..atom, span, })
    }),
    literals: self.literals.filter_map(literal => {
      draft_map_untouched_literal(literal.span, edits).map(span => {
        ..literal,
        span,
      })
    }),
    definitions: self.definitions.filter_map(definition => {
      draft_map_untouched(definition.span, edits).map(span => {
        ..definition,
        span,
      })
    }),
    references: self.references.filter_map(reference => {
      draft_map_untouched(reference.span, edits).map(span => {
        ..reference,
        span,
      })
    }),
  }
}

///|
/// The facts of a text, each with the identity that it has in the map before, which
/// is already moved.
fn SourceMap::recognized(
  self : SourceMap,
  facts : SourceRecognition,
) -> SourceMap raise DraftEditError {
  let old_atoms = Map::from_iter(
    self.atoms.iter().map(atom => (draft_span_key(atom.kind, atom.span), atom)),
  )
  let old_literals = Map::from_iter(
    self.literals
    .iter()
    .map(literal => (draft_span_key(literal.kind, literal.span), literal)),
  )
  let old_definitions = Map::from_iter(
    self.definitions
    .iter()
    .map(definition => {
      (draft_span_key(definition.name, definition.span), definition)
    }),
  )
  let old_references = Map::from_iter(
    self.references
    .iter()
    .map(reference => {
      (draft_span_key(reference.name, reference.span), reference)
    }),
  )
  let counter = Ref(self.serial)
  let atoms : Array[LiveAtom] = []
  for fact in facts.atoms {
    let key = draft_span_key(fact.kind, fact.span)
    let id = match old_atoms.get(key) {
      Some(old) => {
        old_atoms.remove(key)
        old.id
      }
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
  for atom in old_atoms.values() {
    // It is gone if its text is read as something else.
    let is_gone = facts.literals.any(quotes => quotes.span.contains(atom.span)) ||
      facts.atoms.any(other => {
        other.kind == atom.kind && other.span.contains(atom.span)
      })
    if !is_gone {
      atoms.push({ ..atom, is_read: false, })
    }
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
fn SourceMap::frame_range(self : SourceMap, serial : Int64) -> SourceRange? {
  for literal in self.literals {
    if literal.id.serial == serial {
      return Some(SourceRange(literal.span))
    }
  }
  None
}

///|
/// Frozen authoring input: the text of a score, its catalog, Draft version, and the source map its
/// events take their origins from. It contains no runtime closure or
/// serialized AST.
struct PlaybackInput {
  input : String
  catalog : @sound.Catalog
  at : DraftVersion
  sources : SourceMap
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
/// Compile this frozen input into a `ScoreProgram` for `ScoreVM` inspection
/// without asking what a player could afford.
pub fn PlaybackInput::compile_program(
  self : PlaybackInput,
) -> @score.ScoreProgram raise SourceProblem {
  parse_source(self.input, origins=self.sources, catalog=self.catalog).compile_program()
}

///|
fn ParsedSource::compile_program(
  self : ParsedSource,
) -> @score.ScoreProgram raise SourceProblem {
  let anchors = self.anchors
  match self.body() {
    Pattern(expr) => {
      check_expr_compilable(expr, self.info.sources, anchors?)
      self.construction.require_compilable()
      @score.ScoreProgram::compile_expr(expr, anchors?) catch {
        error => raise OverLimit(VmBudget(error))
      }
    }
    Arrangement(song, repeat) => {
      for occurrence in song.occurrences() {
        for layer in occurrence.section.layers() {
          check_expr_compilable(layer.content, self.info.sources, anchors?)
        }
      }
      self.construction.require_compilable()
      let sections : Array[@score.SongSection] = []
      for occurrence in song.occurrences() {
        let span = occurrence.span
        for layer in occurrence.section.layers() {
          sections.push(
            @score.SongSection::from_expr(
              start=span.start,
              end=span.end,
              root=layer.content,
            ),
          )
        }
      }
      @score.ScoreProgram::compile_song(
        sections[:],
        duration=song.duration(),
        repeat~,
        anchors?,
      ) catch {
        error => raise OverLimit(VmBudget(error))
      }
    }
  }
}

///|
/// Single owner of current text, causal source lifetimes and bounded parse state.
/// Playback acceptance and run eligibility belong to the caller, not this owner.
struct Draft {
  mut input : String
  mut heading : LiveHeading
  mut at : DraftVersion
  mut mode : MiniSourceMode?
  mut sources : SourceMap
  /// What the current text means, for the player once that is known.
  mut analysis : DraftAnalysis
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
  Parsed(ParsedSource)
}

///|
/// What the text means for a known player.
priv enum DraftVerdict {
  /// The text does not parse.
  Unparsable(DraftDiagnostic)
  /// It parses, but the player cannot afford it.
  TooCostly(ParsedSource, DraftDiagnostic)
  /// It parses and the player can afford what it spends.
  Affordable(ParsedSource, Array[Spending])
}

///|
fn DraftAnalysis::diagnostic(self : DraftAnalysis) -> DraftDiagnostic? {
  match self {
    Unchecked(Unparsable(diagnostic))
    | Checked(_, Unparsable(diagnostic))
    | Checked(_, TooCostly(_, diagnostic)) => Some(diagnostic)
    Unchecked(Parsed(_)) | Checked(_, Affordable(_, _)) => None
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
    Checked(_, TooCostly(source, _)) | Checked(_, Affordable(source, _)) =>
      Parsed(source)
  }
}

///|
fn draft_recognize(
  input : String,
  catalog : @sound.Catalog,
) -> SourceRecognition? {
  if input.length() > MAX_SOURCE_LENGTH {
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
  score : String,
  at : DraftVersion,
  sources : SourceMap,
  catalog : @sound.Catalog,
) -> DraftParse {
  // Text too long to track is too long to parse, which refuses it.
  try parse_source(score, origins=sources, catalog~) catch {
    problem => Unparsable(DraftDiagnostic(at, problem))
  } noraise {
    source => Parsed(source)
  }
}

///|
/// What `parse` means for the player with `query_window`, if one is known:
/// every problem the author can cause, decided while editing so that preparing
/// playback never finds a new one. Exact lowering is not repeated here:
/// admission checks cost, construction limits, and loopability directly on
/// `PatternExpr`, so a lowering failure later is a compiler bug.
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
        spendings => Affordable(source, spendings)
      }
  }
}

///|
/// Draft checks syntax; `check_playback_within` adds the
/// player's limits once the player is known. `heading` reads what stands above the
/// score, for the same `catalog`. Without it, the text is all score.
pub fn Draft::Draft(
  input : String,
  catalog~ : @sound.Catalog = @sound.Catalog::standard(),
  heading~ : ReadHeading = (_, catalog) => { score_at: 0, catalog, },
) -> Draft raise DraftEditError {
  Draft::starting_with(input, None, LiveHeading(catalog, heading))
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
    Some(facts) => empty.recognized(facts)
    None => empty
  }
  (DraftVersion(epoch, 0L), mode, sources)
}

///|
fn Draft::starting_with(
  input : String,
  query_window : @pattern.QueryWindow?,
  unread : LiveHeading,
) -> Draft raise DraftEditError {
  let epoch = next_draft_epoch()
  let (heading, at, mode, sources, parse) = try unread.advance(input) catch {
    problem => {
      let at = DraftVersion(epoch, 0L)
      let parse = DraftParse::Unparsable(DraftDiagnostic(at, problem))
      (unread, at, None, SourceMap::empty(epoch), parse)
    }
  } noraise {
    heading => {
      let score = heading.score_in(input)
      let (at, mode, sources) = fresh_sources(score, epoch, heading.catalog)
      let parse = draft_parse(score, at, sources, heading.catalog)
      (heading, at, mode, sources, parse)
    }
  }
  let analysis = draft_analysis(parse, at, query_window)
  { input, heading, at, mode, sources, analysis, }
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
    Parsed(source) => source.info.warnings.copy()
    Unparsable(_) => []
  }
}

///|
/// A score that a player can afford, as far as its text decides.
pub struct Playable {
  info : ScoreInfo
  /// What the text spends of the budgets that decided it.
  spendings : Array[Spending]
}

///|
/// Check the document's costs and entry periods for this query window.
/// Future edits keep that window. Only compiling for a concrete player
/// can verify its exact phase grid and voice bindings.
pub fn Draft::check_playback_within(
  self : Draft,
  window : @pattern.QueryWindow,
) -> Result[Playable, DraftDiagnostic] {
  let verdict = draft_verdict(self.analysis.parse(), self.at, window)
  self.analysis = Checked(window, verdict)
  match verdict {
    Unparsable(diagnostic) | TooCostly(_, diagnostic) => Err(diagnostic)
    Affordable(source, spendings) =>
      Ok({
        info: source.info,
        spendings: [
          Spending::counted(TextLength, self.input.length(), MAX_SOURCE_LENGTH),
          ..spendings,
        ],
      })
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
/// While something is wrong above the score, nobody knows where that begins. It is not
/// read, and all that is known of it moves with the edits.
fn Draft::advance(
  self : Draft,
  input : String,
  edits : Array[TextEdit],
  given : @sound.Catalog,
) -> DraftState raise DraftEditError {
  guard self.at.revision < DRAFT_IDENTITY_MAX else { raise IdentityExhausted }
  let at = DraftVersion(self.at.epoch, self.at.revision + 1L)
  let unread = { ..self.heading, given, }
  let moved = self.sources.moved(edits)
  let (heading, mode, sources, parse) = try unread.advance(input) catch {
    problem => {
      let parse = DraftParse::Unparsable(DraftDiagnostic(at, problem))
      (unread, self.mode, moved, parse)
    }
  } noraise {
    heading => {
      let score = heading.score_in(input)
      let facts = draft_recognize(score, heading.catalog)
      let mode = draft_tracking(facts, self.mode)
      let baseline = if mode == self.mode {
        moved
      } else {
        SourceMap::empty(next_draft_epoch())
      }
      let sources = match facts {
        Some(facts) => baseline.recognized(facts)
        None => baseline
      }
      let parse = draft_parse(score, at, sources, heading.catalog)
      (heading, mode, sources, parse)
    }
  }
  let analysis = draft_analysis(parse, at, self.analysis.query_window())
  // Commit only after all validation and checked identity allocation succeeded.
  self.input = input
  self.heading = heading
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
    Ok(
      self.advance(
        draft_apply_edits(self.input, edits),
        edits,
        self.heading.given,
      ),
    )
  } catch {
    error => Err(error)
  }
}

///|
/// The catalog that was given, without the names of the heading.
pub fn Draft::catalog(self : Draft) -> @sound.Catalog {
  self.heading.given
}

///|
/// What stands above the score. While that has a mistake, what it was before.
pub fn Draft::above(self : Draft) -> String {
  self.heading.text
}

///|
/// New names can reveal atoms in a damaged literal. Recognize the unchanged
/// text again, preserving the identities of already represented origins.
pub fn Draft::extend_catalog(
  self : Draft,
  next : @sound.Catalog,
) -> Result[DraftState, DraftEditError] {
  let given = self.heading.given
  guard next.extends_layout(given) else {
    return Err(InvalidEdit("sample catalog must extend the current layout"))
  }
  if next.samples().length() == given.samples().length() &&
    next.instruments().length() == given.instruments().length() {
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
    Draft::starting_with(
      input,
      self.analysis.query_window(),
      LiveHeading(self.heading.given, self.heading.read),
    )
  catch {
    error => Err(error)
  } noraise {
    fresh => {
      self.input = fresh.input
      self.heading = fresh.heading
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
    None => {
      let score = self.heading.score_in(self.input)
      Ok(PlaybackInput(score, self.at, self.sources, self.heading.catalog))
    }
  }
}

///|
fn Draft::locate_origin_serials(
  self : Draft,
  atom_epoch : Int64,
  atom_serial : Int64,
  edge_count : Int32,
  edge_at : (Int32) -> (Int64, Int64, Int64)?,
) -> OriginLocation {
  guard self.mode is Some(_) && atom_epoch == self.sources.epoch.serial else {
    return Unavailable(SourceReset)
  }
  let mut atom_span : MiniSpan? = None
  for atom in self.sources.atoms {
    if atom.id.serial == atom_serial {
      atom_span = Some(atom.span)
      break
    }
  }
  guard atom_span is Some(span) else { return Unavailable(AtomRetired) }
  let references : Array[SourceRange] = []
  for index in 0..<edge_count {
    guard edge_at(index)
      is Some((reference_serial, binding_serial, definition_serial)) else {
      return Unavailable(BrokenReference)
    }
    let mut found = false
    for reference in self.sources.references {
      if reference.id.serial == reference_serial {
        if reference.binding is Bound(binding, definition) &&
          binding.serial == binding_serial &&
          definition.serial == definition_serial {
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
/// Locate every immutable binding in an evaluated event's origin path, never a partial path.
pub fn Draft::locate_origin(
  self : Draft,
  event : @score.EvaluatedEvent,
) -> OriginLocation {
  guard event.atom is Some(atom) else { return Unavailable(Untracked) }
  self.locate_origin_serials(
    atom.epoch.serial,
    atom.serial,
    event.references.length(),
    index => {
      event.references[index].binding.map(b => {
        (b.reference.serial, b.binding.serial, b.definition.serial)
      })
    },
  )
}

///|
/// Checked scalar-wire lookup view over a `Draft`'s current source map.
/// Returned by `Draft::wire_lookup()` for authoring adapters that resolve
/// serialized epoch/serial wire identities back to source ranges.
#valtype
struct WireLookup {
  draft : Draft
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
  guard path.length() % 3 == 0 else { return Unavailable(SourceReset) }
  self.draft.locate_origin_serials(atom_epoch, atom_serial, path.length() / 3, index => {
    Some((path[index * 3], path[index * 3 + 1], path[index * 3 + 2]))
  })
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
  guard frame_epoch == draft.sources.epoch.serial else { return None }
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
  guard draft.mode is Some(_) && epoch == draft.sources.epoch.serial else {
    return None
  }
  for atom in draft.sources.atoms {
    if atom.kind == "signal" && atom.id.serial == serial {
      return Some(SourceRange(atom.span))
    }
  }
  None
}
