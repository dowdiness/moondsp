///|
#derive(Eq, Hash)
priv struct ExprId(Int32)

///|
priv struct MiniDefinition[A] {
  body : A
  name_span : MiniSpan
}

///|
priv struct ResolvedMiniExpr {
  span : MiniSpan
  /// The dot of the method that makes it. All that one call makes has the same.
  dot : Int32?
  node : ResolvedMiniExprNode
  /// How many expressions are inside each other here, with this one.
  depth : Int32
  visits : Int32
  /// The sounds written in it, for `.param`.
  sounds : ReadOnlyArray[@palette.Sound]
  has_effect : Bool
}

///|
/// Whether the effects in one side of a stack are those in the others too.
priv enum Sides {
  /// Each side has effects of its own.
  Apart
  /// One side only adds notes to the other. They go to the effects that are there.
  Joined
}

///|

///|
/// Which source-map atom kind backs a resolved `Notes` expression.
#valtype
priv enum NoteOrigin {
  /// Authored directly in `note("...")`.
  NoteAtom
  /// Projected from `chord("...")` via `.arp(...)` or `.bassline(...)`.
  ChordAtom
}

///|
priv enum ResolvedMiniExprNode {
  Sounds(NotationSyntax[@palette.Sound])
  Notes(NotationSyntax[Pitch], origin~ : NoteOrigin)
  Chords(NotationSyntax[VoicedChord])
  Silence
  Stack(Array[ExprId], sides~ : Sides)
  /// These in turn, each for so many cycles.
  Cat(Array[(ExprId, @time.CycleCount)])
  Reference(String, MiniDefinition[ExprId])
  Apply(ExprId, ResolvedTransform)
  Instruments(ExprId, NotationSyntax[@palette.Sound])
}

///|
/// Operations that move or repeat onsets, independent of the payload.
/// A note and the choice of instrument at that note share this clock.
priv enum Timing {
  Fast(@pattern.TimeScale)
  Slow(@pattern.TimeScale)
  Shift(@time.Rational)
  Rev
  Iter(@time.CycleCount)
  LoopCycle(@time.CycleLoop)
  Scramble(@pattern.Scramble)
  Ply(@pattern.PlyCount)
}

///|
priv enum ResolvedTransform {
  Timing(Timing)
  Transpose(Int32)
  Degrade(@pattern.Probability)
  Control(@score.ScoreControl, ControlValue)
  Slice(Int32, NotationSyntax[Int32])
  Struct(NotationSyntax[Bool])
  Every(@time.CycleCount, ExprId)
  Jux(ExprId)
  Effect(EffectCall[GivenValue])
}

///|
/// A control argument as read: its quoted notation parsed, and every value in
/// its control's domain.
type ControlValue = MiniValue[NotationSyntax[ControlNumber]]

///|
/// What an author reads when a control value is outside its domain.
fn control_domain_message(
  called : TransformMethod,
  key : @control.Control,
) -> String {
  let what = match key {
    LowpassResonance | HighpassResonance => "a resonance"
    LowpassCutoff | HighpassCutoff => "a frequency in Hz"
    Attack | Hold | Decay | Release => "seconds"
    VibratoDepth => "a depth in semitones"
    VibratoRate => "a rate in Hz"
    _ => "a value"
  }
  // Only finite numbers are read, so what is refused is outside a domain.
  guard! key.domain_text() is Some(domain)
  "\{called.name()}() expects \{what} \{domain}"
}

///|
/// Above it, `.gain` makes a sound louder than its instrument was made for.
const UNITY_GAIN : Double = 1.0

///|
/// Read the numbers of the control that a score calls `name`. A signal inside
/// quotes is only suggested when removing them gives one complete signal whose
/// ends the control `admits`. Keep the notation error otherwise.
fn QuotedNotation::control_numbers(
  self : QuotedNotation,
  name : String,
  admits : (Double) -> Bool,
) -> NotationSyntax[ControlNumber] raise SourceProblem {
  fn signal_span() -> MiniSpan? {
    let parser = Parser(self.text, catalog=@palette.Catalog::standard())
    let value = parser.read_control_value() catch { _ => return None }
    guard value is Signal(signal) &&
      self.text[parser.pos:].trim(chars=" \t\r\n").is_empty() &&
      admits(signal.low) &&
      admits(signal.high) else {
      return None
    }
    signal.span
  }

  self.parse(control_numbers(name)) catch {
    Mistake(_, _) as problem => {
      guard signal_span() is Some(span) else { raise problem }
      let expression = self.text[span.start:span.end]
      raise Mistake(
        self.at + span.start,
        "Remove the quotes around '\{expression}' to use it as a control signal.",
      )
    }
    other => raise other
  }
}

