///|
priv struct VoicingPlanConfig {
  range : @harmony.PitchRange?
  spacing : @harmony.Spacing?
  top : @harmony.TopConstraint?
  bass : @harmony.BassConstraint?
  voice_lead : @harmony.VoiceLeadingMode?
}

///|
fn VoicingPlanConfig::empty() -> VoicingPlanConfig {
  { range: None, spacing: None, top: None, bass: None, voice_lead: None, }
}

///|
fn VoicingPlanConfig::is_empty(self : VoicingPlanConfig) -> Bool {
  self.range is None &&
  self.spacing is None &&
  self.top is None &&
  self.bass is None &&
  self.voice_lead is None
}

///|
fn VoicingPlanConfig::has(
  self : VoicingPlanConfig,
  chord_method : ChordMethod,
) -> Bool {
  match chord_method {
    Range => self.range is Some(_)
    Spacing => self.spacing is Some(_)
    Top => self.top is Some(_)
    Bass => self.bass is Some(_)
    VoiceLead => self.voice_lead is Some(_)
  }
}

///|
fn MiniChordOp::chord_method(self : MiniChordOp) -> ChordMethod {
  match self {
    Range(_) => Range
    Spacing(_) => Spacing
    Top(_) => Top
    Bass(_) => Bass
    VoiceLead(_) => VoiceLead
  }
}

///|
fn MiniChordOp::method_name(self : MiniChordOp) -> String {
  self.chord_method().name()
}

///|
fn VoicingPlanConfig::with_op(
  self : VoicingPlanConfig,
  op : MiniChordOp,
  method_at : Int32,
) -> VoicingPlanConfig raise SourceProblem {
  match op {
    Range(range) => {
      guard self.range is None else {
        raise Mistake(method_at, "duplicate .range() on chord progression")
      }
      { ..self, range: Some(range), }
    }
    Spacing(spacing) => {
      guard self.spacing is None else {
        raise Mistake(method_at, "duplicate .spacing() on chord progression")
      }
      { ..self, spacing: Some(spacing), }
    }
    Top(top) => {
      guard self.top is None else {
        raise Mistake(method_at, "duplicate .top() on chord progression")
      }
      { ..self, top: Some(top), }
    }
    Bass(bass) => {
      guard self.bass is None else {
        raise Mistake(method_at, "duplicate .bass() on chord progression")
      }
      { ..self, bass: Some(bass), }
    }
    VoiceLead(mode) => {
      guard self.voice_lead is None else {
        raise Mistake(method_at, "duplicate .voiceLead() on chord progression")
      }
      { ..self, voice_lead: Some(mode), }
    }
  }
}

///|
priv struct BindingRef {
  name : String
  ref_span : MiniSpan
  def_span : MiniSpan
}

///|
/// A chord progression whose harmonic identity is preserved before voicing
/// selection and lowering to `ScoreDoc`.
priv struct HarmonicProgression {
  notation : NotationSyntax[ChordName]
  config : VoicingPlanConfig
  /// Accumulated `let` references from innermost to outermost.
  binding_refs : Array[BindingRef]
  /// Memoized realized notation shared across references with identical config.
  realized : Ref[NotationSyntax[VoicedChord]?]
}

///|
/// Compile-time authoring value: either an unrealized harmonic progression
/// or a compiled `Score`.
priv enum AuthoringValue {
  Harmony(HarmonicProgression)
  Compiled(Score)
}

