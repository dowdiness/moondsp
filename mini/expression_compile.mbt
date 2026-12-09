///|
fn MiniCallback::operation(self : MiniCallback) -> @pattern.TimeTransform {
  match self {
    Fast(n) => @pattern.TimeTransform::Fast(@pattern.TimeScale::whole(n))
    Slow(n) => @pattern.TimeTransform::Slow(@pattern.TimeScale::whole(n))
    Rev => @pattern.TimeTransform::Reverse
  }
}

///|
priv struct MiniDefinition {
  body : Score
  name_span : MiniSpan
}

///|
priv struct ResolvedMiniExpr {
  span : MiniSpan
  node : ResolvedMiniExprNode
}

///|
priv enum ResolvedMiniExprNode {
  Sounds(NotationSyntax[SoundName])
  Notes(NotationSyntax[Pitch])
  Chords(NotationSyntax[ChordName])
  Silence
  Stack(Array[ResolvedMiniExpr])
  Reference(String, MiniDefinition)
  Apply(ResolvedMiniExpr, MiniTransform[ControlValue])
  /// The instruments of `.s`, and where its argument is written.
  Instruments(ResolvedMiniExpr, NotationSyntax[VoiceName], Int32)
}

///|
/// A control argument as read: its quoted notation parsed, and every value in
/// its control's domain.
type ControlValue = MiniValue[NotationSyntax[ControlNumber]]

///|
/// What an author reads when a control value is outside its domain.
fn control_domain_message(key : @control.Control) -> String {
  match key {
    Attack | Decay | Hold | Release =>
      "\{key}() expects seconds between 0 and \{@control.MAX_SECONDS}"
    Room => "room() expects a send between 0 and 1"
    Delay => "delay() expects a send between 0 and 1"
    DelayTime => "delay() expects a finite time above 0"
    DelayFeedback => "delay() expects feedback between 0 and 0.95"
    Sustain => "sustain() expects a level between 0 and 1"
    Begin | End => "\{key}() expects a fraction between 0 and 1"
    Lpf => "lpf() expects a finite frequency above 0"
    Hpf => "hpf() expects a finite frequency above 0"
    LpfResonance => "lpf() expects finite resonance above 0"
    HpfResonance => "hpf() expects finite resonance above 0"
    Note | Gain | Pan | Speed | SampleNumber =>
      "\{key}() expects a finite number"
    Gate => "\{key}() expects 0 or 1"
    Velocity => "\{key}() expects a level between 0 and 1"
  }
}

///|
/// Advisory message when a single admitted control value lies outside the
/// control's documented range.
fn control_value_warning(key : @control.Control, value : Double) -> String? {
  guard key.documented_range() is Some((least, greatest)) else { return None }
  if value >= least && value <= greatest {
    return None
  }
  match key {
    Gain =>
      if value < least {
        Some("gain \{value} is below 0; voices reject negative gain")
      } else {
        Some("gain \{value} is above unity (1) and may clip")
      }
    Pan =>
      if value < least {
        Some(
          "pan \{value} is past the left edge (-1); voices reject pan outside -1 to 1",
        )
      } else {
        Some(
          "pan \{value} is past the right edge (1); voices reject pan outside -1 to 1",
        )
      }
    _ =>
      Some(
        "\{key} \{value} is outside its documented range (\{least} to \{greatest})",
      )
  }
}

///|
/// Advisory message when a signal's range endpoints reach outside the
/// control's documented range.
fn control_signal_warning(
  key : @control.Control,
  low : Double,
  high : Double,
) -> String? {
  guard key.documented_range() is Some((least, greatest)) else { return None }
  let min_val = low.min(high)
  let max_val = low.max(high)
  if min_val >= least && max_val <= greatest {
    return None
  }
  match key {
    Gain =>
      if min_val < least && max_val > greatest {
        Some(
          "gain signal range \{min_val} to \{max_val} exceeds 0 to 1; voices reject negative gain and values above unity may clip",
        )
      } else if min_val < least {
        Some(
          "gain signal reaches \{min_val}, below 0; voices reject negative gain",
        )
      } else {
        Some("gain signal reaches \{max_val}, above unity (1) and may clip")
      }
    Pan =>
      if min_val < least && max_val > greatest {
        Some(
          "pan signal range \{min_val} to \{max_val} exceeds -1 to 1; voices reject pan outside -1 to 1",
        )
      } else if min_val < least {
        Some(
          "pan signal reaches \{min_val}, past the left edge (-1); voices reject pan outside -1 to 1",
        )
      } else {
        Some(
          "pan signal reaches \{max_val}, past the right edge (1); voices reject pan outside -1 to 1",
        )
      }
    _ =>
      Some(
        "\{key} signal range \{min_val} to \{max_val} exceeds its documented range (\{least} to \{greatest})",
      )
  }
}