///|
/// Reads the argument of `called` as a value of `key`. A signal stays between its two
/// range endpoints. A gain above unity records a warning.
fn ControlArgument::read(
  self : ControlArgument,
  called : TransformMethod,
  key : @control.Control,
  warnings : Array[SourceWarning],
) -> ControlValue raise SourceProblem {
  let (value, admitted) : (ControlValue, Bool) = match self.value {
    Number(number) => (Number(number), key.admits(number))
    Signal(signal) =>
      (Signal(signal), key.admits(signal.low) && key.admits(signal.high))
    Steps(quoted) => {
      let notation = quoted.control_numbers(key.name(), v => key.admits(v))
      let mut admitted = true
      notation.each_word((number, _) => {
        admitted = admitted && key.admits(number.value)
      })
      (Steps(notation), admitted)
    }
  }
  guard admitted else {
    raise Mistake(self.method_at, control_domain_message(called, key))
  }
  if key is Gain {
    let warn = (number : Double, at : Int32) => {
      if number > UNITY_GAIN {
        warnings.push(
          SourceWarning(at, "gain \{number} is above unity (1) and may clip"),
        )
      }
    }
    match value {
      Number(number) => warn(number, self.method_at)
      Signal(signal) => warn(signal.low.max(signal.high), self.method_at)
      Steps(notation) =>
        notation.each_word((number, span) => warn(number.value, span.start))
    }
  }
  value
}

///|
/// How deep expressions can be inside each other, so that what goes through them cannot
/// exhaust the stack. A `let` can use the one before it, so the syntax does not limit this.
/// JavaScript gives up at about 1500. `PLAYBACK_DEPTH_LIMIT` is much less.
const EXPRESSION_NESTING_LIMIT : Int32 = 512

///|
fn Parser::append_expression(
  self : Parser,
  span : MiniSpan,
  dot? : Int32,
  node : ResolvedMiniExprNode,
) -> ExprId raise SourceProblem {
  let mut depth = 1
  node.each_child(child => {
    depth = depth.max(self.expressions[child.0].depth + 1)
  })
  guard depth <= EXPRESSION_NESTING_LIMIT else {
    raise OverLimit(Song(Nesting(limit=EXPRESSION_NESTING_LIMIT)))
  }
  let visits = self.expanded_visits(node)
  let id = ExprId(self.expressions.length())
  let sounds = self.written_sounds(node)
  let has_effect = self.has_effect(node)
  self.expressions.push({ span, dot, node, depth, visits, sounds, has_effect, })
  id
}

///|
fn ControlArgument::read_declared(
  self : ControlArgument,
  control : @palette.DeclaredControl,
) -> ControlValue raise SourceProblem {
  fn admit(value : Double, at : Int32) -> Unit raise SourceProblem {
    if control.refusing(value) is Some((sound, spec)) {
      raise Mistake(
        at,
        "control '\{control.name}' on instrument '\{sound.name()}' expects a value between \{spec.min} and \{spec.max}, got \{value}",
      )
    }
  }

  match self.value {
    Number(number) => {
      admit(number, self.method_at)
      Number(number)
    }
    Signal(signal) => {
      admit(signal.low, self.method_at)
      admit(signal.high, self.method_at)
      Signal(signal)
    }
    Steps(quoted) => {
      let notation = quoted.control_numbers(control.name, value => {
        control.refusing(value) is None
      })
      notation.each_word((number, span) => admit(number.value, span.start))
      Steps(notation)
    }
  }
}

