///|
#derive(Eq, Hash)
priv struct ExprId(Int32)

///|
/// A receiver of `.s` cannot contain a drum, even through an alias or stack.
priv struct NoteExpr(ExprId)

///|
priv struct MiniDefinition[A] {
  body : A
  name_span : MiniSpan
}

///|
priv struct ResolvedMiniExpr {
  span : MiniSpan
  node : ResolvedMiniExprNode
  visits : Int32
  has_hits : Bool
}

///|
priv enum ResolvedMiniExprNode {
  Sounds(NotationSyntax[SoundName])
  Notes(NotationSyntax[Pitch])
  Chords(NotationSyntax[VoicedChord])
  Silence
  Stack(Array[ExprId])
  Reference(String, MiniDefinition[ExprId])
  Apply(ExprId, ResolvedTransform)
  Instruments(NoteExpr, NotationSyntax[SoundName])
}

///|
/// Operations that move or repeat onsets, independent of the payload.
/// A note and the choice of instrument at that note share this clock.
priv enum Timing {
  Fast(@pattern.TimeScale)
  Slow(@pattern.TimeScale)
  Rev
  Iter(@time.CycleCount)
  LoopCycle(@time.CycleLoop)
  Ply(@pattern.PlyCount)
}

///|
priv enum ResolvedTransform {
  Timing(Timing)
  Transpose(Int32)
  Degrade(@pattern.Probability)
  Control(@control.Control, ControlValue)
  Slice(Int32, NotationSyntax[Int32])
  Every(@time.CycleCount, ExprId)
  Jux(ExprId)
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
    ReverbSend => "room() expects a send between 0 and 1"
    DelaySend => "delay() expects a send between 0 and 1"
    Duck => "duck() expects a depth between 0 and 1"
    Sustain => "sustain() expects a level between 0 and 1"
    Begin | End => "\{key}() expects a fraction between 0 and 1"
    LowpassCutoff => "lpf() expects a finite frequency above 0"
    HighpassCutoff => "hpf() expects a finite frequency above 0"
    LowpassResonance => "lpf() expects finite resonance above 0"
    HighpassResonance => "hpf() expects finite resonance above 0"
    Note | Gain | Pan | Speed | SampleNumber =>
      "\{key}() expects a finite number"
    LoopCycles => "loopAt() expects a positive number of cycles"
    Gate => "\{key}() expects 0 or 1"
    GateRatio => "gate() expects a fraction between 0 and 1"
    Velocity => "\{key}() expects a level between 0 and 1"
    OnsetParam(_, ..) | FollowParam(_, ..) => "param() expects a finite number"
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
  let parser = Parser(self.text, catalog=@sound.Catalog::empty())
  let value = parser.read_control_value() catch { _ => return None }
  guard value is Signal(signal) &&
    self.text[parser.pos:].trim(chars=" \t\r\n").is_empty() &&
    key.admits(signal.low) &&
    key.admits(signal.high) else {
    return None
  }
  signal.span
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
fn Parser::append_expression(
  self : Parser,
  span : MiniSpan,
  node : ResolvedMiniExprNode,
) -> ExprId {
  let visits = self.expanded_visits(node)
  let has_hits = match node {
    Sounds(_) => true
    Notes(_) | Chords(_) | Silence | Instruments(_, _) => false
    Stack(children) =>
      children.iter().any(id => self.expressions[id.0].has_hits)
    Reference(_, definition) => self.expressions[definition.body.0].has_hits
    Apply(child, _) => self.expressions[child.0].has_hits
  }
  let id = ExprId(self.expressions.length())
  self.expressions.push({ span, node, visits, has_hits, })
  id
}

///|
fn ControlArgument::read_spec(
  self : ControlArgument,
  spec : @sound.ControlSpec,
  instrument_name : String,
) -> ControlValue raise SourceProblem {
  let key = spec.key()
  match self.value {
    Number(number) => {
      guard spec.admits(number) else {
        raise Mistake(
          self.method_at,
          "control '\{spec.name()}' on instrument '\{instrument_name}' expects a value between \{spec.min()} and \{spec.max()}, got \{number}",
        )
      }
      Number(number)
    }
    Signal(signal) => {
      guard spec.admits(signal.low) && spec.admits(signal.high) else {
        raise Mistake(
          self.method_at,
          "control '\{spec.name()}' on instrument '\{instrument_name}' expects a value between \{spec.min()} and \{spec.max()}",
        )
      }
      Signal(signal)
    }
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
      let mut bad : (Double, Int32)? = None
      notation.each_word((number, span) => {
        if bad is None && !spec.admits(number.value) {
          bad = Some((number.value, span.start))
        }
      })
      if bad is Some((value, at)) {
        raise Mistake(
          at,
          "control '\{spec.name()}' on instrument '\{instrument_name}' expects a value between \{spec.min()} and \{spec.max()}, got \{value}",
        )
      }
      Steps(notation)
    }
  }
}