///|
priv struct MiniDefinition {
  body : AuthoringValue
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
  Apply(ResolvedMiniExpr, MiniTransform[ControlValue, NotationSyntax[Int32]])
  ChordOp(ResolvedMiniExpr, MiniChordOp, Int32)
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
  transform : MiniTransform[ControlArgument, QuotedNotation],
  warnings : Array[SourceWarning],
) -> MiniTransform[ControlValue, NotationSyntax[Int32]] raise SourceProblem {
  match transform {
    Fast(n) => Fast(n)
    Slow(n) => Slow(n)
    Rev => Rev
    Iter(cycles) => Iter(cycles)
    Ply(count) => Ply(count)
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
    Slice(n, quoted) => Slice(n, quoted.parse(slice_indices(n)))
    LoopAt(cycles) => LoopAt(cycles)
    Every(n, chain) =>
      Every(n, chain.map(step => read_transform_controls(step, warnings)))
    Jux(chain) =>
      Jux(chain.map(step => read_transform_controls(step, warnings)))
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
fn Parser::resolve_mini_expr(
  self : Parser,
  expr : MiniExpr,
) -> ResolvedMiniExpr raise SourceProblem {
  let node : ResolvedMiniExprNode = match expr.node {
    Literal(Sound, quoted) => Sounds(quoted.parse(sound_names(self.catalog)))
    Literal(Note, quoted) => Notes(quoted.parse(pitches()))
    Literal(Chord, quoted) => Chords(quoted.parse(chord_names()))
    Silence => Silence
    Stack(children) =>
      Stack(children.map(child => self.resolve_mini_expr(child)))
    Apply(child, transform) => {
      let child = self.resolve_mini_expr(child)
      Apply(child, read_transform_controls(transform, self.warnings))
    }
    ChordOp(child, op, method_at) => {
      let child = self.resolve_mini_expr(child)
      ChordOp(child, op, method_at)
    }
    Instruments(child, quoted) => {
      let child = self.resolve_mini_expr(child)
      Instruments(child, quoted.parse(voice_names(self.catalog)), quoted.at)
    }
    Reference(name) =>
      match unique_definition(self.bindings.get(name).iter(), false) {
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
fn collect_chord_steps(
  layers : Array[NotationLayer[ChordName]],
  steps : Array[@harmony.HarmonicStep],
  spans : Array[MiniSpan],
) -> Unit raise SourceProblem {
  for layer in layers {
    for step in layer.steps.all() {
      match step.body {
        Rest(_) => ()
        Word(chord, span) => {
          match chord.atom {
            Named(chord=h_chord, root=None) => steps.push(Named(h_chord))
            Named(root=Some(_), ..) =>
              raise Mistake(
                span.start,
                "explicit octave on '\{chord.name}' cannot be combined with chord voicing constraints; omit the octave or use {...}",
              )
            Explicit(voicing) => steps.push(Explicit(voicing))
          }
          spans.push(span)
        }
        Group(inner, group_span) => {
          guard inner.length() == 1 else {
            raise Mistake(
              group_span.start,
              "parallel layers inside [...] are not supported with chord voicing constraints",
            )
          }
          for modifier in step.modifiers {
            match modifier.kind {
              Repeat(_) | Euclid(_, ..) =>
                raise Mistake(
                  modifier.span.start,
                  "group repetition or Euclidean distribution is not supported with chord voicing constraints",
                )
              Slow(_) | Degrade(_) => ()
            }
          }
          collect_chord_steps(inner, steps, spans)
        }
      }
    }
  }
}

///|
fn map_chord_layer(
  layer : NotationLayer[ChordName],
  realized : Array[@harmony.Voicing],
) -> NotationLayer[VoicedChord] {
  let mut cursor = 0
  fn map_layer(sub : NotationLayer[ChordName]) -> NotationLayer[VoicedChord] {
    fn map_step(step : NotationStep[ChordName]) -> NotationStep[VoicedChord] {
      let body : NotationBody[VoicedChord] = match step.body {
        Rest(span) => Rest(span)
        Word(chord, span) => {
          let voicing = realized[cursor]
          cursor += 1
          Word(
            { name: chord.name, notes: voicing.pitches().map(p => p.number()), },
            span,
          )
        }
        Group(inner, span) => Group(inner.map(map_layer), span)
      }
      { body, modifiers: step.modifiers, weight: step.weight, }
    }

    let steps : LayerSteps[VoicedChord] = match sub.steps {
      EqualSlots(items) => EqualSlots(items.map(map_step))
      RelativeDurations(weighted) => RelativeDurations(weighted.map(map_step))
    }
    { steps, span: sub.span, }
  }

  map_layer(layer)
}

///|
fn HarmonicProgression::plan_notation(
  self : HarmonicProgression,
  builder : MiniDocBuilder,
) -> NotationSyntax[VoicedChord] raise SourceProblem {
  if self.realized.val is Some(cached) {
    return cached
  }
  guard builder.planner.plans < MAX_SCORE_PLANS else {
    raise Mistake(
      self.notation.content.start,
      "too many voiced chord progressions in score (limit \{MAX_SCORE_PLANS})",
    )
  }
  builder.planner.plans += 1
  let mode : @harmony.VoiceLeadingMode = self.config.voice_lead.unwrap_or(
    Independent,
  )
  let constraints = @harmony.VoicingConstraints(
    range?=self.config.range,
    spacing?=self.config.spacing,
    bass?=self.config.bass,
    top?=self.config.top,
  )
  let realized_layers : Array[NotationLayer[VoicedChord]] = []
  for layer in self.notation.layers {
    let steps : Array[@harmony.HarmonicStep] = []
    let spans : Array[MiniSpan] = []
    collect_chord_steps([layer], steps, spans)
    let (realized, stats) = @harmony.plan_progression(steps, constraints, mode) catch {
      err => {
        let at = spans
          .get(err.step())
          .map_or(self.notation.content.start, s => s.start)
        raise Mistake(at, "\{err}")
      }
    }
    builder.planner.evaluations += stats.evaluations
    guard builder.planner.evaluations <= MAX_SCORE_EVALUATIONS else {
      raise Mistake(
        self.notation.content.start,
        "chord voicing planning exceeded score evaluation budget (\{MAX_SCORE_EVALUATIONS})",
      )
    }
    realized_layers.push(map_chord_layer(layer, realized))
  }
  let voiced : NotationSyntax[VoicedChord] = {
    content: self.notation.content,
    layers: realized_layers,
  }
  self.realized.val = Some(voiced)
  voiced
}

///|
fn HarmonicProgression::realize(
  self : HarmonicProgression,
  builder : MiniDocBuilder,
) -> Score raise SourceProblem {
  let mut doc = if self.config.is_empty() {
    builder.literal_doc(self.notation, (b, chord, span) => {
      b.voiced_chord_doc(chord.default_voiced(span), span)
    })
  } else {
    let voiced = self.plan_notation(builder)
    builder.literal_doc(voiced, MiniDocBuilder::voiced_chord_doc)
  }
  // Wrap accumulated `let` references from innermost to outermost.
  for binding in self.binding_refs {
    let id = builder.atom_id_at(
      "binding",
      binding.name,
      binding.ref_span.start,
      binding.ref_span.end,
    )
    doc = builder.reference_doc(
      id,
      binding.name,
      binding.ref_span.start,
      binding.ref_span.end,
      binding.def_span,
      doc,
    )
  }
  Notes(NoteDoc(doc))
}

///|
fn compile_authoring_value(
  expr : ResolvedMiniExpr,
  builder : MiniDocBuilder,
) -> AuthoringValue raise SourceProblem {
  match expr.node {
    Chords(notation) =>
      Harmony({
        notation,
        config: VoicingPlanConfig::empty(),
        binding_refs: [],
        realized: Ref(None),
      })
    Reference(name, definition) =>
      match definition.body {
        Harmony(prog) => {
          let refs = prog.binding_refs.copy()
          refs.push({
            name,
            ref_span: expr.span,
            def_span: definition.name_span,
          })
          Harmony({ ..prog, binding_refs: refs, })
        }
        Compiled(score) => {
          let id = builder.atom_id_at(
            "binding",
            name,
            expr.span.start,
            expr.span.end,
          )
          Compiled(
            score.map(body => {
              builder.reference_doc(
                id,
                name,
                expr.span.start,
                expr.span.end,
                definition.name_span,
                body,
              )
            }),
          )
        }
      }
    ChordOp(child, op, method_at) =>
      match compile_authoring_value(child, builder) {
        Harmony(prog) =>
          Harmony({
            ..prog,
            config: prog.config.with_op(op, method_at),
            realized: Ref(None),
          })
        Compiled(_) =>
          raise Mistake(
            method_at,
            ".\{op.method_name()}() can only be applied to a chord progression before time transforms or .s()",
          )
      }
    Sounds(notation) =>
      Compiled(
        Hits(builder.literal_doc(notation, MiniDocBuilder::sound_name_doc)),
      )
    Notes(notation) =>
      Compiled(
        Notes(NoteDoc(builder.literal_doc(notation, MiniDocBuilder::pitch_doc))),
      )
    Silence => {
      let id = builder.atom_id_at(
        "silence",
        "~",
        expr.span.start,
        expr.span.end,
      )
      Compiled(Silent(builder.rest_doc(id)))
    }
    Stack(children) =>
      Compiled(
        Score::stack(
          builder,
          children.map(child => compile_score(child, builder)),
        ),
      )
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
      Compiled(Notes(notes.on(builder, instruments)))
    }
    Apply(child, transform) =>
      Compiled(
        compile_score(child, builder).map(doc => {
          apply_doc_transform(doc, transform, builder)
        }),
      )
  }
}

///|
fn compile_score(
  expr : ResolvedMiniExpr,
  builder : MiniDocBuilder,
) -> Score raise SourceProblem {
  match compile_authoring_value(expr, builder) {
    Compiled(score) => score
    Harmony(prog) => prog.realize(builder)
  }
}

///|
fn apply_doc_transform(
  doc : ScoreDoc,
  transform : MiniTransform[ControlValue, NotationSyntax[Int32]],
  builder : MiniDocBuilder,
) -> ScoreDoc raise SourceProblem {
  match transform {
    Fast(n) => builder.fast_doc(doc, n)
    Slow(n) => builder.slow_doc(doc, n)
    Rev => builder.rev_doc(doc)
    Iter(cycles) => builder.iter_doc(doc, cycles)
    Ply(count) => builder.ply_doc(doc, count)
    Degrade(p) => builder.degrade_doc(doc, p)
    Control(key, value) => builder.control_value_doc(doc, key, value)
    Filter(kind, frequency_hz, resonance) => {
      let filtered = builder.control_value_doc(
        doc,
        kind.control_key(),
        frequency_hz,
      )
      match resonance {
        None => filtered
        Some(q) =>
          builder.control_value_doc(filtered, kind.resonance_control_key(), q)
      }
    }
    Slice(n, notation) => {
      let slices = builder.notation_doc(notation, (b, idx, span) => {
        b.slice_index_doc(n, idx, span)
      })
      builder.slice_doc(doc, n, slices)
    }
    LoopAt(cycles) => {
      let slowed = builder.slow_doc(doc, cycles)
      builder.scalar_control_doc(
        slowed,
        LoopCycles,
        cycles.factor().to_double(),
      )
    }
    Every(n, chain) => {
      let mut transformed = doc
      for step in chain {
        transformed = apply_doc_transform(transformed, step, builder)
      }
      builder.every_doc(doc, n, transformed)
    }
    Jux(chain) => {
      let mut transformed = doc
      for step in chain {
        transformed = apply_doc_transform(transformed, step, builder)
      }
      builder.jux_doc(doc, transformed)
    }
  }
}