///|
/// Only suggest removing quotes when that exact edit produces one complete,
/// admissible signal for this control. Keep the notation error otherwise.
fn QuotedNotation::unquoted_signal_span(
  self : QuotedNotation,
  key : @control.Control,
) -> MiniSpan? {
  let parser = Parser(self.text)
  let value = parser.read_control_value() catch { _ => return None }
  guard value is Signal(signal) &&
    self.text[parser.pos:].trim(chars=" \t\r\n").is_empty() &&
    key.admits(signal.low) &&
    key.admits(signal.high) else {
    return None
  }
  Some(signal.span)
}

///|
/// Reads the argument as a value of `key`. A signal stays between its two
/// range endpoints. Values admitted by the control's domain but outside its
/// documented range record advisory warnings without refusing the score.
fn ControlArgument::read(
  self : ControlArgument,
  key : @control.Control,
  warnings : Array[SourceWarning],
) -> ControlValue raise SourceProblem {
  let (value, admitted) : (ControlValue, Bool) = match self.value {
    Number(number) => (Number(number), key.admits(number))
    Signal(signal) =>
      (Signal(signal), key.admits(signal.low) && key.admits(signal.high))
    Steps(quoted) => {
      let notation = quoted.parse(control_numbers(key)) catch {
        Mistake(_, _) as problem => {
          guard quoted.unquoted_signal_span(key) is Some(span) else {
            raise problem
          }
          let expression = quoted.text[span.start:span.end]
          raise Mistake(
            quoted.at + span.start,
            "Remove the quotes around '\{expression}' to use it as a control signal.",
          )
        }
        other => raise other
      }
      let mut admitted = true
      notation.each_word((number, _) => {
        admitted = admitted && key.admits(number.value)
      })
      (Steps(notation), admitted)
    }
  }
  guard admitted else {
    raise Mistake(self.method_at, control_domain_message(key))
  }
  match value {
    Number(number) =>
      if control_value_warning(key, number) is Some(message) {
        warnings.push(SourceWarning(self.method_at, message))
      }
    Signal(signal) =>
      if control_signal_warning(key, signal.low, signal.high) is Some(message) {
        warnings.push(SourceWarning(self.method_at, message))
      }
    Steps(notation) =>
      notation.each_word((number, span) => {
        if control_value_warning(key, number.value) is Some(message) {
          warnings.push(SourceWarning(span.start, message))
        }
      })
  }
  value
}

///|
fn read_transform_controls(
  transform : MiniTransform[ControlArgument],
  warnings : Array[SourceWarning],
) -> MiniTransform[ControlValue] raise SourceProblem {
  match transform {
    Fast(n) => Fast(n)
    Slow(n) => Slow(n)
    Gate(n) => Gate(n)
    Rev => Rev
    Degrade(p) => Degrade(p)
    Control(key, argument) => Control(key, argument.read(key, warnings))
    Filter(kind, frequency_hz, resonance) => {
      let frequency_hz = frequency_hz.read(kind.control_key(), warnings)
      let resonance = match resonance {
        Some(q) => Some(q.read(kind.resonance_control_key(), warnings))
        None => None
      }
      Filter(kind, frequency_hz, resonance)
    }
    Delay(send, time, feedback) => {
      let send = send.read(Delay, warnings)
      let time = match time {
        Some(t) => Some(t.read(DelayTime, warnings))
        None => None
      }
      let feedback = match feedback {
        Some(fb) => Some(fb.read(DelayFeedback, warnings))
        None => None
      }
      Delay(send, time, feedback)
    }
    Every(n, callback) => Every(n, callback)
    Jux(callback) => Jux(callback)
  }
}

///|
fn[W] QuotedNotation::parse(
  self : QuotedNotation,
  vocabulary : NotationVocabulary[W],
) -> NotationSyntax[W] raise SourceProblem {
  NotationSyntax::parse(self.text, vocabulary, at=self.at)
}

