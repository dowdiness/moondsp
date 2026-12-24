///|
/// A voice pattern that covers every step replaces the previous instrument.
/// A rest leaves the previous choice in place. A zero-pulse rhythm erases
/// its operand, even when that operand is a group.
priv enum Coverage {
  Silent
  Partial
  Continuous
}

///|
/// Of parts that follow one another.
fn Coverage::in_turn(parts : Array[Coverage]) -> Coverage {
  if parts.all(part => part is Continuous) {
    Continuous
  } else if parts.all(part => part is Silent) {
    Silent
  } else {
    Partial
  }
}

///|
/// Of layers that sound at once. They are judged one by one: two that fill
/// each other's rests still leave gaps.
fn Coverage::together(layers : Array[Coverage]) -> Coverage {
  if layers.any(layer => layer is Continuous) {
    Continuous
  } else if layers.all(layer => layer is Silent) {
    Silent
  } else {
    Partial
  }
}

///|
fn Coverage::with_gaps(self : Coverage) -> Coverage {
  match self {
    Continuous | Partial => Partial
    Silent => Silent
  }
}

///|
/// Visit possible words once in source order, without expanding repeats.
fn[W] NotationSyntax::coverage(
  self : NotationSyntax[W],
  visit : (W, MiniSpan) -> Unit,
) -> Coverage {
  fn scan(layers : Array[NotationLayer[W]]) -> Coverage {
    fn step_coverage(step : NotationStep[W]) -> Coverage {
      if step.modifiers.any(m => m.kind is Euclid(None, ..)) {
        return Silent
      }
      let body = match step.body {
        Rest(_) => Silent
        Word(word, span) => {
          visit(word, span)
          Continuous
        }
        Group(inner, _) => scan(inner)
      }
      let gaps = step.modifiers.any(m => {
        match m.kind {
          Euclid(Some(rhythm), ..) => rhythm.pulses() < rhythm.steps()
          Degrade(..) => true
          Euclid(None, ..) | Slow(_) | Repeat(_) => false
        }
      })
      if gaps {
        body.with_gaps()
      } else {
        body
      }
    }

    Coverage::together(
      layers.map(layer => {
        Coverage::in_turn(layer.steps.all().map(step_coverage))
      }),
    )
  }

  scan(self.layers)
}
