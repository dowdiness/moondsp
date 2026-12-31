///|
/// A MIDI number or note name as written, as in `note("60 e4")`.
priv struct Pitch {
  text : String
  midi : Double
}

///|
/// A chord name or brace pitch set as written, as in `chord("C G7")`.
priv struct ChordName {
  name : String
  step : @harmony.HarmonicStep
}

///|
/// A chord whose voicing has been resolved to concrete ascending MIDI notes.
priv struct VoicedChord {
  notes : Array[Int32]
}

///|
fn ChordName::default_voiced(
  self : ChordName,
  span : MiniSpan,
) -> VoicedChord raise SourceProblem {
  let voicing = default_voicing(self.step) catch {
    _ =>
      raise Mistake(
        span.start,
        "invalid chord '\{self.name}': out of MIDI range",
      )
  }
  { notes: voicing.pitches().map(pitch => pitch.number), }
}

///|
/// A number of a control pattern as written, as in `.gain("0.5 1")`.
priv struct ControlNumber {
  value : Double
}

///|
/// Whether a notation may drop its events at random with `?`.
priv enum RandomDrop {
  Allowed
  /// A control pattern keeps every value, so `?` is a mistake there.
  Refused(String)
}

///|
/// The words a notation's atoms are made of.
priv struct NotationVocabulary[W] {
  /// Reads one word at the cursor, which is not at a rest.
  read_word : (NotationCursor) -> W raise SourceProblem
  random_drop : RandomDrop
  /// Whether standalone `-` tokens extend the preceding step's slot weight.
  allow_ties : Bool
}

///|
/// The names `s("…")` and `.s("…")` accept (ADR-0050).
fn sounds_of(catalog : @palette.Catalog) -> NotationVocabulary[@palette.Sound] {
  {
    read_word: cursor => cursor.read_sound(catalog),
    random_drop: Allowed,
    allow_ties: false,
  }
}

///|
fn pitches() -> NotationVocabulary[Pitch] {
  {
    read_word: NotationCursor::read_pitch,
    random_drop: Allowed,
    allow_ties: false,
  }
}

///|
fn chord_names() -> NotationVocabulary[ChordName] {
  {
    read_word: NotationCursor::read_chord_name,
    random_drop: Allowed,
    allow_ties: false,
  }
}

///|
fn control_numbers(name : String) -> NotationVocabulary[ControlNumber] {
  {
    read_word: NotationCursor::read_control_number,
    random_drop: Refused(name),
    allow_ties: false,
  }
}

///|
fn slice_indices(count : Int32) -> NotationVocabulary[Int32] {
  {
    read_word: cursor => cursor.read_slice_index(count),
    random_drop: Allowed,
    allow_ties: false,
  }
}

///|
fn struct_steps() -> NotationVocabulary[Bool] {
  {
    read_word: NotationCursor::read_struct_step,
    random_drop: Allowed,
    allow_ties: true,
  }
}

///|
fn arp_indices() -> NotationVocabulary[Int32] {
  {
    read_word: NotationCursor::read_arp_index,
    random_drop: Allowed,
    allow_ties: false,
  }
}

///|
/// The numbers of `(pulses,steps[,rotation])` as written.
#valtype
priv struct EuclidArguments {
  pulses : Int32
  steps : Int32
  rotation : Int32
}

///|
/// A change to what a step plays, applied to what the changes before it made.
priv enum NotationModifierKind {
  /// `(pulses,steps[,rotation])`; `None` when no pulse or no step is
  /// written, and the step is silent.
  Euclid(@rhythm.Rhythm?, written~ : EuclidArguments)
  /// `*n`: the step plays n times in its slot.
  Repeat(@time.CycleCount)
  /// `/n`: the step stretches over n cycles of its slot.
  Slow(@time.CycleCount)
  /// `?`: each event drops at random. `draw` numbers the `?` of one
  /// notation in source order, so each drops independently of the others.
  Degrade(draw~ : Int32)
}

///|
priv struct NotationModifier {
  kind : NotationModifierKind
  span : MiniSpan
}

///|
/// `@n`: the step takes n slots of its layer.
priv struct NotationWeight {
  slots : @pattern.SlotWeight
  span : MiniSpan
}

///|
/// What a step plays before its modifiers. Spans are whole-source.
priv enum NotationBody[W] {
  /// `~`
  Rest(MiniSpan)
  Word(W, MiniSpan)
  /// `[ ... ]` or `< ... >`: notation in one step.
  Group(NotationSyntax[W])
}