///|
/// The sounds written in `pattern`, where notes and chords write the default
/// one. A sound that a later `.s` always replaces is left out. Nothing else is
/// foreseen: what a sound plays may still change after this call, so rests in
/// the notes, `.every` and the like leave every written sound in. Layers are
/// judged one by one, so two that fill each other's rests still count as
/// resting.
fn Parser::written_sounds(
  self : Parser,
  node : ResolvedMiniExprNode,
) -> ReadOnlyArray[@palette.Sound] {
  let sounds : Array[@palette.Sound] = []
  fn add(more : ReadOnlyArray[@palette.Sound]) -> Unit {
    for sound in more {
      if !sounds.contains(sound) {
        sounds.push(sound)
      }
    }
  }

  let of = (id : ExprId) => self.expressions[id.0].sounds
  match node {
    Silence => ()
    Notes(_, ..) | Chords(_) => sounds.push(self.catalog.default_sound())
    Sounds(words) => ignore(words.coverage((sound, _) => add([sound])))
    Instruments(base, words) =>
      if !(words.coverage((sound, _) => add([sound])) is Continuous) {
        add(of(base))
      }
    Stack(children, ..) =>
      for child in children {
        add(of(child))
      }
    Cat(parts) =>
      for part in parts {
        add(of(part.0))
      }
    Reference(_, { body, .. }) => return of(body)
    Apply(base, Every(_, branch) | Jux(branch)) => {
      add(of(base))
      add(of(branch))
    }
    Apply(base, _) => return of(base)
  }
  ReadOnlyArray::from_array(sounds)
}

///|
/// The control `name` of every sound written in `child` that declares it.
/// The others have nothing to set. It is a mistake if none declares it.
fn Parser::named_control(
  self : Parser,
  child : ExprId,
  name : String,
  name_at : Int32,
) -> @palette.DeclaredControl raise SourceProblem {
  let sounds = self.expressions[child.0].sounds
  if self.catalog.declared(name, on=sounds) is Some(control) {
    return control
  }
  let names = or_list(sounds.iter().map(sound => "'\{sound.name()}'").collect())
  raise Mistake(
    name_at,
    if sounds.is_empty() {
      "'\{name}' follows a pattern that plays no sound"
    } else {
      "no control named '\{name}' on \{names}"
    },
  )
}

///|
/// Whether `sound` is of the text and has an input `name`, which then comes before
/// the method of Mini.
fn Parser::names_input(
  self : Parser,
  sound : @palette.Sound,
  name : String,
) -> Bool {
  self.catalog.instrument(sound) is Some(entry) &&
  entry.origin is Text &&
  entry.control(name) is Some(_)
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
          let shifted = sound.root.midi + delta.to_double()
          guard @pitch.RootPitch::is_valid(shifted) else {
            raise Mistake(
              method_at,
              "transposing by \{delta} semitones shifts sound \"\{sound.name()}\" out of MIDI range 0-127",
            )
          }
        })
      Notes(syntax, ..) =>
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
      Stack(children, ..) =>
        for child in children {
          check(child, delta)
        }
      Cat(parts) =>
        for part in parts {
          check(part.0, delta)
        }
      Reference(_, definition) => check(definition.body, delta)
      Instruments(base, _) => check(base, delta)
      Apply(child, transform) =>
        match transform {
          Transpose(inner) => check(child, delta + inner.to_int64())
          Every(_, branch) | Jux(branch) => {
            check(child, delta)
            check(branch, delta)
          }
          Timing(_)
          | Degrade(_)
          | Control(_, _)
          | Slice(_, _)
          | Struct(_)
          | Effect(_) => check(child, delta)
        }
    }
  }
  check(expr, offset)
}

