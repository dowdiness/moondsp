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
/// Canonical transport value for correlating a draft submission with its receipt.
pub impl ToJson for DraftVersion with fn to_json(self) {
  [Json(self.epoch.serial.to_double()), Json(self.revision.to_double())]
}

///|
pub extend DraftVersion with ToJson::{to_json}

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
/// What a fact of the text is found by after an edit.
fn MiniSpan::key(self : MiniSpan, kind : String) -> String {
  "\{kind}:\{self.start}:\{self.end}"
}

///|
/// Where a token stands after `edits`, or `None` if they touch it.
/// Endpoint insertions map outward; the subsequent full-extent match detects
/// lexical merges. Any replacement of the token itself ends its lifetime.
fn MiniSpan::moved_token(self : MiniSpan, edits : Array[TextEdit]) -> MiniSpan? {
  let mut delta = 0
  for edit in edits {
    if edit.from == edit.to {
      guard !(edit.from > self.start && edit.from < self.end) else {
        return None
      }
      if edit.from <= self.start {
        delta += edit.inserted.length()
      }
    } else {
      guard !(edit.from < self.end && edit.to > self.start) else { return None }
      if edit.to <= self.start {
        delta += edit.inserted.length() - (edit.to - edit.from)
      }
    }
  }
  Some({ start: self.start + delta, end: self.end + delta, })
}

///|
/// Where a literal stands after `edits`, or `None` if they touch it.
/// A literal frame owns its complete content. Even boundary insertions retire
/// it, unlike token mappings that intentionally survive endpoint insertion.
fn MiniSpan::moved_literal(
  self : MiniSpan,
  edits : Array[TextEdit],
) -> MiniSpan? {
  let mut delta = 0
  for edit in edits {
    if edit.from == edit.to {
      guard !(edit.from >= self.start && edit.from <= self.end) else {
        return None
      }
      if edit.from < self.start {
        delta += edit.inserted.length()
      }
    } else {
      guard !(edit.from < self.end && edit.to > self.start) else { return None }
      if edit.to <= self.start {
        delta += edit.inserted.length() - (edit.to - edit.from)
      }
    }
  }
  Some({ start: self.start + delta, end: self.end + delta, })
}

///|
/// What `edits` did not touch, at its place after them.
fn SourceMap::moved(self : SourceMap, edits : Array[TextEdit]) -> SourceMap {
  {
    ..self,
    atoms: self.atoms.filter_map(atom => {
      atom.span.moved_token(edits).map(span => { ..atom, span, })
    }),
    literals: self.literals.filter_map(literal => {
      literal.span.moved_literal(edits).map(span => { ..literal, span, })
    }),
    definitions: self.definitions.filter_map(definition => {
      definition.span.moved_token(edits).map(span => { ..definition, span, })
    }),
    references: self.references.filter_map(reference => {
      reference.span.moved_token(edits).map(span => { ..reference, span, })
    }),
  }
}

///|
/// The facts of a text, each with the identity that it has in the map before, which
/// is already moved, or else a new one.
fn SourceMap::recognized(
  self : SourceMap,
  facts : SourceRecognition,
) -> SourceMap raise DraftEditError {
  let mut serial = self.serial
  let sources = self.identified(facts, next=() => {
    guard serial < DRAFT_IDENTITY_MAX else { return None }
    serial += 1L
    Some(serial)
  })
  { ..sources, serial, }
}

