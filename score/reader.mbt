///|
/// Reading a score: the events that it plays, in exact time, without a player. Events come
/// from `@pattern.Pat`. Each carries what is around it, which is read when the event is known.

///|
/// What one call may do at most, counted as `QueryCost` does.
const READ_WORK_LIMIT : Double = 4194304.0

///|
const READ_EVENT_LIMIT : Double = 65536.0

///|
/// A query calls itself for each operation, and the call stack of a browser is small.
const READ_DEPTH_LIMIT : Int32 = 512

///|
#derive(Eq, Debug)
pub(all) suberror ScoreQueryError {
  /// An exact time does not fit its numbers.
  TimeOverflow
  /// The score is nested too deep, or plays too much in the span that is asked for.
  TooLarge
}

///|
pub impl Show for ScoreQueryError with fn output(self, logger) {
  match self {
    TimeOverflow =>
      logger.write_string("the score exceeds the exact time range")
    TooLarge =>
      logger.write_string("the score plays too much to be read at once")
  }
}

///|
/// Where a note is under a name: one use of a binding.
#derive(Eq, Debug)
pub struct ReferenceAnchor {
  node_id : @identity.PatternNodeId
  label : String?
  binding : ReferenceBinding?
}

///|
/// One event of a score, in exact time. Its controls are those at the start of `part`.
#derive(Eq, Debug)
pub struct EvaluatedEvent {
  whole : @time.Span
  part : @time.Span
  value : ScoreEvent
  /// Every control that is set around it, also where a pattern of values is silent. Those set
  /// closest to the note come first.
  bound_controls : Array[@control.Control]
  reversed : Bool
  atom : @identity.SourceAtomId?
  /// The uses of names that it is in, from the outside in.
  references : Array[ReferenceAnchor]
}

///|
/// What a rhythm gives to the notes that it strikes.
#valtype
priv struct Strike {
  /// Where a slice of a sample begins and ends.
  slice : (Double, Double)?
  reversed : Bool
}

///|
/// What is around a note, from the outside in. Each pattern around it adds itself on the
/// outside, so what is inside is shared.
priv enum Around {
  Nothing
  /// Inside is the clock of a child.
  Within(@pattern.Way, Around)
  Controlled(ReadOnlyArray[@control.Control], @pattern.ControlSignal, Around)
  Referred(ReferenceAnchor, Around)
  /// A rhythm strikes what is inside, which has the clock that the rhythm has.
  Struck(Strike, Around)
}

///|
/// What `Around` comes to at one moment.
priv struct Surroundings {
  controls : Map[@control.Control, Double]
  /// The controls of each layer, from the outside in.
  bound : Array[ReadOnlyArray[@control.Control]]
  references : Array[ReferenceAnchor]
  reversed : Bool
}

///|
/// An outer value is there before an inner one.
fn apply_inner(
  controls : Map[@control.Control, Double],
  key : @control.Control,
  value : Double,
) -> Unit {
  match controls.get(key) {
    None => controls[key] = value
    Some(outer) =>
      if key.nesting() is Multiply {
        controls[key] = outer * value
      }
  }
}