///|
/// One element of a layer.
priv struct NotationStep[W] {
  body : NotationBody[W]
  /// In written order.
  modifiers : Array[NotationModifier]
  /// Written `@n`; a step without one takes one slot.
  weight : NotationWeight?
}

///|
fn[W] NotationStep::slots(self : NotationStep[W]) -> @pattern.SlotWeight {
  match self.weight {
    Some(weight) => weight.slots
    None => @pattern.SlotWeight::one()
  }
}

///|
/// Things that follow one another, each in at least one slot.
priv enum Slots[T] {
  /// Each takes one slot.
  Equal(Array[T])
  /// Some takes other than one slot.
  Relative(@pattern.WeightedSlots[T])
}

///|
/// In written order.
fn[T] Slots::members(self : Slots[T]) -> Array[T] {
  match self {
    Equal(members) => members
    Relative(slots) => slots.members()
  }
}

///|
fn[T] Slots::count(self : Slots[T]) -> Int32 {
  match self {
    Equal(members) => members.length()
    Relative(slots) =>
      slots.weights().fold(init=0, (sum, weight) => sum + weight)
  }
}

///|
fn[T, U] Slots::map(
  self : Slots[T],
  change : (T) -> U raise?,
) -> Slots[U] raise? {
  match self {
    Equal(members) => Equal(members.map(change))
    Relative(slots) => Relative(slots.map(change))
  }
}

///|
/// How long one slot lasts. The bracket that opens a group says which.
priv enum SlotLength {
  /// `[a b]`, and the quoted string itself: the slots share one cycle.
  CycleShare
  /// `<a b>`: every slot is a cycle of its own.
  WholeCycle
}

///|
/// The cycles that `slots` last together. Everything that differs in time
/// between `[a b]` and `<a b>` follows from this number.
fn[T] SlotLength::cycles_of(self : SlotLength, slots : Slots[T]) -> Int32 {
  match self {
    CycleShare => 1
    WholeCycle => slots.count()
  }
}

///|
/// As written.
fn SlotLength::brackets(self : SlotLength) -> (Char, Char) {
  match self {
    CycleShare => ('[', ']')
    WholeCycle => ('<', '>')
  }
}

///|
fn SlotLength::other(self : SlotLength) -> SlotLength {
  match self {
    CycleShare => WholeCycle
    WholeCycle => CycleShare
  }
}

///|
/// Space-separated steps, one after another.
priv struct NotationLayer[W] {
  steps : Slots[NotationStep[W]]
  /// From the first step through any spaces after the last.
  span : MiniSpan
}

///|
/// Quoted notation as written, with words of one vocabulary: the whole of a
/// quoted string, or a group in brackets inside it. Every rule of
/// the notation language holds in it, so readers turn it into a document,
/// query work, a projection, or source facts without checking it again.
/// Parsing refuses a rule broken as a `Mistake`, and nesting deeper than its
/// own recursion bound as `OverLimit(Nesting)` and a Euclidean rhythm over
/// its step limit as `OverLimit(EuclideanSteps)`; what a query may cost is
/// left to playback admission.
priv struct NotationSyntax[W] {
  /// Whole-source span: what is between the quotes, or a group with its
  /// brackets.
  span : MiniSpan
  /// How long a slot of each layer lasts.
  slot : SlotLength
  /// Comma-separated layers played together.
  layers : Array[NotationLayer[W]]
}

///|
/// Calls `visit` with every word and its span, in source order.
fn[W] NotationSyntax::each_word(
  self : NotationSyntax[W],
  visit : (W, MiniSpan) -> Unit raise?,
) -> Unit raise? {
  for layer in self.layers {
    for step in layer.steps.members() {
      match step.body {
        Rest(_) => ()
        Word(word, span) => visit(word, span)
        Group(inner) => inner.each_word(visit)
      }
    }
  }
}

///|
/// The same notation with every word expanded into an arbitrary body (such as
/// a subgroup of pitches), in source order, preserving rests, weights, and
/// step modifiers.
fn[W, V] NotationSyntax::expand_words(
  self : NotationSyntax[W],
  expand : (W, MiniSpan) -> NotationBody[V] raise?,
) -> NotationSyntax[V] raise? {
  let layers : Array[NotationLayer[V]] = self.layers.map(fn(layer) raise? {
    let steps = layer.steps.map(fn(step) raise? {
      let body : NotationBody[V] = match step.body {
        Rest(span) => Rest(span)
        Word(word, span) => expand(word, span)
        Group(inner) => Group(inner.expand_words(expand))
      }
      NotationStep::{ body, modifiers: step.modifiers, weight: step.weight, }
    })
    { steps, span: layer.span, }
  })
  { span: self.span, slot: self.slot, layers, }
}