///|
/// The same, where `next` numbers those that the map before does not have, in the
/// order of `SourceMap::serials`.
fn SourceMap::identified(
  self : SourceMap,
  facts : SourceRecognition,
  next~ : () -> Int64?,
) -> SourceMap raise DraftEditError {
  let next_serial = () => {
    guard next() is Some(serial) else { raise IdentityExhausted }
    serial
  }
  let old_atoms = Map::from_iter(
    self.atoms.iter().map(atom => (atom.span.key(atom.kind), atom)),
  )
  let old_literals = Map::from_iter(
    self.literals
    .iter()
    .map(literal => (literal.span.key(literal.kind), literal)),
  )
  let old_definitions = Map::from_iter(
    self.definitions
    .iter()
    .map(definition => (definition.span.key(definition.name), definition)),
  )
  let old_references = Map::from_iter(
    self.references
    .iter()
    .map(reference => (reference.span.key(reference.name), reference)),
  )
  let atoms : Array[LiveAtom] = []
  for fact in facts.atoms {
    let key = fact.span.key(fact.kind)
    let id = match old_atoms.get(key) {
      Some(old) => {
        old_atoms.remove(key)
        old.id
      }
      None =>
        @identity.SourceAtomId::SourceAtomId(self.epoch, next_serial()) catch {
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
    let id = match old_literals.get(fact.span.key(fact.kind)) {
      Some(old) => old.id
      None =>
        @identity.SourceFrameId::SourceFrameId(self.epoch, next_serial()) catch {
          _ => raise IdentityExhausted
        }
    }
    literals.push(LiveLiteral(id, fact.kind, fact.span))
  }
  let definitions : Array[LiveDefinition] = []
  for fact in facts.definitions {
    let id = match old_definitions.get(fact.span.key(fact.name)) {
      Some(old) => old.id
      None =>
        @identity.DefinitionId::DefinitionId(self.epoch, next_serial()) catch {
          _ => raise IdentityExhausted
        }
    }
    definitions.push(LiveDefinition(id, fact))
  }
  let references : Array[LiveReference] = []
  for fact in facts.references {
    let old = old_references.get(fact.span.key(fact.name))
    let id = match old {
      Some(old) => old.id
      None =>
        @identity.ReferenceId::ReferenceId(self.epoch, next_serial()) catch {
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
              next_serial(),
            ) catch {
              _ => raise IdentityExhausted
            }
        }
        Bound(binding, target.id)
      }
    }
    references.push(LiveReference(id, fact, binding))
  }
  { ..self, atoms, literals, definitions, references, }
}