///|
/// What the notes of one pattern may play.
priv struct NoteVoices {
  /// Chosen by the last `.s`, or the default where there is none.
  chosen : Array[SoundName]
  /// Kept from earlier where the last `.s` may rest or a `?` drops it. Layers
  /// are judged one by one, so two that fill each other's rests still count as
  /// resting. The value is only ever set on a control of the written name.
  kept : Array[@sound.Instrument]
  /// Written with `s`. A value is for those of them that have the control.
  named : Array[@sound.Instrument]
}

///|
fn Parser::note_voices(self : Parser, pattern : ExprId) -> NoteVoices {
  let voices = NoteVoices::{ chosen: [], kept: [], named: [], }
  let seen_chosen = FixedArray::make(pattern.0 + 1, false)
  let seen_kept = FixedArray::make(pattern.0 + 1, false)
  fn visit(id : ExprId, is_kept : Bool) -> Unit {
    let seen = if is_kept { seen_kept } else { seen_chosen }
    if seen[id.0] {
      return
    }
    seen[id.0] = true
    fn plays(voice : SoundName) -> Unit {
      if !is_kept {
        if !voices.chosen.contains(voice) {
          voices.chosen.push(voice)
        }
      } else if voice is Instrument(instrument) &&
        !voices.kept.contains(instrument) {
        voices.kept.push(instrument)
      }
    }

    let node = self.expressions[id.0].node
    match node {
      Notes(_) | Chords(_) => {
        let default = @sound.Instrument::default()
        plays(Instrument(self.catalog.instrument_at(default.number()).unwrap()))
      }
      Instruments(NoteExpr(base), notation) =>
        match notation.coverage((voice, _) => plays(voice)) {
          Continuous => ()
          Partial => visit(base, true)
          Silent => visit(base, is_kept)
        }
      Sounds(words) =>
        words.each_word((sound, _) => {
          if sound is Instrument(instrument) &&
            !voices.named.contains(instrument) {
            voices.named.push(instrument)
          }
        })
      Silence | Stack(_) | Reference(_, _) | Apply(_, _) =>
        node.each_child(child => visit(child, is_kept))
    }
  }

  visit(pattern, false)
  voices
}

///|
/// Whether `child` has a sound for the control `param_name`: any note, or a
/// sound written with `s` that declares it.
fn Parser::takes_named_control(
  self : Parser,
  child : ExprId,
  param_name : String,
) -> Bool {
  let { chosen, named, .. } = self.note_voices(child)
  !chosen.is_empty() ||
  named.iter().any(inst => inst.resolve_control(param_name[:]) is Some(_))
}

///|
/// The control `param_name` of each instrument that notes of `child` may play.
/// A chosen instrument must declare it and take the value. One that is only
/// kept takes the value when it can.
fn Parser::resolve_named_control(
  self : Parser,
  child : ExprId,
  param_name : String,
  name_at : Int32,
  argument : ControlArgument,
) -> Array[ResolvedTransform] raise SourceProblem {
  let { chosen, kept, named, } = self.note_voices(child)
  let steps : Array[ResolvedTransform] = []
  for inst in named {
    if !chosen.contains(Instrument(inst)) &&
      inst.resolve_control(param_name[:]) is Some(spec) {
      steps.push(Control(spec.key(), argument.read_spec(spec, inst.name())))
    }
  }
  if chosen.is_empty() && steps.is_empty() {
    raise Mistake(
      name_at,
      match named {
        [inst, ..] =>
          "instrument '\{inst.name()}' has no control named '\{param_name}'"
        [] =>
          "param(\"\{param_name}\", ...) requires an instrument; samples and silence have no instrument controls"
      },
    )
  }
  for voice in chosen {
    match voice {
      Sample(sample) =>
        raise Mistake(
          name_at,
          "sample '\{sample.name()}' has no instrument control named '\{param_name}'",
        )
      Instrument(inst) => {
        guard inst.resolve_control(param_name[:]) is Some(spec) else {
          raise Mistake(
            name_at,
            "instrument '\{inst.name()}' has no control named '\{param_name}'",
          )
        }
        steps.push(Control(spec.key(), argument.read_spec(spec, inst.name())))
      }
    }
  }
  for inst in kept {
    if !chosen.contains(Instrument(inst)) &&
      inst.resolve_control(param_name[:]) is Some(spec) {
      let value = argument.read_spec(spec, inst.name()) catch { _ => continue }
      steps.push(Control(spec.key(), value))
    }
  }
  steps
}