///|
/// The same notation with every word changed, in source order.
fn[W, V] NotationSyntax::map_words(
  self : NotationSyntax[W],
  change : (W, MiniSpan) -> V raise?,
) -> NotationSyntax[V] raise? {
  self.expand_words((word, span) => Word(change(word, span), span))
}

///|
/// The same notation with every word changed and every word's span anchored
/// to `target_span`.
fn[W, V] NotationSyntax::map_words_to_span(
  self : NotationSyntax[W],
  target_span : MiniSpan,
  change : (W, MiniSpan) -> V raise?,
) -> NotationSyntax[V] raise? {
  self.expand_words((word, span) => Word(change(word, span), target_span))
}

///|
/// What reading quoted notation finds.
priv enum NotationReading[W] {
  Parsed(NotationSyntax[W])
  /// The notation breaks a rule. The spans of the words completed before the
  /// problem are still source facts, so an edit in progress keeps them.
  Damaged(complete_words~ : Array[MiniSpan], problem~ : SourceProblem)
}

///|
fn[W] NotationSyntax::read(
  content : String,
  vocabulary : NotationVocabulary[W],
  at~ : Int32,
) -> NotationReading[W] {
  let parser = NotationParser::{
    cursor: { input: content, offset: at, pos: 0, },
    vocabulary,
    depth: 0,
    tallest: 0,
    degrade_draws: 0,
    complete_words: [],
  }
  try parser.parse() catch {
    problem => Damaged(complete_words=parser.complete_words, problem~)
  } noraise {
    syntax => Parsed(syntax)
  }
}

///|
fn[W] NotationSyntax::parse(
  content : String,
  vocabulary : NotationVocabulary[W],
  at~ : Int32,
) -> NotationSyntax[W] raise SourceProblem {
  match NotationSyntax::read(content, vocabulary, at~) {
    Parsed(syntax) => syntax
    Damaged(problem~, ..) => raise problem
  }
}

///|
/// A position in the quoted content of one notation.
priv struct NotationCursor {
  input : String
  /// Whole-source position of the content's first code unit.
  offset : Int32
  mut pos : Int32
}

///|
/// Notation positions count from the quoted content; mistakes report the whole source.
fn NotationCursor::mistake(
  self : NotationCursor,
  at : Int32,
  message : String,
) -> SourceProblem {
  Mistake(self.offset + at, message)
}

///|
/// In a pitch word, a signal call can stand alone or follow a pitch. The
/// pitch reader may already have consumed part of its name (csaw, cosine).
fn NotationCursor::reject_pitch_signal(
  self : NotationCursor,
  word_start : Int32,
) -> Unit raise SourceProblem {
  let probe = { ..self, }
  ignore(probe.read_ident())
  let dot = probe.pos
  guard probe.next_is('.') else { return }
  probe.pos += 1
  guard (parse_vocab(probe.read_ident()) : SignalMethod?) is Some(_) &&
    probe.next_is('(') else {
    return
  }
  for shape in @score.SignalShape::all() {
    let name = shape.name()
    let split = dot - name.length()
    if split >= word_start &&
      split <= self.pos &&
      self.input[split:dot] == name[:] &&
      (
        split == word_start ||
        split == self.pos ||
        @pitch.MidiNote::parse(self.input[word_start:split], default_octave=4)
        is Some(_)
      ) {
      raise self.mistake(
        split,
        "The \{name} signal is inside the pattern quotes. Move it outside, for example: note(\"C4\").lpf(\{name}.range(500, 3200))",
      )
    }
  }
}

///|
/// Whole-source span from `start` in the content to the current position.
fn NotationCursor::span_from(self : NotationCursor, start : Int32) -> MiniSpan {
  { start: self.offset + start, end: self.offset + self.pos, }
}

///|
fn NotationCursor::at_end(self : NotationCursor) -> Bool {
  self.pos >= self.input.length()
}

///|
fn NotationCursor::next_is(self : NotationCursor, mark : Char) -> Bool {
  !self.at_end() && self.input[self.pos].to_int() == mark.to_int()
}

///|
fn NotationCursor::skip_spaces(self : NotationCursor) -> Unit {
  while !self.at_end() && mini_is_space(self.input[self.pos]) {
    self.pos += 1
  }
}

///|
/// Whether the word just read is complete: what follows can only end it, as
/// a separator or a modifier does, and not continue it.
fn NotationCursor::ends_word(self : NotationCursor) -> Bool {
  self.ends_step() ||
  (match self.input[self.pos] {
    '(' | '*' | '/' | '?' | '@' => true
    _ => false
  })
}