///|
fn Parser::resolve_transform(
  self : Parser,
  span : MiniSpan,
  dot : Int32,
  child : ExprId,
  transform : MiniTransform,
) -> ExprId raise SourceProblem {
  let step : ResolvedTransform = match transform {
    Fast(n) => Timing(Fast(n))
    Slow(n) => Timing(Slow(n))
    Shift(delta) => Timing(Shift(delta))
    Rev => Timing(Rev)
    Iter(cycles) => Timing(Iter(cycles))
    LoopCycle(span) => Timing(LoopCycle(span))
    Scramble(scramble) => Timing(Scramble(scramble))
    Ply(count) => Timing(Ply(count))
    Transpose(semitones, at=method_at) => {
      self.validate_transpose(child, semitones.to_int64(), method_at)
      Transpose(semitones)
    }
    Degrade(p) => Degrade(p)
    Controls(called, settings) =>
      return settings.fold(init=child, (child, setting) => {
        let (key, argument) = setting
        let value = reading(Method::Transform(called), () => {
          argument.read(called, key, self.warnings)
        })
        let id = self.append_expression(
          span,
          dot~,
          Apply(child, Control(Common(key), value)),
        )
        if key is (Attack | Hold | Decay | Sustain | Release) {
          self.envelope_parts.push({
            id,
            child,
            part: key,
            at: argument.method_at,
          })
        }
        id
      })
    InputOr(name, name_at, input, other) => {
      let sounds = self.expressions[child.0].sounds
      let own = sounds.iter().filter(sound => self.names_input(sound, name))
      let chosen = match own.next() {
        None => other.unwrap_or_error()
        Some(sound) => {
          let others = sounds.iter().filter(s => !self.names_input(s, name))
          if others.next() is Some(another) {
            raise Mistake(
              name_at,
              "'\{name}' is an input of '\{sound.name()}' and a method of Mini for '\{another.name()}'; write it on each of them before you put them together",
            )
          }
          input
        }
      }
      return self.resolve_transform(span, dot, child, chosen)
    }
    NamedControl(name, name_at, argument) => {
      let control = self.named_control(child, name, name_at)
      Control(Declared(control), argument.read_declared(control))
    }
    Slice(n, quoted) => Slice(n, quoted.parse(slice_indices(n)))
    Struct(quoted) => Struct(quoted.parse(struct_steps()))
    LoopAt(cycles) => {
      let slowed = self.append_expression(
        span,
        dot~,
        Apply(child, Timing(Slow(cycles))),
      )
      return self.append_expression(
        span,
        dot~,
        Apply(
          slowed,
          Control(Common(LoopCycles), Number(cycles.factor.to_double())),
        ),
      )
    }
    Every(n, chain) =>
      Every(
        n,
        chain.fold(init=child, (base, op) => {
          self.resolve_transform(span, dot, base, op)
        }),
      )
    Jux(chain) =>
      Jux(
        chain.fold(init=child, (base, op) => {
          self.resolve_transform(span, dot, base, op)
        }),
      )
    Effect(call) => {
      self.check_effect(child, call)
      Effect(self.read_values(call))
    }
    Off(offset, chain) => {
      let branch = chain.fold(init=child, (base, op) => {
        self.resolve_transform(span, dot, base, op)
      })
      let shifted = if offset.is_zero() {
        branch
      } else {
        self.append_expression(span, dot~, Apply(branch, Timing(Shift(offset))))
      }
      return self.beside(span, dot, child, shifted)
    }
    Superimpose(chain) => {
      let branch = chain.fold(init=child, (base, op) => {
        self.resolve_transform(span, dot, base, op)
      })
      return self.beside(span, dot, child, branch)
    }
  }
  self.append_expression(span, dot~, Apply(child, step))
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
  let value = self.resolve_value(expr)
  self.realize(value, expr.span)
}

