///|
/// Per-score voicing planning budgets.
const MAX_SCORE_PLANS : Int32 = 32

///|
const MAX_SCORE_EVALUATIONS : Int32 = 16384

///|
priv struct ScorePlanner {
  mut plans : Int32
  mut evaluations : Int32
}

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
priv enum AuthoringValue {
  Harmony(HarmonicProgression)
  Compiled(ExprId)
}

///|
priv struct BindingRef {
  name : String
  ref_span : MiniSpan
  def_span : MiniSpan
}

///|
priv struct HarmonicProgression {
  span : MiniSpan
  notation : NotationSyntax[ChordName]
  config : VoicingPlanConfig
  binding_refs : @list.List[BindingRef]
  realized : Ref[ExprId?]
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
  realized : Array[@harmony.Voicing]?,
) -> NotationLayer[VoicedChord] raise SourceProblem {
  let mut cursor = 0
  fn map_layer(
    sub : NotationLayer[ChordName],
  ) -> NotationLayer[VoicedChord] raise SourceProblem {
    fn map_step(
      step : NotationStep[ChordName],
    ) -> NotationStep[VoicedChord] raise SourceProblem {
      let body : NotationBody[VoicedChord] = match step.body {
        Rest(span) => Rest(span)
        Word(chord, span) =>
          if realized is Some(plan) {
            let voicing = plan[cursor]
            cursor += 1
            Word({ notes: voicing.pitches().map(p => p.number()), }, span)
          } else {
            Word(chord.default_voiced(span), span)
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
  builder : Parser,
) -> NotationSyntax[VoicedChord] raise SourceProblem {
  if self.config.is_empty() {
    return {
      content: self.notation.content,
      layers: self.notation.layers.map(layer => map_chord_layer(layer, None)),
    }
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
    realized_layers.push(map_chord_layer(layer, Some(realized)))
  }
  let voiced : NotationSyntax[VoicedChord] = {
    content: self.notation.content,
    layers: realized_layers,
  }
  voiced
}