///|
/// Whether a layer ends here: at a `,`, a closing bracket or the end.
fn NotationCursor::ends_layer(self : NotationCursor) -> Bool {
  self.at_end() || self.input[self.pos] is (',' | ']' | '>')
}

///|
fn NotationCursor::ends_step(self : NotationCursor) -> Bool {
  self.ends_layer() || mini_is_space(self.input[self.pos])
}

///|
/// Reads the structure of one notation; its vocabulary reads the words.
priv struct NotationParser[W] {
  cursor : NotationCursor
  vocabulary : NotationVocabulary[W]
  /// Brackets open around the step being read.
  mut depth : Int32
  /// The most levels any step read so far in the innermost open group nests:
  /// its brackets and modifiers, each of which wraps the step once more.
  mut tallest : Int32
  /// `?` read so far.
  mut degrade_draws : Int32
  /// Spans of the complete words read so far, in source order.
  complete_words : Array[MiniSpan]
}

///|
fn[W] NotationParser::parse(
  self : NotationParser[W],
) -> NotationSyntax[W] raise SourceProblem {
  let cursor = self.cursor
  guard !cursor.input.is_empty() else {
    raise cursor.mistake(0, "empty notation")
  }
  let layers = self.parse_layers()
  guard cursor.at_end() else {
    let (open, close) = if cursor.next_is('>') {
      SlotLength::brackets(WholeCycle)
    } else {
      SlotLength::brackets(CycleShare)
    }
    raise cursor.mistake(
      cursor.pos,
      "This '\{close}' closes no group. Add '\{open}' before the first step of the group, or remove the '\{close}'.",
    )
  }
  {
    span: { start: cursor.offset, end: cursor.offset + cursor.input.length(), },
    slot: CycleShare,
    layers,
  }
}

///|
/// The group whose opening bracket is at the cursor.
fn[W] NotationParser::parse_group(
  self : NotationParser[W],
  slot : SlotLength,
) -> NotationSyntax[W] raise SourceProblem {
  let cursor = self.cursor
  let (open, close) = slot.brackets()
  let start = cursor.pos
  cursor.pos += 1
  cursor.skip_spaces()
  guard !cursor.at_end() else {
    raise cursor.mistake(
      start,
      "This '\{open}' starts a group. Add a step and close the group with '\{close}'.",
    )
  }
  guard !cursor.next_is(close) else {
    raise cursor.mistake(
      start,
      "This '\{open}' starts a group with no steps. Add a step before '\{close}'; '~' is a rest.",
    )
  }
  let layers = self.parse_layers()
  guard !cursor.at_end() else {
    raise cursor.mistake(
      start,
      "This '\{open}' starts a group. Add '\{close}' after its last step.",
    )
  }
  guard cursor.next_is(close) else {
    // `parse_layers` stops at nothing else than the other closing bracket.
    let (other_open, other_close) = slot.other().brackets()
    raise cursor.mistake(
      cursor.pos,
      "The group here starts with '\{open}', so '\{other_close}' cannot close it. Write '\{close}' after its last step, or start the group with '\{other_open}'.",
    )
  }
  cursor.pos += 1
  { span: cursor.span_from(start), slot, layers, }
}

///|
/// layer ( "," layer )*
fn[W] NotationParser::parse_layers(
  self : NotationParser[W],
) -> Array[NotationLayer[W]] raise SourceProblem {
  let layers = [self.parse_layer()]
  while self.cursor.next_is(',') {
    self.cursor.pos += 1
    layers.push(self.parse_layer())
  }
  layers
}

///|
/// `before`, each taking one slot, then `step`; raises `InvalidWeightedSlots`
/// when their weights add up to more than a weighted sequence allows.
fn[W] weighted_slots(
  before : Array[NotationStep[W]],
  step : NotationStep[W],
) -> @pattern.WeightedSlots[NotationStep[W]] raise @pattern.InvalidWeightedSlots {
  let steps = before.copy()
  steps.push(step)
  let mut slots = @pattern.WeightedSlots::of(steps[0], steps[0].slots())
  for next in steps[1:] {
    slots = slots.then(next, next.slots())
  }
  slots
}

///|
/// Past the step just read, to where the next one can begin.
fn continue_layer(cursor : NotationCursor) -> Unit raise SourceProblem {
  cursor.require_step_boundary()
  cursor.skip_spaces()
}