///|
/// Reads the expression's notation and control values and binds its names,
/// in source order.
fn resolve_mini_expr(
  expr : MiniExpr,
  definitions : Map[String, MiniDefinition],
  warnings : Array[SourceWarning],
) -> ResolvedMiniExpr raise SourceProblem {
  let node : ResolvedMiniExprNode = match expr.node {
    Literal(Sound, quoted) => Sounds(quoted.parse(sound_names()))
    Literal(Note, quoted) => Notes(quoted.parse(pitches()))
    Literal(Chord, quoted) => Chords(quoted.parse(chord_names()))
    Silence => Silence
    Stack(children) =>
      Stack(
        children.map(child => resolve_mini_expr(child, definitions, warnings)),
      )
    Apply(child, transform) => {
      let child = resolve_mini_expr(child, definitions, warnings)
      Apply(child, read_transform_controls(transform, warnings))
    }
    Instruments(child, quoted) => {
      let child = resolve_mini_expr(child, definitions, warnings)
      Instruments(child, quoted.parse(voice_names()), quoted.at)
    }
    Reference(name) =>
      match unique_definition(definitions.get(name).iter(), false) {
        Ok(definition) => Reference(name, definition)
        Err(_) =>
          raise Mistake(
            expr.span.start,
            "undefined pattern '\{name}'; define it before use",
          )
      }
  }
  ResolvedMiniExpr(expr.span, node)
}

///|
fn ResolvedMiniExpr::ResolvedMiniExpr(
  span : MiniSpan,
  node : ResolvedMiniExprNode,
) -> ResolvedMiniExpr {
  { span, node, }
}

///|
priv enum LayerSelection {
  Whole
  Inline
  AwaitingDeclaration(String)
  ThroughDeclaration(Set[String])
}

///|
fn compile_score(
  expr : ResolvedMiniExpr,
  builder : MiniDocBuilder,
) -> Score raise SourceProblem {
  let score : Score = match expr.node {
    Sounds(notation) =>
      Hits(builder.literal_doc(notation, MiniDocBuilder::sound_name_doc))
    Notes(notation) =>
      Notes(NoteDoc(builder.literal_doc(notation, MiniDocBuilder::pitch_doc)))
    Chords(notation) =>
      Notes(
        NoteDoc(builder.literal_doc(notation, MiniDocBuilder::chord_name_doc)),
      )
    Silence => {
      let id = builder.atom_id_at(
        "silence",
        "~",
        expr.span.start,
        expr.span.end,
      )
      Silent(builder.rest_doc(id))
    }
    Stack(children) =>
      Score::stack(
        builder,
        children.map(child => compile_score(child, builder)),
      )
    Reference(name, definition) => {
      let id = builder.atom_id_at(
        "binding",
        name,
        expr.span.start,
        expr.span.end,
      )
      definition.body.map(body => {
        builder.reference_doc(
          id,
          expr.span.start,
          expr.span.end,
          definition.name_span,
          body,
        )
      })
    }
    Instruments(child, notation, at) => {
      guard compile_score(child, builder).notes() is Some(notes) else {
        raise Mistake(
          at, ".s(\"...\") chooses the instrument of notes, and drums have none",
        )
      }
      let instruments = builder.notation_doc(
        notation,
        MiniDocBuilder::instrument_doc,
      )
      Notes(notes.on(builder, instruments))
    }
    Apply(child, transform) => {
      let score = compile_score(child, builder)
      match transform {
        Fast(n) => score.map(doc => builder.fast_doc(doc, n))
        Slow(n) => score.map(doc => builder.slow_doc(doc, n))
        Gate(factor) => score.map(doc => builder.gate_doc(doc, factor))
        Rev => score.map(doc => builder.rev_doc(doc))
        Degrade(p) => score.map(doc => builder.degrade_doc(doc, p))
        Control(key, value) =>
          score.map(doc => builder.control_value_doc(doc, key, value))
        Filter(kind, frequency_hz, resonance) =>
          score.map(doc => {
            let filtered = builder.control_value_doc(
              doc,
              kind.control_key(),
              frequency_hz,
            )
            match resonance {
              None => filtered
              Some(q) =>
                builder.control_value_doc(
                  filtered,
                  kind.resonance_control_key(),
                  q,
                )
            }
          })
        Delay(send, time, feedback) =>
          score.map(doc => {
            let with_send = builder.control_value_doc(doc, Delay, send)
            let with_time = match time {
              None => with_send
              Some(t) => builder.control_value_doc(with_send, DelayTime, t)
            }
            match feedback {
              None => with_time
              Some(fb) =>
                builder.control_value_doc(with_time, DelayFeedback, fb)
            }
          })
        Every(n, callback) =>
          score.map(doc => builder.every_doc(doc, n, callback.operation()))
        Jux(callback) =>
          score.map(doc => builder.jux_doc(doc, callback.operation()))
      }
    }
  }
  let mute = match (builder.layer, expr.node) {
    (Inline, Reference(_, _)) => true
    (ThroughDeclaration(outside), Reference(name, _)) => outside.contains(name)
    (ThroughDeclaration(_), Sounds(_) | Notes(_) | Chords(_)) => true
    _ => false
  }
  if mute {
    score.map(doc => @pattern.PatternDoc::silence(id=doc.root()))
  } else {
    score
  }
}
