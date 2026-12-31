///|
/// Notation to play by its definition alone, without the reader or the score.
priv enum DefinedStep {
  Word(Int32)
  Rest
  /// `[ ... ]`
  Shares(Array[DefinedLayer])
  /// `< ... >`
  Turns(Array[DefinedLayer])
  /// `*n`
  Faster(DefinedStep, Int32)
  /// `/n`
  Slower(DefinedStep, Int32)
}

///|
/// Steps with their weights.
priv struct DefinedLayer(Array[(DefinedStep, Int32)])

///|
priv struct DefinedNote {
  start : @time.Rational
  end : @time.Rational
  pitch : Int32
}

///|
fn DefinedNote::moved(
  self : DefinedNote,
  move_ : (@time.Rational) -> @time.Rational,
) -> DefinedNote {
  { ..self, start: move_(self.start), end: move_(self.end), }
}

///|
fn DefinedLayer::weight(self : DefinedLayer) -> Int32 {
  self.0.fold(init=0, (sum, step) => sum + step.1)
}

///|
fn DefinedLayer::to_text(self : DefinedLayer) -> String {
  self.0
  .map(step => {
    let (step, weight) = step
    if weight == 1 {
      step.to_text()
    } else {
      "\{step.to_text()}@\{weight}"
    }
  })
  .join(" ")
}

///|
fn DefinedStep::to_text(self : DefinedStep) -> String {
  let layers = (layers : Array[DefinedLayer]) => {
    layers.map(DefinedLayer::to_text).join(", ")
  }
  match self {
    Word(pitch) => "\{pitch}"
    Rest => "~"
    Shares(inner) => "[\{layers(inner)}]"
    Turns(inner) => "<\{layers(inner)}>"
    Faster(step, n) => "\{step.to_text()}*\{n}"
    Slower(step, n) => "\{step.to_text()}/\{n}"
  }
}

///|
/// The notes that start in `from..<until`.
fn DefinedStep::notes(
  self : DefinedStep,
  from : @time.Rational,
  until : @time.Rational,
) -> Array[DefinedNote] {
  match self {
    Rest => []
    Word(pitch) =>
      [
        for c in from.ceil()..<until.ceil() => {
          {
            start: @time.Rational::from_int64(c),
            end: @time.Rational::from_int64(c + 1L),
            pitch,
          }
        }
      ]
    Faster(step, n) => {
      let n = @time.Rational::from_int(n)
      step.notes(from * n, until * n).map(note => note.moved(t => t / n))
    }
    Slower(step, n) => {
      let n = @time.Rational::from_int(n)
      step.notes(from / n, until / n).map(note => note.moved(t => t * n))
    }
    Shares(layers) =>
      layers
      .iter()
      .flat_map(layer => layer.notes(from, until, round=1).iter())
      .collect()
    Turns(layers) =>
      layers
      .iter()
      .flat_map(layer => layer.notes(from, until, round=layer.weight()).iter())
      .collect()
  }
}

///|
/// All steps come once in each `round` of cycles, and in the n-th round each
/// plays its own cycle n.
fn DefinedLayer::notes(
  self : DefinedLayer,
  from : @time.Rational,
  until : @time.Rational,
  round~ : Int32,
) -> Array[DefinedNote] {
  let round = @time.Rational::from_int(round)
  let slot = round / @time.Rational::from_int(self.weight())
  let notes = []
  for n in (from / round).floor()..<(until / round).ceil() {
    let n = @time.Rational::from_int64(n)
    let mut start = n * round
    for step in self.0 {
      let (step, weight) = step
      let length = slot * @time.Rational::from_int(weight)
      let at = start
      for note in step.notes(n, n + @time.Rational::one()) {
        let note = note.moved(t => at + (t - n) * length)
        if note.start >= from && note.start < until {
          notes.push(note)
        }
      }
      start = start + length
    }
  }
  notes
}

///|
/// Reads a notation out of random numbers.
priv struct NotationChoices {
  codes : Array[Int32]
  mut at : Int32
}

///|
fn NotationChoices::pick(self : NotationChoices, count : Int32) -> Int32 {
  let code = self.codes.get(self.at).unwrap_or(self.at * 7)
  self.at += 1
  (code & 0x7fffffff) % count
}

///|
fn NotationChoices::layer(
  self : NotationChoices,
  depth : Int32,
) -> DefinedLayer {
  let count = 1 + self.pick(4)
  DefinedLayer(
    Array::makei(count, _ => (self.step(depth), [1, 1, 1, 2, 3][self.pick(5)])),
  )
}

///|
fn NotationChoices::step(self : NotationChoices, depth : Int32) -> DefinedStep {
  let layers = () => {
    Array::makei([1, 1, 2][self.pick(3)], _ => self.layer(depth - 1))
  }
  let step = match self.pick(if depth > 0 { 8 } else { 4 }) {
    0 => Rest
    1 | 2 | 3 => Word(40 + self.pick(40))
    4 => Shares(layers())
    _ => Turns(layers())
  }
  match self.pick(8) {
    0 => Faster(step, 2 + self.pick(2))
    1 => Slower(step, 2 + self.pick(2))
    _ => step
  }
}

///|
/// The notes that start in the first `cycles`, in one order for both sides.
fn in_order(notes : Array[(@time.Rational, @time.Rational, Int32)]) -> String {
  notes.sort()
  notes.map(note => "\{note.0}..\{note.1} \{note.2}").join(", ")
}

///|
test "<> and [] play as they are defined, however they nest" {
  let cycles = 12
  let mut turned = 0
  @qc.quick_check_fn_error(
    fn(codes : Array[Int32]) raise {
      let layer = NotationChoices::{ codes, at: 0, }.layer(2)
      let text = layer.to_text()
      let (from, until) = (
        @time.Rational::zero(),
        @time.Rational::from_int(cycles),
      )
      let program = compiled_repeat_program("note(\"\{text}\")")
      let heard = @score.ScoreVM()
        .events(program, during=@time.Span(from, until))
        .filter(event => event.part.start == event.whole.start)
        .map(event => {
          (event.whole.start, event.whole.end, pitch_of(event.value).to_int())
        })
      let defined = layer
        .notes(from, until, round=1)
        .map(note => (note.start, note.end, note.pitch))
      if text.contains("<") && !defined.is_empty() {
        turned += 1
      }
      assert_eq(in_order(heard), in_order(defined), msg=text)
      true
    },
    max_success=400,
  )
  // Most of them have turns to get wrong.
  assert_true(turned > 100, msg="only \{turned}")
}