///|
/// Space-separated steps up to the end of the layer.
fn[W] NotationParser::parse_layer(
  self : NotationParser[W],
) -> NotationLayer[W] raise SourceProblem {
  let cursor = self.cursor
  cursor.skip_spaces()
  let start = cursor.pos
  let equal : Array[NotationStep[W]] = []
  // From the first step with a weight other than one.
  let mut weighted : @pattern.WeightedSlots[NotationStep[W]]? = None
  while !cursor.ends_layer() {
    let step_start = cursor.pos
    if self.vocabulary.allow_ties && cursor.next_is('-') {
      raise cursor.mistake(step_start, "a tie '-' must follow a step")
    }
    let mut step = self.parse_step()
    continue_layer(cursor)
    if self.vocabulary.allow_ties && !cursor.at_end() && cursor.next_is('-') {
      let has_explicit_weight = step.weight is Some(_)
      let first_tie_start = cursor.pos
      let mut total_slots = 1
      while !cursor.at_end() && cursor.next_is('-') {
        let tie_start = cursor.pos
        cursor.pos += 1
        cursor.require_step_boundary()
        guard !has_explicit_weight else {
          raise cursor.mistake(
            tie_start, "cannot combine tie '-' with '@' weight",
          )
        }
        guard !(step.body is Group(_)) && step.modifiers.is_empty() else {
          raise cursor.mistake(
            tie_start, "tie '-' cannot follow a group or modifier; use '@n' to stretch a whole step",
          )
        }
        total_slots += 1
        let slots = @pattern.SlotWeight(total_slots) catch {
          _ =>
            raise cursor.mistake(
              tie_start,
              "step duration with ties must be at most \{@pattern.SLOT_WEIGHT_LIMIT}",
            )
        }
        step = {
          ..step,
          weight: Some({ slots, span: cursor.span_from(first_tie_start), }),
        }
        cursor.skip_spaces()
      }
    }
    if weighted is None && step.slots() == @pattern.SlotWeight::one() {
      equal.push(step)
      continue
    }
    let next = try {
      match weighted {
        // The steps before it each take one slot.
        None => weighted_slots(equal, step)
        Some(slots) => slots.then(step, step.slots())
      }
    } catch {
      _ =>
        raise cursor.mistake(
          step_start,
          "relative durations in one layer must add up to at most \{@pattern.WEIGHTED_SLOTS_TOTAL_LIMIT}",
        )
    }
    weighted = Some(next)
  }
  let steps = match weighted {
    Some(slots) => Slots::Relative(slots)
    None => Equal(equal)
  }
  guard steps.count() > 0 else {
    raise cursor.mistake(cursor.pos, "expected at least one element in layer")
  }
  { steps, span: cursor.span_from(start), }
}

///|
const NOTATION_NESTING_LIMIT : Int32 = 32

///|
fn[W] NotationParser::parse_step(
  self : NotationParser[W],
) -> NotationStep[W] raise SourceProblem {
  guard self.depth < NOTATION_NESTING_LIMIT else {
    raise OverLimit(Nesting(NOTATION_NESTING_LIMIT))
  }
  let cursor = self.cursor
  let start = cursor.pos
  // Levels this step nests, counting from its own bracket depth.
  let mut height = 0
  let group : SlotLength? = if cursor.next_is('[') {
    Some(CycleShare)
  } else if cursor.next_is('<') {
    Some(WholeCycle)
  } else {
    None
  }
  let body : NotationBody[W] = if group is Some(slot) {
    self.depth += 1
    let outer = self.tallest
    self.tallest = 0
    let inner = self.parse_group(slot)
    height = self.tallest + 1
    self.tallest = outer
    self.depth -= 1
    Group(inner)
  } else if cursor.next_is('~') {
    cursor.pos += 1
    Rest(cursor.span_from(start))
  } else {
    let word = (self.vocabulary.read_word)(cursor)
    let span = cursor.span_from(start)
    if cursor.ends_word() {
      self.complete_words.push(span)
    }
    Word(word, span)
  }
  let modifiers : Array[NotationModifier] = []
  let mut weight : NotationWeight? = None
  while !cursor.at_end() {
    let modifier_start = cursor.pos
    let kind : NotationModifierKind = match cursor.input[cursor.pos] {
      '(' => {
        let written = cursor.read_euclid_arguments()
        // Every step becomes a slot of the lowered pattern, so the rhythm is
        // refused before anything allocates one.
        guard written.steps <= @rhythm.MAX_STEPS else {
          raise OverLimit(EuclideanSteps)
        }
        let rhythm : @rhythm.Rhythm? = if written.pulses <= 0 ||
          written.steps <= 0 {
          None
        } else {
          let pulses = if written.pulses > written.steps {
            written.steps
          } else {
            written.pulses
          }
          Some(
            @rhythm.Rhythm::euclid(
              pulses~,
              steps=written.steps,
              rotation=written.rotation,
            ) catch {
              _ => raise Internal("validated euclid arguments")
            },
          )
        }
        Euclid(rhythm, written~)
      }
      '*' => Repeat(cursor.read_positive_count())
      '/' => Slow(cursor.read_positive_count())
      '?' => {
        if self.vocabulary.random_drop is Refused(name) {
          raise cursor.mistake(
            cursor.pos,
            "random drop ? is not supported in \{name} patterns",
          )
        }
        cursor.pos += 1
        let draw = self.degrade_draws
        self.degrade_draws += 1
        Degrade(draw~)
      }
      '@' => {
        guard weight is None else {
          raise cursor.mistake(cursor.pos, "a step takes at most one '@'")
        }
        let slots = cursor.read_relative_duration()
        weight = Some({ slots, span: cursor.span_from(modifier_start), })
        continue
      }
      _ => break
    }
    height += 1
    guard self.depth + height <= NOTATION_NESTING_LIMIT else {
      raise OverLimit(Nesting(NOTATION_NESTING_LIMIT))
    }
    modifiers.push({ kind, span: cursor.span_from(modifier_start), })
  }
  self.tallest = self.tallest.max(height)
  { body, modifiers, weight, }
}