///|
/// The numbers of what is read, from which `SourceMap::identified` makes the same map.
fn SourceMap::serials(self : SourceMap) -> Array[Int64] {
  let serials = [
    ..self.read_atoms().map(atom => atom.id.serial),
    ..self.literals.iter().map(literal => literal.id.serial),
    ..self.definitions.iter().map(definition => definition.id.serial),
  ]
  for reference in self.references {
    serials.push(reference.id.serial)
    if reference.binding is Bound(binding, _) {
      serials.push(binding.serial)
    }
  }
  serials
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
/// Frozen authoring input: the text of a score, its catalog, and the source map its
/// events take their origins from. It contains no runtime closure or
/// serialized AST.
struct PlaybackInput {
  input : String
  catalog : @palette.Catalog
  sources : SourceMap
}

///|
fn PlaybackInput::PlaybackInput(
  input : String,
  sources : SourceMap,
  catalog : @palette.Catalog,
) -> PlaybackInput {
  { input, sources, catalog, }
}

///|
/// `input` as a Draft with no history would prepare it, for a caller that
/// keeps no Draft. Its events carry origins in `input`, in an epoch no Draft
/// takes, so no Draft locates them. Problems in the source are reported by
/// `compile`.
pub fn PlaybackInput::text(
  input : String,
  catalog~ : @palette.Catalog = @palette.Catalog::standard(),
) -> PlaybackInput raise DraftEditError {
  let epoch = next_text_epoch()
  let facts = recognize_mini_source(input, catalog~)
  let sources = SourceMap::empty(epoch).recognized(facts)
  PlaybackInput(input, sources, catalog)
}

///|
/// What `PlaybackInput::identified` needs beside the text to make this input in another
/// instance of this program. A Draft here then finds the origins of what plays there.
#internal(two_instances)
pub fn PlaybackInput::identities(self : PlaybackInput) -> Array[Int64] {
  [self.sources.epoch.serial, ..self.sources.serials()]
}

///|
/// The input that has these `identities` elsewhere. `input` is its text, and `catalog`
/// has at least the names of the one there. Too many or too few numbers are refused, and
/// never made up for. Others are not noticed, so they have to come with their text.
#internal(two_instances)
pub fn PlaybackInput::identified(
  input : String,
  identities : ArrayView[Int64],
  catalog~ : @palette.Catalog = @palette.Catalog::standard(),
) -> PlaybackInput raise SourceProblem {
  let others = SourceProblem::Internal(
    "the identities are not those of the text",
  )
  let numbers = identities.iter()
  let sources = try {
    guard numbers.next() is Some(epoch) else { raise others }
    SourceMap::empty(@identity.SourceEpoch::SourceEpoch(epoch)).identified(
      recognize_mini_source(input, catalog~),
      next=() => numbers.next(),
    )
  } catch {
    _ => raise others
  }
  guard numbers.next() is None else { raise others }
  PlaybackInput(input, sources, catalog)
}

///|
/// Compile this frozen input into a `ScoreProgram` for `ScoreVM` inspection
/// without asking what a player could afford.
pub fn PlaybackInput::compile_program(
  self : PlaybackInput,
) -> @score.ScoreProgram raise SourceProblem {
  self.parse().compile_program()
}

///|
/// The events that this frozen input plays, without asking what a player could afford.
pub fn PlaybackInput::reader(
  self : PlaybackInput,
) -> @score.ScoreReader raise SourceProblem {
  let source = self.parse()
  let { anchors, construction, info, .. } = source
  match source.body() {
    Pattern(expr) => {
      check_expr_compilable(expr, info.sources, anchors?)
      construction.require_compilable()
      @score.ScoreReader::of_expr(expr, anchors?)
    }
    Arrangement(song, repeat) => {
      let sections = []
      for part in song.occurrences() {
        let { start, end, } = part.span
        for layer in part.section.layers() {
          let root = layer.content
          check_expr_compilable(root, info.sources, anchors?)
          sections.push(@score.SongSection::from_expr(start~, end~, root~))
        }
      }
      construction.require_compilable()
      let duration = song.duration()
      @score.ScoreReader::of_song(sections, duration~, repeat~, anchors?)
    }
  }
}

///|
fn PlaybackInput::parse(
  self : PlaybackInput,
) -> ParsedSource raise SourceProblem {
  parse_source(self.input, origins=self.sources, catalog=self.catalog)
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
      for part in song.occurrences() {
        for layer in part.section.layers() {
          check_expr_compilable(layer.content, self.info.sources, anchors?)
        }
      }
      self.construction.require_compilable()
      let sections : Array[@score.SongSection] = []
      for part in song.occurrences() {
        let span = part.span
        for layer in part.section.layers() {
          sections.push(
            @score.SongSection::from_expr(
              start=span.start,
              end=span.end,
              root=layer.content,
            ),
          )
        }
      }
      @score.ScoreProgram::compile_song_anchored(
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
  Parsed(DraftScore)
}

///|
/// The score of a text without a mistake.
priv struct DraftScore {
  /// What it is played from.
  input : PlaybackInput
  source : ParsedSource
}

///|
/// What the text means for a known player.
priv enum DraftVerdict {
  /// The text does not parse.
  Unparsable(DraftDiagnostic)
  /// It parses, but the player cannot afford it.
  TooCostly(DraftScore, DraftDiagnostic)
  /// It parses and the player can afford what it spends.
  Affordable(DraftScore, Array[@song.Spending])
}

///|
/// The score, if it can be played as far as that is known.
fn DraftAnalysis::score(
  self : DraftAnalysis,
) -> Result[DraftScore, DraftDiagnostic] {
  match self {
    Unchecked(Parsed(score)) | Checked(_, Affordable(score, _)) => Ok(score)
    Unchecked(Unparsable(diagnostic))
    | Checked(_, Unparsable(diagnostic))
    | Checked(_, TooCostly(_, diagnostic)) => Err(diagnostic)
  }
}

///|
fn DraftAnalysis::diagnostic(self : DraftAnalysis) -> DraftDiagnostic? {
  match self.score() {
    Ok(_) => None
    Err(diagnostic) => Some(diagnostic)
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
    Checked(_, TooCostly(score, _)) | Checked(_, Affordable(score, _)) =>
      Parsed(score)
  }
}

///|
/// The mode of a text that has `facts`. While they do not say it, a song stays one.
fn SourceRecognition::mode_after(
  self : SourceRecognition,
  previous : MiniSourceMode?,
) -> MiniSourceMode {
  match (self.mode, previous) {
    (Some(mode), _) => mode
    (None, Some(Song)) => Song
    (None, _) => Pattern
  }
}

///|
fn DraftParse::of(input : PlaybackInput, at : DraftVersion) -> DraftParse {
  try input.parse() catch {
    problem => Unparsable(DraftDiagnostic(at, problem))
  } noraise {
    source => Parsed({ input, source, })
  }
}

///|
/// What it means for the player with `query_window`, if one is known:
/// every problem the author can cause, decided while editing so that preparing
/// playback never finds a new one. Exact lowering is not repeated here:
/// admission checks cost, construction limits, and loopability directly on
/// `PatternExpr`, so a lowering failure later is a compiler bug.
fn DraftParse::analyze(
  self : DraftParse,
  at : DraftVersion,
  query_window : @pattern.QueryWindow?,
) -> DraftAnalysis {
  match query_window {
    None => Unchecked(self)
    Some(window) => Checked(window, self.verdict(at, window))
  }
}

///|
fn DraftParse::verdict(
  self : DraftParse,
  at : DraftVersion,
  window : @pattern.QueryWindow,
) -> DraftVerdict {
  match self {
    Unparsable(diagnostic) => Unparsable(diagnostic)
    Parsed(score) =>
      try score.source.check_limits(window) catch {
        problem => TooCostly(score, DraftDiagnostic(at, problem))
      } noraise {
        spendings => Affordable(score, spendings)
      }
  }
}

///|
/// Draft checks syntax; `check_playback_within` adds the
/// player's limits once the player is known. `heading` reads what stands above the
/// score, for the same `catalog`. Without it, the text is all score.
pub fn Draft::Draft(
  input : String,
  catalog~ : @palette.Catalog = @palette.Catalog::standard(),
  heading~ : ReadHeading = (score, catalog) => { above: "", score, catalog, },
) -> Draft raise DraftEditError {
  Draft::starting_with(input, None, LiveHeading(catalog, heading))
}

///|
/// `input` without a history.
fn Draft::starting_with(
  input : String,
  query_window : @pattern.QueryWindow?,
  heading : LiveHeading,
) -> Draft raise DraftEditError {
  let epoch = next_draft_epoch()
  Draft::read(
    input,
    heading,
    DraftVersion(epoch, 0L),
    None,
    SourceMap::empty(epoch),
    query_window,
  )
}

///|
/// `input` after a text with `mode` and `sources`, which are already moved to their
/// places in it. While something is wrong above the score, nobody knows where that
/// begins. It is not read, and all that is known of it stays.
fn Draft::read(
  input : String,
  heading : LiveHeading,
  at : DraftVersion,
  mode : MiniSourceMode?,
  sources : SourceMap,
  query_window : @pattern.QueryWindow?,
) -> Draft raise DraftEditError {
  let (heading, mode, sources, parse) = try heading.read(input) catch {
    problem => {
      let parse = DraftParse::Unparsable(DraftDiagnostic(at, problem))
      (heading, mode, sources, parse)
    }
  } noraise {
    { above, score, catalog, } => {
      let facts = recognize_mini_source(score, catalog~)
      let next = facts.mode_after(mode)
      let known = match mode {
        Some(mode) if mode != next => SourceMap::empty(next_draft_epoch())
        _ => sources
      }
      let sources = known.recognized(facts)
      let parse = DraftParse::of(PlaybackInput(score, sources, catalog), at)
      ({ ..heading, above, }, Some(next), sources, parse)
    }
  }
  let analysis = parse.analyze(at, query_window)
  { input, heading, at, mode, sources, analysis, }
}

///|
fn Draft::become(self : Draft, next : Draft) -> DraftState {
  self.input = next.input
  self.heading = next.heading
  self.at = next.at
  self.mode = next.mode
  self.sources = next.sources
  self.analysis = next.analysis
  self.state()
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
    Parsed({ source, .. }) => source.info.warnings.copy()
    Unparsable(_) => []
  }
}

///|
/// A score that a player can afford, as far as its text decides.
pub struct Playable {
  info : ScoreInfo
  /// What the text spends of the budgets that decided it.
  spendings : Array[@song.Spending]
}

///|
/// Check the document's costs and entry periods for this query window.
/// Future edits keep that window. Only compiling for a concrete player
/// can verify its exact phase grid and voice bindings.
pub fn Draft::check_playback_within(
  self : Draft,
  window : @pattern.QueryWindow,
) -> Result[Playable, DraftDiagnostic] {
  let verdict = self.analysis.parse().verdict(self.at, window)
  self.analysis = Checked(window, verdict)
  match verdict {
    Unparsable(diagnostic) | TooCostly(_, diagnostic) => Err(diagnostic)
    Affordable({ source, .. }, spendings) =>
      Ok({
        info: source.info,
        spendings: [
          @song.Spending::counted(
            TextLength,
            self.input.length(),
            MAX_SOURCE_LENGTH,
          ),
          ..spendings,
        ],
      })
  }
}

///|
/// Whether `offset` does not split a character in UTF-16.
fn is_character_boundary(text : String, offset : Int32) -> Bool {
  guard offset > 0 && offset < text.length() else { return true }
  let before = text[offset - 1].to_int()
  let after = text[offset].to_int()
  !(before >= 0xD800 && before <= 0xDBFF && after >= 0xDC00 && after <= 0xDFFF)
}

///|
/// Those of `edits` that change anything. Raises for one that `text` cannot have.
fn effective_edits(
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
    guard is_character_boundary(text, edit.from) &&
      is_character_boundary(text, edit.to) else {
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
fn apply_edits(text : String, edits : Array[TextEdit]) -> String {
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
  given : @palette.Catalog,
) -> DraftState raise DraftEditError {
  guard self.at.revision < DRAFT_IDENTITY_MAX else { raise IdentityExhausted }
  // It changes only after all validation and checked identity allocation succeeded.
  self.become(
    Draft::read(
      input,
      { ..self.heading, given, },
      DraftVersion(self.at.epoch, self.at.revision + 1L),
      self.mode,
      self.sources.moved(edits),
      self.analysis.query_window(),
    ),
  )
}

///|
pub fn Draft::edit(
  self : Draft,
  transaction : EditTransaction,
) -> Result[DraftState, DraftEditError] {
  guard transaction.base == self.at else { return Err(WrongBase) }
  try {
    let edits = effective_edits(self.input, transaction.edits)
    guard !edits.is_empty() else { return Ok(self.state()) }
    Ok(self.advance(apply_edits(self.input, edits), edits, self.heading.given))
  } catch {
    error => Err(error)
  }
}

///|
/// The catalog that was given, without the names of the heading.
pub fn Draft::catalog(self : Draft) -> @palette.Catalog {
  self.heading.given
}

///|
/// What stands above the score. While that has a mistake, what it was before.
pub fn Draft::above(self : Draft) -> String {
  self.heading.above
}

///|
/// New names can reveal atoms in a damaged literal. Recognize the unchanged
/// text again, preserving the identities of already represented origins.
pub fn Draft::extend_catalog(
  self : Draft,
  next : @palette.Catalog,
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
  Ok(
    self.become(
      Draft::starting_with(
        input,
        self.analysis.query_window(),
        LiveHeading(self.heading.given, self.heading.reader),
      ),
    ),
  ) catch {
    error => Err(error)
  }
}

///|
pub fn Draft::playback_input(
  self : Draft,
) -> Result[PlaybackInput, DraftDiagnostic] {
  self.analysis.score().map(score => score.input)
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