///|
/// What is around a note whose visible part starts at `at`. One moment is taken from clock to
/// clock, from the outside in, and each control is read on its way.
fn Around::read_at(
  self : Around,
  at : @time.Rational,
) -> Surroundings raise @pattern.QueryError {
  let time = @clock_grid.Position()
  time.set_fraction(at.numerator, at.denominator)
  let moment = @clock_grid.Moment()
  moment.start(time, After, has_progress=true)
  let controls : Map[@control.Control, Double] = Map([])
  let bound = []
  let references = []
  // False inside an `every` that plays its other pattern by now.
  let mut is_playing = true
  let mut reversed = false
  // A struck note goes the way that the rhythm does.
  let mut is_struck = false
  for around = self {
    match around {
      Nothing => break
      Within(way, inner) => {
        if is_playing {
          is_playing = way.enter(moment)
        }
        if way.is_mirrored() && !is_struck {
          reversed = !reversed
        }
        continue inner
      }
      Controlled(keys, signal, inner) => {
        if is_playing {
          bound.push(keys)
          if signal.read_at(moment).get() is Some(value) {
            for key in keys {
              apply_inner(controls, key, value)
            }
          }
        }
        continue inner
      }
      Referred(anchor, inner) => {
        references.push(anchor)
        continue inner
      }
      Struck(strike, inner) => {
        if is_playing && strike.slice is Some((begin, end)) {
          bound.push([Begin, End])
          apply_inner(controls, Begin, begin)
          apply_inner(controls, End, end)
        }
        if !is_struck {
          reversed = reversed != strike.reversed
          is_struck = true
        }
        continue inner
      }
    }
  }
  { controls, bound, references, reversed, }
}

///|
/// A note that plays, before it is known when.
priv struct PlayedNote {
  note : @palette.Note
  atom : @identity.SourceAtomId?
  around : Around
}

///|
fn PlayedNote::read(
  self : PlayedNote,
  whole : @time.Span,
  part : @time.Span,
) -> EvaluatedEvent raise @pattern.QueryError {
  let { controls, bound, references, reversed, } = self.around.read_at(
    part.start,
  )
  let bound_controls = []
  for keys in bound.rev_iter() {
    for key in keys {
      if !bound_controls.contains(key) {
        bound_controls.push(key)
      }
    }
  }
  {
    whole,
    part,
    value: {
      note: self.note,
      controls: @pattern.ControlMap::from_iter(controls.iter()),
    },
    bound_controls,
    reversed,
    atom: self.atom,
    references,
  }
}

///|
/// Makes the notes of expressions. Expressions that share a part make it once.
priv struct NoteMaker {
  anchors : SourceAnchors?
  notes : Map[PatternExpr, @pattern.Pat[PlayedNote]]
  costs : Map[PatternExpr, NodeCost]
  seeds : Map[PatternExpr, @identity.ContentSeed]
}

///|
fn NoteMaker::NoteMaker(anchors : SourceAnchors?) -> NoteMaker {
  { anchors, notes: Map([]), costs: Map([]), seeds: Map([]), }
}

///|
fn surrounded(
  pat : @pattern.Pat[PlayedNote],
  layer : (Around) -> Around,
) -> @pattern.Pat[PlayedNote] {
  pat.map_values(note => { ..note, around: layer(note.around), })
}

///|
fn NoteMaker::make(
  self : NoteMaker,
  expr : PatternExpr,
) -> @pattern.Pat[PlayedNote] {
  expr.fold_table(table=self.notes, (expr, child) => {
    let played = note => {
      @pattern.Pat::pure({
        note,
        atom: self.anchors.bind(a => a.atom_for(expr)),
        around: Nothing,
      })
    }
    match expr.kind {
      Play(note) => played(note)
      Chord(sound, notes) =>
        @pattern.stack(
          notes
          .iter()
          .map(midi => played(@palette.Note(sound, pitch=midi.to_double())))
          .collect(),
        )
      Combine(structure) =>
        structure.play(
          child,
          entered=(note, way) => { ..note, around: Within(way, note.around), },
          dropped=(inner, pat, probability, step) => {
            let seed = if probability.is_certain() {
              0
            } else {
              degrade_rng_seed(inner.content_seed(self.seeds), step)
            }
            pat.degrade_by(probability, seed~)
          },
        )
      Reference(node_id, inner, label~) => {
        let binding = self.anchors.bind(a => a.binding_for(expr))
        let anchor = { node_id, label, binding, }
        surrounded(child(inner), around => Referred(anchor, around))
      }
      Jux(base, changed) => {
        let panned = (inner, position) => {
          let pan = @pattern.ControlSignal::of_value(position)
          surrounded(child(inner), around => Controlled([Pan], pan, around))
        }
        @pattern.stack([panned(base, -1.0), panned(changed, 1.0)])
      }
      Instruments(base, voices) => {
        let sounds = voices.play(leaf=sound => sound, seed=seed_voice_leaf)
        child(base).merge_values(sounds, (note, sound) => {
          ..note,
          note: { ..note.note, sound, },
        })
      }
      Retrigger(base, source) =>
        child(base).retrigger_structure(source.strikes(), hit=(note, strike) => {
          ..note,
          around: Struck(strike, note.around),
        })
      Control(base, control, values) => {
        let keys = control.keys()
        guard !keys.is_empty() && control_tree_has_keys(values) else {
          return child(base)
        }
        let signal = values.control_signal(control)
        surrounded(child(base), around => Controlled(keys, signal, around))
      }
    }
  })[expr]
}