///|
fn NotationCursor::require_step_boundary(
  self : NotationCursor,
) -> Unit raise SourceProblem {
  if self.ends_step() {
    return
  }
  raise self.mistake(self.pos, "expected separator between elements")
}

///|
fn NotationCursor::read_euclid_argument(
  self : NotationCursor,
  euclid_start : Int32,
) -> Int32 raise SourceProblem {
  self.read_int_signed(
    euclid_start,
    missing="expected integer",
    unfit="euclid (k,n) requires integers from -2147483648 to 2147483647",
  )
}

///|
/// `(k,n[,r])`
fn NotationCursor::read_euclid_arguments(
  self : NotationCursor,
) -> EuclidArguments raise SourceProblem {
  let euclid_start = self.pos
  self.pos += 1 // consume '('
  self.skip_spaces()
  let pulses = self.read_euclid_argument(euclid_start)
  self.skip_spaces()
  guard self.next_is(',') else {
    raise self.mistake(self.pos, "expected ',' in euclid (k,n)")
  }
  self.pos += 1 // consume ','
  self.skip_spaces()
  let steps = self.read_euclid_argument(euclid_start)
  self.skip_spaces()
  let mut rotation = 0
  if self.next_is(',') {
    self.pos += 1 // consume ','
    self.skip_spaces()
    rotation = self.read_euclid_argument(euclid_start)
    self.skip_spaces()
  }
  guard self.next_is(')') else {
    if self.at_end() {
      raise self.mistake(euclid_start, "unclosed '('")
    }
    raise self.mistake(self.pos, "expected ')' to close euclid")
  }
  self.pos += 1 // consume ')'
  { pulses, steps, rotation, }
}

///|
fn NotationCursor::read_sound(
  self : NotationCursor,
  catalog : @palette.Catalog,
) -> @palette.Sound raise SourceProblem {
  let start = self.pos
  let name = self.read_ident()
  guard !name.is_empty() else {
    raise self.mistake(start, "expected sound name")
  }
  guard catalog.find(name[:]) is Some(sound) else {
    raise self.unknown_sound(start, name, catalog)
  }
  sound
}

///|
/// A MIDI number, or a note name such as `C4`, `F#3` or `Bb5`.
fn NotationCursor::read_pitch(
  self : NotationCursor,
) -> Pitch raise SourceProblem {
  let start = self.pos
  let number = decimal_at(self.input, start, offset=self.offset)
  let pitch : Pitch = if number is Some((midi, end)) {
    self.pos = end
    { text: self.input[start:end].to_owned(), midi, }
  } else {
    let name = self.read_note_name_text()
    guard !name.is_empty() else {
      self.reject_pitch_signal(start)
      raise self.mistake(start, "expected note name or number")
    }
    guard @pitch.MidiNote::parse(name, default_octave=4) is Some(note) else {
      self.reject_pitch_signal(start)
      raise self.mistake(start, "unknown note name '\{name}'")
    }
    { text: name, midi: note.number.to_double(), }
  }
  if !self.ends_word() {
    self.reject_pitch_signal(start)
    let probe = { ..self, }
    let notes = [pitch.text]
    while !probe.ends_word() {
      let name = probe.read_note_name_text()
      guard !name.is_empty() &&
        @pitch.MidiNote::parse(name, default_octave=4) is Some(_) else {
        return pitch
      }
      notes.push(name)
    }
    raise self.mistake(
      self.pos,
      "Separate these notes with spaces: " + notes.join(" "),
    )
  }
  pitch
}

