///|
/// What is right where a call is wrong.
#derive(Eq, Debug)
pub(all) enum Answer {
  /// The calls the author may mean, or the one that is written wrongly.
  Meant(Array[Call])
  /// Nothing is near: every call that this place takes.
  Among(Array[Call])
}

///|
fn[T : Vocab] call_of(item : T) -> Call {
  item.signature().call(item.name(), T::position())
}

///|
/// Read what belongs to a call that the author has named. A mistake in it is
/// answered with how the call is written.
fn[T : Vocab, R] reading(
  item : T,
  read : () -> R raise SourceProblem,
) -> R raise SourceProblem {
  read() catch {
    Mistake(at, message) => raise Answered(at, message, Meant([call_of(item)]))
    problem => raise problem
  }
}

///|
/// A name that is none of `calls`, which are all that its place takes. `what`
/// it is comes before it, as in `unknown method`.
fn unknown_call(
  at : Int32,
  what : String,
  name : String,
  calls : Array[Call],
) -> SourceProblem {
  let message = "\{what} '\{name}'"
  let names = (calls : Array[Call]) => {
    let written = calls.map(call => {
      if call.position is (AfterSong | AfterPattern | AfterSignal) {
        "'.\{call.name}'"
      } else {
        "'\{call.name}'"
      }
    })
    or_list(written)
  }
  let close = near(name, calls, call => (call.name, call.description))
  if !close.is_empty() && close.length() <= HINT_NAMES {
    Answered(at, "\{message}; did you mean \{names(close)}?", Meant(close))
  } else if calls.length() <= HINT_NAMES {
    Answered(at, "\{message}; use \{names(calls)}", Meant(calls))
  } else {
    Answered(at, message, Among(calls))
  }
}

///|
/// The calls that the text of the score adds to those of `T`, and then those: the
/// sounds that work on a phrase, and the inputs of its other sounds and of the
/// host's.
fn[T : Vocab] Parser::calls_with_own(
  self : Parser,
  items : Array[T],
) -> Array[Call] {
  let calls : Array[Call] = []
  let add = (call : Call) => {
    if !calls.any(other => other.name == call.name) {
      calls.push(call)
    }
  }
  let own = (name, description, required, optional) => {
    add({
      name,
      position: T::position(),
      description,
      required,
      optional,
      repeated: None,
      example: None,
    })
  }
  for effect in self.catalog.effects() {
    let inputs = (is_needed : Bool) => {
      effect.inputs
      .iter()
      .filter(input => input.is_needed == is_needed)
      .map(input => argument(input.name, Control))
      .collect()
    }
    own(
      effect.name,
      "a sound of this score that works on what stands before it",
      inputs(true),
      inputs(false),
    )
  }
  for instrument in self.catalog.instruments() {
    for control in instrument.controls {
      if instrument.is_of_text || (parse_vocab(control.name) : Method?) is None {
        own(
          control.name,
          "an input of '\{instrument.sound.name()}'; \{control.default} without it",
          [argument("value", Control)],
          [],
        )
      }
    }
  }
  for call in calls_for(items) {
    add(call)
  }
  calls
}