///|
fn RetriggerSource::strikes(self : RetriggerSource) -> @pattern.Pat[Strike] {
  let entered = (strike : Strike, way : @pattern.Way) => {
    ..strike,
    reversed: strike.reversed != way.is_mirrored(),
  }
  match self {
    Struct(rhythm) =>
      rhythm.play(
        leaf=_ => { slice: None, reversed: false, },
        seed=seed_struct_leaf,
        entered~,
      )
    Slice(indices, count) =>
      indices.play(
        leaf=index => {
          let total = count.to_double()
          let begin = index.to_double() / total
          let end = (index + 1).to_double() / total
          { slice: Some((begin, end)), reversed: false, }
        },
        seed=index => seed_slice_leaf(count, index),
        entered~,
      )
  }
}

///|
/// A pattern over a span of a song, for `ScoreReader::of_song`.
pub struct SongSection {
  start : @time.Rational
  end : @time.Rational
  rate : @pattern.TimeScale
  priv root : PatternExpr
}

///|
pub fn SongSection::SongSection(
  start~ : @time.Rational,
  end~ : @time.Rational,
  rate~ : @pattern.TimeScale = @pattern.TimeScale::unit(),
  pattern~ : Pattern,
) -> SongSection {
  { start, end, rate, root: pattern.expr(), }
}

///|
#internal(score_compilation)
pub fn SongSection::from_expr(
  start~ : @time.Rational,
  end~ : @time.Rational,
  rate~ : @pattern.TimeScale = @pattern.TimeScale::unit(),
  root~ : PatternExpr,
) -> SongSection {
  { start, end, rate, root, }
}

///|
priv struct ReaderPart {
  /// None where one moment is too much to read already: such notes are not even made.
  notes : @pattern.Pat[PlayedNote]?
  cost : NodeCost
  start : @time.Rational
  end : @time.Rational
  rate : @pattern.TimeScale
}

///|
/// A pattern or a song that is made ready to be read, as often as wanted.
struct ScoreReader {
  parts : Array[ReaderPart]
  /// How long a song is, and whether it starts again after that. None for a pattern, which
  /// goes on without an end and has one part.
  length : (@time.Rational, Bool)?
}

///|
pub fn ScoreReader::ScoreReader(pattern : Pattern) -> ScoreReader {
  ScoreReader::of_expr(pattern.expr())
}

///|
#internal(score_compilation)
pub fn ScoreReader::of_expr(
  expr : PatternExpr,
  anchors? : SourceAnchors,
) -> ScoreReader {
  let part = NoteMaker(anchors).part(
    SongSection::from_expr(
      start=@time.Rational::zero(),
      end=@time.Rational::zero(),
      root=expr,
    ),
  )
  { parts: [part], length: None, }
}

///|
/// The `sections` over `duration` cycles, which `repeat` as a whole or not. Each section
/// starts at its own cycle 0, each time it plays.
pub fn ScoreReader::of_song(
  sections : ArrayView[SongSection],
  duration~ : @time.Rational,
  repeat~ : Bool = false,
  anchors? : SourceAnchors,
) -> ScoreReader {
  let maker = NoteMaker(anchors)
  let parts = sections.iter().map(section => maker.part(section)).collect()
  { parts, length: Some((duration, repeat)), }
}