///|
fn Parser::validate_transpose(
  self : Parser,
  expr : ExprId,
  offset : Int64,
  method_at : Int32,
) -> Unit raise SourceProblem {
  let visited : @set.Set[(ExprId, Int64)] = @set.Set([])
  fn check(id : ExprId, delta : Int64) -> Unit raise SourceProblem {
    guard visited.insert_and_check((id, delta)) else { return }
    match self.expressions[id.0].node {
      Silence => ()
      Sounds(syntax) =>
        syntax.each_word((sound, _) => {
          match sound {
            Instrument(instrument) if !instrument.is_pitched() =>
              raise Mistake(
                method_at,
                "transpose() cannot shift unpitched sound \"\{sound.name()}\"",
              )
            Instrument(_) | Sample(_) => {
              let shifted = sound.root_pitch().midi() + delta.to_double()
              guard @pitch.RootPitch::is_valid(shifted) else {
                raise Mistake(
                  method_at,
                  "transposing by \{delta} semitones shifts sound \"\{sound.name()}\" out of MIDI range 0-127",
                )
              }
            }
          }
        })
      Notes(syntax) =>
        syntax.each_word((pitch, _) => {
          let shifted = pitch.midi + delta.to_double()
          guard @pitch.RootPitch::is_valid(shifted) else {
            raise Mistake(
              method_at,
              "transposing by \{delta} semitones shifts note \"\{pitch.text}\" out of MIDI range 0-127",
            )
          }
        })
      Chords(syntax) =>
        syntax.each_word((chord, _) => {
          for midi in chord.notes {
            guard (midi.to_int64() + delta) is (0L..<=127L) else {
              raise Mistake(
                method_at,
                "transposing by \{delta} semitones shifts chord pitch \{midi} out of MIDI range 0-127",
              )
            }
          }
        })
      Stack(children) =>
        for child in children {
          check(child, delta)
        }
      Reference(_, definition) => check(definition.body, delta)
      Instruments(NoteExpr(base), _) => check(base, delta)
      Apply(child, transform) =>
        match transform {
          Transpose(inner) => check(child, delta + inner.to_int64())
          Every(_, branch) | Jux(branch) => {
            check(child, delta)
            check(branch, delta)
          }
          Timing(_) | Degrade(_) | Control(_, _) | Slice(_, _) =>
            check(child, delta)
        }
    }
  }
  check(expr, offset)
}