///|
fn NotationCursor::read_chord_name(
  self : NotationCursor,
) -> ChordName raise SourceProblem {
  let start = self.pos
  let name = self.read_chord_name_text()
  guard !name.is_empty() else {
    raise self.mistake(start, "expected chord name")
  }
  let step = parse_chord_step(name) catch {
    err => raise self.mistake(start, "invalid chord '\{name}': \{err}")
  }
  { name, step, }
}

///|
fn NotationCursor::read_control_number(
  self : NotationCursor,
) -> ControlNumber raise SourceProblem {
  let value = self.read_number()
  { value, }
}

///|
fn NotationCursor::read_slice_index(
  self : NotationCursor,
  count : Int32,
) -> Int32 raise SourceProblem {
  let start = self.pos
  let value = self.read_number()
  let rounded = value.round()
  guard value == rounded && value >= 0.0 && value < count.to_double() else {
    raise self.mistake(
      start,
      "slice() index must be an integer from 0 to \{count - 1}",
    )
  }
  rounded.to_int()
}

///|
fn NotationCursor::read_arp_index(
  self : NotationCursor,
) -> Int32 raise SourceProblem {
  let start = self.pos
  lexmatch self.ahead() with longest {
    (re"^-?[0-9]+" as token, after=rest) => {
      if rest.has_prefix(".") {
        raise self.mistake(
          start, "arp() index must be an integer (e.g. 0, 1, 2, -1)",
        )
      }
      let word = self.take(token)
      @string.parse_int(word) catch {
        _ =>
          raise self.mistake(
            start,
            "arp() index must be a 32-bit integer, got '\{word}'",
          )
      }
    }
    _ =>
      raise self.mistake(
        start, "arp() index must be an integer (e.g. 0, 1, 2, -1)",
      )
  }
}

///|
fn NotationCursor::read_struct_step(
  self : NotationCursor,
) -> Bool raise SourceProblem {
  let start = self.pos
  guard self.ahead() =~ (re"^[A-Za-z0-9]+" as token) else {
    raise self.mistake(
      start, "struct() step must be t, f, true, false, 1, 0, x, or ~",
    )
  }
  let word = self.take(token)
  match word.to_lower() {
    "t" | "true" | "1" | "x" => true
    "f" | "false" | "0" => false
    _ =>
      raise self.mistake(
        start,
        "struct() step must be t, f, true, false, 1, 0, x, or ~, got '\{word}'",
      )
  }
}

///|
/// `*n` or `/n`, with n positive.
fn NotationCursor::read_positive_count(
  self : NotationCursor,
) -> @time.CycleCount raise SourceProblem {
  let operator_at = self.pos
  let operator = self.input[operator_at:operator_at + 1].to_owned()
  self.pos += 1
  let n = self.read_int_signed(
    operator_at,
    missing=if operator == "*" {
      "Write the repeat count after '*'. Use *2 to play the step twice."
    } else {
      "Write the slowdown factor after '/'. Use /2 to play the step at half speed."
    },
    unfit="'\{operator}' requires an integer from 1 to 2147483647",
  )
  @time.CycleCount(n) catch {
    @time.NonPositiveCycleCount =>
      raise self.mistake(
        operator_at,
        "'\{operator}' requires a positive integer, got \{n}",
      )
  }
}

///|
fn NotationCursor::read_relative_duration(
  self : NotationCursor,
) -> @pattern.SlotWeight raise SourceProblem {
  let at_pos = self.pos
  self.pos += 1
  let digits_start = self.pos
  let mut weight = 0
  while !self.at_end() &&
        self.input[self.pos] >= '0' &&
        self.input[self.pos] <= '9' {
    // Once past the limit the weight is out of range anyway; stop before it
    // overflows.
    weight = if weight > @pattern.SLOT_WEIGHT_LIMIT {
      weight
    } else {
      weight * 10 + self.input[self.pos].to_int() - '0'.to_int()
    }
    self.pos += 1
  }
  if self.pos == digits_start && !self.next_is('-') {
    raise self.mistake(
      at_pos, "Write the relative duration after '@'. Use @2 for twice the length of an unweighted step.",
    )
  }
  SlotWeight(weight) catch {
    _ =>
      raise self.mistake(
        at_pos,
        "'@' requires a positive integer from 1 to \{@pattern.SLOT_WEIGHT_LIMIT}",
      )
  }
}