///|
fn NoteMaker::part(self : NoteMaker, section : SongSection) -> ReaderPart {
  let { start, end, rate, root, } = section
  let cost = expr_node_cost_table(root, self.anchors, table=self.costs)[root]
  let { work, depth, .. } = cost.to_query_cost(0.0, from_cycle_start=true)
  let is_readable = work <= READ_WORK_LIMIT && depth <= READ_DEPTH_LIMIT
  let notes = if is_readable { Some(self.make(root)) } else { None }
  { notes, cost, start, end, rate, }
}

///|
/// What is still allowed in one call.
priv struct ReadBudget {
  mut work : Double
  mut events : Double
}

///|
fn ReadBudget::spend(
  self : ReadBudget,
  work~ : Double,
  events~ : Double,
) -> Unit raise ScoreQueryError {
  self.work -= work
  self.events -= events
  guard self.work >= 0.0 && self.events >= 0.0 else { raise TooLarge }
}

///|
/// Add the events of this part over `during` where its cycle 0 is at `origin`.
fn ReaderPart::read_into(
  self : ReaderPart,
  during : @time.Span,
  origin : @time.Rational,
  budget : ReadBudget,
  into : Array[EvaluatedEvent],
) -> Unit raise ScoreQueryError {
  guard self.notes is Some(notes) else { raise TooLarge }
  try {
    let placement = @pattern.Placement(origin~, rate=self.rate)
    let own = placement.to_local_time(during)
    let { work, .. } = self.cost.to_query_cost(
      own.end.to_double() - own.start.to_double(),
      from_cycle_start=own.start.is_integer(),
    )
    budget.spend(work~, events=0.0)
    let events = notes.query(own)
    budget.spend(work=0.0, events=events.length().to_double())
    for event in events {
      // All notes come from `Pat::pure`, which gives each of them a whole.
      guard event.whole is Some(whole) else { continue }
      let read = event.value.read(whole, event.part)
      into.push({
        ..read,
        whole: placement.to_parent_time(whole),
        part: placement.to_parent_time(event.part),
      })
    }
  } catch {
    TooLarge => raise TooLarge
    _ => raise TimeOverflow
  }
}

///|
/// The events of the first cycle, or of a chosen span, each with its controls at the start of
/// its visible part.
pub fn ScoreReader::events(
  self : ScoreReader,
  during~ : @time.Span = first_cycle,
) -> Array[EvaluatedEvent] raise ScoreQueryError {
  let events = []
  let budget = { work: READ_WORK_LIMIT, events: READ_EVENT_LIMIT, }
  guard !during.is_empty() else { return events }
  guard self.length is Some((duration, repeat)) else {
    self.parts[0].read_into(during, @time.Rational::zero(), budget, events)
    return events
  }
  guard duration.is_positive() else { return events }
  let (first, last) = if repeat {
    try
      (during.start.div_checked(duration), during.end.div_checked(duration))
    catch {
      _ => raise TimeOverflow
    } noraise {
      (start, end) => (start.floor(), end.floor())
    }
  } else {
    (0L, 0L)
  }
  for pass in first..<=last {
    budget.spend(work=1.0 + self.parts.length().to_double(), events=0.0)
    try {
      let origin = duration.mul_checked(@time.Rational::from_int64(pass))
      let song = @time.Span(origin, origin.add_checked(duration))
      guard during.overlap(song) is Some(during) else { continue }
      for part in self.parts {
        let start = origin.add_checked(part.start)
        let section = @time.Span(start, origin.add_checked(part.end))
        if section.overlap(during) is Some(during) {
          part.read_into(during, start, budget, events)
        }
      }
    } catch {
      TooLarge => raise TooLarge
      _ => raise TimeOverflow
    }
  }
  events
}