///|
/// `value`, which is written at `span`, as an expression that plays.
fn Parser::realize(
  self : Parser,
  value : AuthoringValue,
  span : MiniSpan,
) -> ExprId raise SourceProblem {
  match value {
    Compiled(id) => id
    Harmony(prog) => {
      let mut id = match prog.realized.val {
        Some(id) => id
        None => {
          let base = self.append_expression(
            prog.span,
            Chords(prog.plan_notation(self)),
          )
          let realized = if prog.transpose != 0 {
            let at = prog.transpose_at.unwrap_or(span.start)
            self.validate_transpose(base, prog.transpose.to_int64(), at)
            self.append_expression(span, Apply(base, Transpose(prog.transpose)))
          } else {
            base
          }
          prog.realized.val = Some(realized)
          realized
        }
      }
      for binding in prog.binding_refs.rev() {
        id = self.append_expression(
          binding.ref_span,
          Reference(binding.name, { body: id, name_span: binding.def_span, }),
        )
      }
      self.harmonies[id] = span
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
    Literal(Sound, quoted) => Sounds(quoted.parse(sounds_of(self.catalog)))
    Literal(Note, quoted) => Notes(quoted.parse(pitches()), origin=NoteAtom)
    Literal(Chord, quoted) =>
      return Harmony({
        span: expr.span,
        notation: quoted.parse(chord_names()),
        config: VoicingPlanConfig::empty(),
        transpose: 0,
        transpose_at: None,
        binding_refs: @list.List([]),
        planned: Ref(None),
        realized: Ref(None),
      })
    ChordOp(child, op, at, input~, dot~) => {
      let value = self.resolve_value(child)
      if input is Some((name, input)) {
        let of_chord = value is Harmony(_) &&
          !self.names_input(self.catalog.default_sound(), name)
        if !of_chord {
          let child = self.realize(value, child.span)
          return Compiled(self.resolve_transform(expr.span, dot, child, input))
        }
      }
      let op = op.unwrap_or_error()
      return reading(Method::Chord(op.called()), () => {
        guard value is Harmony(prog) else {
          raise Mistake(
            at, "a chord voicing method must come right after chord(...) or another voicing method",
          )
        }
        match op {
          Constraint(constraint) =>
            Harmony({
              ..prog,
              config: prog.config.with_op(constraint, at),
              planned: Ref(None),
              realized: Ref(None),
            })
          Project(projection) => {
            let notes = match projection {
              Arp(pattern) => prog.project_arp(self, pattern, at)
              Bassline(range) => prog.project_bassline(range)
            }
            let mut id = self.append_expression(
              expr.span,
              dot~,
              Notes(notes, origin=ChordAtom),
            )
            if prog.transpose != 0 {
              let t_at = prog.transpose_at.unwrap_or(at)
              self.validate_transpose(id, prog.transpose.to_int64(), t_at)
              id = self.append_expression(
                expr.span,
                dot~,
                Apply(id, Transpose(prog.transpose)),
              )
            }
            for binding in prog.binding_refs.rev() {
              id = self.append_expression(
                binding.ref_span,
                Reference(binding.name, {
                  body: id,
                  name_span: binding.def_span,
                }),
              )
            }
            Compiled(id)
          }
        }
      })
    }
    Silence => Silence
    Stack(children) =>
      Stack(children.map(child => self.resolve(child)), sides=Apart)
    Cat(parts) => Cat(parts.map(part => (self.resolve(part.0), part.1)))
    Apply(child, Transpose(semitones, at=method_at), dot~) => {
      let value = self.resolve_value(child)
      match value {
        Harmony(prog) =>
          return Harmony({
            ..prog,
            transpose: prog.transpose + semitones,
            transpose_at: Some(method_at),
            realized: Ref(None),
          })
        Compiled(id) =>
          return Compiled(
            self.resolve_transform(
              expr.span,
              dot,
              id,
              Transpose(semitones, at=method_at),
            ),
          )
      }
    }
    Apply(child, transform, dot~) =>
      return Compiled(
        self.resolve_transform(expr.span, dot, self.resolve(child), transform),
      )
    Instruments(child, quoted, dot~) => {
      let child = self.resolve(child)
      let node = ResolvedMiniExprNode::Instruments(
        child,
        quoted.parse(sounds_of(self.catalog)),
      )
      return Compiled(self.append_expression(expr.span, dot~, node))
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
        Err(_) => raise self.undefined(name, expr.span.start)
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
    Sounds(_) | Notes(_, ..) | Chords(_) | Silence => ()
    Reference(_, definition) => visit(definition.body)
    Stack(children, ..) =>
      for child in children {
        visit(child)
      }
    Cat(parts) =>
      for part in parts {
        visit(part.0)
      }
    Instruments(child, _) => visit(child)
    Apply(child, transform) => {
      visit(child)
      match transform {
        Every(_, branch) | Jux(branch) => visit(branch)
        Timing(_)
        | Transpose(_)
        | Degrade(_)
        | Control(_, _)
        | Slice(_, _)
        | Struct(_)
        | Effect(_) => ()
      }
    }
  }
}

///|
/// The expressions that `body` plays. A part of an envelope that changes nothing in
/// them is refused.
fn Parser::played(
  self : Parser,
  body : PlayBody[ExprId],
) -> FixedArray[Bool] raise SourceProblem {
  let live = reachable_expressions(self.expressions, body)
  self.check_envelope_parts(live, body)
  live
}

///|
/// Children precede parents. One reverse pass marks every dependency, even
/// when two branches use the same definition or the song repeats a section.
fn reachable_expressions(
  expressions : Array[ResolvedMiniExpr],
  body : PlayBody[ExprId],
) -> FixedArray[Bool] {
  let live = FixedArray::make(expressions.length(), false)
  body.each_root(root => live[root.0] = true)
  for i = expressions.length() - 1; i >= 0; i = i - 1 {
    if !live[i] {
      continue
    }
    expressions[i].node.each_child(child => live[child.0] = true)
  }
  live
}

///|
fn PlayBody::each_root(
  self : PlayBody[ExprId],
  visit : (ExprId) -> Unit,
) -> Unit {
  match self {
    Pattern(root) => visit(root)
    Arrangement(song, _) =>
      for part in song.occurrences() {
        for layer in part.section.layers() {
          visit(layer.content)
        }
      }
  }
}

///|
/// A method such as `.decay(…)` that `id` applies to `child`.
priv struct EnvelopePart {
  id : ExprId
  child : ExprId
  part : @control.Control
  at : Int32
}

///|
/// What an expression is played with, over all the ways in which it is used: whether
/// its own sounds are heard, and those that a later `.s` chooses.
priv struct PlayedWith {
  own : Bool
  chosen : ReadOnlyArray[@palette.Sound]
}

///|
fn PlayedWith::or(self : PlayedWith, other : PlayedWith) -> PlayedWith {
  let chosen = self.chosen[:].to_owned()
  for sound in other.chosen {
    if !chosen.contains(sound) {
      chosen.push(sound)
    }
  }
  { own: self.own || other.own, chosen: ReadOnlyArray::from_array(chosen), }
}

///|
/// Refuse a part of an envelope if a score can change that of none of the sounds that
/// play it. A later `.s` can still choose them, so this is known only from the whole
/// body: parents, which have it, come after their children.
fn Parser::check_envelope_parts(
  self : Parser,
  live : FixedArray[Bool],
  body : PlayBody[ExprId],
) -> Unit raise SourceProblem {
  guard !self.envelope_parts.is_empty() else { return }
  let unused : PlayedWith = { own: false, chosen: [], }
  let played = FixedArray::make(live.length(), unused)
  body.each_root(root => played[root.0] = { own: true, chosen: [], })
  for i = live.length() - 1; i >= 0; i = i - 1 {
    guard live[i] else { continue }
    let node = self.expressions[i].node
    let mut inside = played[i]
    if inside.own && node is Instruments(_, words) {
      let chosen : Array[@palette.Sound] = []
      let coverage = words.coverage((sound, _) => chosen.push(sound))
      inside = PlayedWith::{
        own: !(coverage is Continuous),
        chosen: inside.chosen,
      }.or({ own: false, chosen: ReadOnlyArray::from_array(chosen), })
    }
    node.each_child(child => played[child.0] = played[child.0].or(inside))
  }
  let mut first : (Int32, String)? = None
  for each in self.envelope_parts {
    guard live[each.id.0] && !(first is Some((at, _)) && at <= each.at) else {
      continue
    }
    let heard = played[each.id.0]
    let sounds = if heard.own {
      PlayedWith::{ own: true, chosen: self.expressions[each.child.0].sounds, }.or(
        heard,
      ).chosen
    } else {
      heard.chosen
    }
    if !sounds.is_empty() &&
      sounds.all(sound => self.catalog.shaping(sound) is Fixed) {
      let names = or_list(
        sounds.iter().map(sound => "'\{sound.name()}'").collect(),
      )
      first = Some(
        (
          each.at,
          ".\{each.part}(...) changes nothing here: a score cannot change the envelope of \{names}",
        ),
      )
    }
  }
  if first is Some((at, message)) {
    raise Mistake(at, message)
  }
}

///|
/// A name where a pattern stands that no `let` has given: one that is written
/// with its arguments, a typo of one that is given, or what the language calls it.
fn Parser::undefined(self : Parser, name : String, at : Int32) -> SourceProblem {
  if (parse_vocab(name) : Method?) is Some(called) {
    return Answered(
      at,
      "'\{name}' is a method; write it after a pattern, as in s(\"bd\").\{name}(...)",
      Meant([call_of(called)]),
    )
  }
  let calls = [
    ..calls_for(PatternCall::all()),
    ..calls_for(Arrangement::all()),
    ..calls_for(Declaration::all()),
  ]
  if calls.iter().find_first(call => call.name == name) is Some(call) {
    return Answered(at, "'\{name}' needs its parentheses", Meant([call]))
  }
  let query = name.to_lower()
  let given = [
    for given in self.bindings.keys() if query == given.to_lower() ||
    is_typo(query, given.to_lower()) => "'\{given}'"
  ]
  if !given.is_empty() {
    return Mistake(
      at,
      "undefined pattern '\{name}'; did you mean \{or_list(given)}?",
    )
  }
  match unknown_call(at, "undefined pattern", name, calls) {
    Answered(_, message, Among(_)) =>
      Mistake(at, "\{message}; define it before use")
    problem => problem
  }
}