///|
/// Read a signed integer at current position (no decimal point allowed).
/// `missing` is the mistake when there is none, `unfit` when it does not fit
/// in 32 bits.
fn NotationCursor::read_int_signed(
  self : NotationCursor,
  err_pos : Int32,
  missing~ : String,
  unfit~ : String,
) -> Int32 raise SourceProblem {
  let start = self.pos
  if !self.at_end() && self.input[self.pos] == '-' {
    self.pos += 1
  }
  let digits_start = self.pos
  while !self.at_end() &&
        self.input[self.pos] >= '0' &&
        self.input[self.pos] <= '9' {
    self.pos += 1
  }
  guard self.pos > digits_start else {
    self.pos = start
    raise self.mistake(err_pos, missing)
  }
  guard parse_int32(self.input, start, self.pos) is Some(value) else {
    raise self.mistake(err_pos, unfit)
  }
  value
}

///|
/// Read through a closing brace so malformed contents are rejected as one atom.
fn NotationCursor::read_explicit_chord_text(self : NotationCursor) -> String {
  let start = self.pos
  while !self.at_end() && self.input[self.pos] != '}' {
    self.pos += 1
  }
  if !self.at_end() {
    self.pos += 1
  }
  self.input[start:self.pos].to_owned()
}

///|
/// The text from the position on, and nothing when the position is past the
/// input.
fn NotationCursor::ahead(self : NotationCursor) -> StringView {
  let end = self.input.length()
  guard self.pos >= 0 else { abort("the position is before the input") }
  guard self.pos <= end else { return "" }
  self.input.unsafe_view(start=self.pos, end~)
}

///|
/// Pass `word`, which stands at the position, and give its text.
fn NotationCursor::take(self : NotationCursor, word : StringView) -> String {
  self.pos += word.length()
  word.to_owned()
}

///|
/// Read a note name text: letter (A-G) + optional accidental (#/b) + optional signed octave digits.
/// Unlike read_ident(), this includes accidentals which are not alphanumeric.
fn NotationCursor::read_note_name_text(self : NotationCursor) -> String {
  guard self.ahead() =~ (re"^[A-Ga-g][#b]*-?[0-9]*" as name) else { return "" }
  self.take(name)
}

///|
/// Read a named chord (including alterations, additions, omissions, and slash
/// bass) or a complete brace-delimited explicit voicing.
///
/// A slash followed by a letter begins a slash-chord bass (`/G`, `/C#`,
/// `/Bb`); a slash followed by digits stays outside the atom as `/n` slow.
fn NotationCursor::read_chord_name_text(self : NotationCursor) -> String {
  if self.next_is('{') {
    return self.read_explicit_chord_text()
  }
  guard self.ahead() =~ (
    re"^[A-Ga-g][#b]*[A-Za-z0-9+#ø]*(/[A-Za-z][A-Za-z0-9#]*)?" as name
  ) else {
    return ""
  }
  self.take(name)
}

///|
fn NotationCursor::read_ident(self : NotationCursor) -> String {
  guard self.ahead() =~ (re"^[A-Za-z_][A-Za-z0-9_]*" as name) else { return "" }
  self.take(name)
}

///|
/// A decimal number such as `60`, `-1` or `0.5`; the position is unchanged
/// when there is none.
fn NotationCursor::read_number(
  self : NotationCursor,
) -> Double raise SourceProblem {
  guard decimal_at(self.input, self.pos, offset=self.offset)
    is Some((value, end)) else {
    raise self.mistake(self.pos, "expected number")
  }
  self.pos = end
  value
}

///|
/// What can be written inside the quotes besides names, each as it is written
/// there. Nothing but this list says so: a mark that the reader learns has to be
/// added here.
pub fn notation_marks() -> Array[Term] {
  let mark = (name : String, description : String) => Term::{
    name,
    description,
  }
  [
    mark("bd sd", "one after the other: the steps share the cycle evenly"),
    mark("~", "a rest"),
    mark("[bd sd]", "several steps in the time of one"),
    mark("<bd sd>", "one step per cycle, in turn"),
    mark("bd, hh*4", "at the same time"),
    mark("bd*2", "play it 2 times within its step"),
    mark("bd/2", "stretch it over 2 cycles"),
    mark("bd@3 sd", "make this step 3 times as long as the others"),
    mark("bd?", "drop it at random, half of the time"),
    mark(
      "bd(3,8)", "3 hits spread over 8 steps; (3,8,2) starts 2 steps into them",
    ),
    mark("{C3,Eb3,G3}", "in chord: exactly these notes"),
  ]
}