///|
fn Parser::resolve_transform(
  self : Parser,
  span : MiniSpan,
  child : ExprId,
  transform : MiniTransform,
) -> ExprId raise SourceProblem {
  let step : ResolvedTransform = match transform {
    Fast(n) => Timing(Fast(n))
    Slow(n) => Timing(Slow(n))
    Rev => Timing(Rev)
    Iter(cycles) => Timing(Iter(cycles))
    LoopCycle(span) => Timing(LoopCycle(span))
    Ply(count) => Timing(Ply(count))
    Transpose(semitones, at=method_at) => {
      self.validate_transpose(child, semitones.to_int64(), method_at)
      Transpose(semitones)
    }
    Degrade(p) => Degrade(p)
    Control(key, argument) => Control(key, argument.read(key, self.warnings))
    NamedControl(param_name, name_at, argument) => {
      if self.expressions[child.0].node is Stack(children) &&
        self.takes_named_control(child, param_name) {
        let mapped = children.map(branch => {
          guard self.takes_named_control(branch, param_name) else { branch }
          self.resolve_transform(
            span,
            branch,
            NamedControl(param_name, name_at, argument),
          )
        })
        return self.append_expression(span, Stack(mapped))
      }
      let steps = self.resolve_named_control(
        child, param_name, name_at, argument,
      )
      return steps.fold(init=child, (base, step) => {
        self.append_expression(span, Apply(base, step))
      })
    }
    Filter(kind, frequency_hz, resonance) => {
      let filtered = self.resolve_transform(
        span,
        child,
        Control(kind.control_key(), frequency_hz),
      )
      return match resonance {
        Some(q) =>
          self.resolve_transform(
            span,
            filtered,
            Control(kind.resonance_control_key(), q),
          )
        None => filtered
      }
    }
    Slice(n, quoted) => Slice(n, quoted.parse(slice_indices(n)))
    LoopAt(cycles) => {
      let slowed = self.append_expression(
        span,
        Apply(child, Timing(Slow(cycles))),
      )
      return self.append_expression(
        span,
        Apply(slowed, Control(LoopCycles, Number(cycles.factor().to_double()))),
      )
    }
    Every(n, chain) =>
      Every(
        n,
        chain.fold(init=child, (base, op) => {
          self.resolve_transform(span, base, op)
        }),
      )
    Jux(chain) =>
      Jux(
        chain.fold(init=child, (base, op) => {
          self.resolve_transform(span, base, op)
        }),
      )
  }
  self.append_expression(span, Apply(child, step))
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
/// Children and earlier declarations precede their users. Each reference has
/// its own span, even when it points to the same expression as another use.
fn Parser::resolve(
  self : Parser,
  expr : MiniExpr,
) -> ExprId raise SourceProblem {
  match self.resolve_value(expr) {
    Compiled(id) => id
    Harmony(prog) => {
      let mut id = match prog.realized.val {
        Some(id) => id
        None => {
          let id = self.append_expression(
            prog.span,
            Chords(prog.plan_notation(self)),
          )
          prog.realized.val = Some(id)
          id
        }
      }
      for binding in prog.binding_refs.rev() {
        id = self.append_expression(
          binding.ref_span,
          Reference(binding.name, { body: id, name_span: binding.def_span, }),
        )
      }
      id
    }
  }
}

///|
fn Parser::resolve_value(
  self : Parser,
  expr : MiniExpr,
) -> AuthoringValue raise SourceProblem {
  let node : ResolvedMiniExprNode = match expr.node {
    Literal(Sound, quoted) => Sounds(quoted.parse(sound_names(self.catalog)))
    Literal(Note, quoted) => Notes(quoted.parse(pitches()))
    Literal(Chord, quoted) =>
      return Harmony({
        span: expr.span,
        notation: quoted.parse(chord_names()),
        config: VoicingPlanConfig::empty(),
        binding_refs: @list.List([]),
        realized: Ref(None),
      })
    ChordOp(child, op, at) => {
      guard self.resolve_value(child) is Harmony(prog) else {
        raise Mistake(
          at,
          ".\{op.method_name()}() can only be applied to a chord progression before time transforms or .s()",
        )
      }
      return Harmony({
        ..prog,
        config: prog.config.with_op(op, at),
        realized: Ref(None),
      })
    }
    Silence => Silence
    Stack(children) => Stack(children.map(child => self.resolve(child)))
    Apply(child, transform) =>
      return Compiled(
        self.resolve_transform(expr.span, self.resolve(child), transform),
      )
    Instruments(child, quoted) => {
      let child = self.resolve(child)
      let voices = quoted.parse(sound_names(self.catalog))
      guard !self.expressions[child.0].has_hits else {
        raise Mistake(
          quoted.at,
          ".s(\"...\") chooses what notes play; s(\"...\") has already chosen",
        )
      }
      Instruments(NoteExpr(child), voices)
    }
    Reference(name) =>
      match unique_definition(self.bindings.get(name).iter(), false) {
        Ok({ body: Compiled(body), name_span, }) =>
          Reference(name, { body, name_span, })
        Ok({ body: Harmony(prog), name_span, }) => {
          let binding = BindingRef::{
            name,
            ref_span: expr.span,
            def_span: name_span,
          }
          return Harmony({
            ..prog,
            binding_refs: @list.cons(binding, prog.binding_refs),
          })
        }
        Err(_) =>
          raise Mistake(
            expr.span.start,
            "undefined pattern '\{name}'; define it before use",
          )
      }
  }
  Compiled(self.append_expression(expr.span, node))
}

///|
/// Receiver first, then the transformed branch. Stack order is audible.
fn ResolvedMiniExprNode::each_child(
  self : ResolvedMiniExprNode,
  visit : (ExprId) -> Unit raise?,
) -> Unit raise? {
  match self {
    Sounds(_) | Notes(_) | Chords(_) | Silence => ()
    Reference(_, definition) => visit(definition.body)
    Stack(children) =>
      for child in children {
        visit(child)
      }
    Instruments(NoteExpr(child), _) => visit(child)
    Apply(child, transform) => {
      visit(child)
      match transform {
        Every(_, branch) | Jux(branch) => visit(branch)
        Timing(_) | Transpose(_) | Degrade(_) | Control(_, _) | Slice(_, _) =>
          ()
      }
    }
  }
}

///|
/// Children precede parents. One reverse pass marks every dependency, even
/// when two branches use the same definition or the song repeats a section.
fn reachable_expressions(
  expressions : Array[ResolvedMiniExpr],
  body : PlayBody[ExprId],
) -> FixedArray[Bool] {
  let live = FixedArray::make(expressions.length(), false)
  match body {
    Pattern(root) => live[root.0] = true
    Arrangement(song, _) =>
      for occurrence in song.occurrences() {
        for layer in occurrence.section().layers() {
          live[layer.content().0] = true
        }
      }
  }
  for i = expressions.length() - 1; i >= 0; i = i - 1 {
    if !live[i] {
      continue
    }
    expressions[i].node.each_child(child => live[child.0] = true)
  }
  live
}
