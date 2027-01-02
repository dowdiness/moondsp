///|
/// Per-score voicing planning budgets.
const MAX_SCORE_PLANS : Int32 = 1024

///|
const MAX_SCORE_EVALUATIONS : Int32 = 1048576

///|
/// Upper bound on total expanded note steps produced by one `.arp(...)` call.
const MAX_ARP_EXPANDED_STEPS : Int32 = 65536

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
    Bass | Rootless => self.bass is Some(_)
    VoiceLead => self.voice_lead is Some(_)
    Arp | Bassline => false
  }
}

///|
fn VoicingPlanConfig::with_op(
  self : VoicingPlanConfig,
  op : VoicingConstraintOp,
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
    Bass(bass) =>
      match self.bass {
        None => { ..self, bass: Some(bass), }
        Some(Rootless) =>
          raise Mistake(
            method_at, ".bass() cannot be combined with .rootless()",
          )
        Some(_) =>
          raise Mistake(method_at, "duplicate .bass() on chord progression")
      }
    Rootless =>
      match self.bass {
        None => { ..self, bass: Some(Rootless), }
        Some(Rootless) =>
          raise Mistake(method_at, "duplicate .rootless() on chord progression")
        Some(_) =>
          raise Mistake(
            method_at, ".rootless() cannot be combined with .bass()",
          )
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
  transpose : Int32
  transpose_at : Int32?
  binding_refs : @list.List[BindingRef]
  /// Cached planned steps (pre-transpose), shared across chords / arp projections.
  planned : Ref[NotationSyntax[@harmony.Voicing]?]
  realized : Ref[ExprId?]
}

///|
fn collect_chord_steps(
  layers : Array[NotationLayer[ChordName]],
  steps : Array[@harmony.HarmonicStep],
  spans : Array[MiniSpan],
) -> Unit raise SourceProblem {
  for layer in layers {
    for step in layer.steps.members() {
      match step.body {
        Rest(_) => ()
        Word(chord, span) => {
          steps.push(chord.step)
          spans.push(span)
        }
        Group(inner) => {
          guard inner.layers.length() == 1 else {
            let (open, close) = inner.slot.brackets()
            raise Mistake(
              inner.span.start,
              "parallel layers inside \{open}...\{close} are not supported with chord voicing constraints",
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
          collect_chord_steps(inner.layers, steps, spans)
        }
      }
    }
  }
}

///|
fn HarmonicProgression::plan_voicings(
  self : HarmonicProgression,
  builder : Parser,
) -> NotationSyntax[@harmony.Voicing] raise SourceProblem {
  if self.planned.val is Some(cached) {
    return cached
  }
  let result : NotationSyntax[@harmony.Voicing] = if self.config.is_empty() {
    self.notation.map_words((chord, span) => {
      let voicing = default_voicing(chord.step) catch {
        _ =>
          raise Mistake(
            span.start,
            "invalid chord '\{chord.name}': out of MIDI range",
          )
      }
      voicing
    })
  } else {
    guard builder.planner.plans < MAX_SCORE_PLANS else {
      raise Mistake(
        self.notation.span.start,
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
    // One voicing per chord, in source order.
    let voicings : Array[@harmony.Voicing] = []
    for layer in self.notation.layers {
      let steps : Array[@harmony.HarmonicStep] = []
      let spans : Array[MiniSpan] = []
      collect_chord_steps([layer], steps, spans)
      let (realized, stats) = @harmony.plan_progression(
        steps, constraints, mode,
      ) catch {
        err => {
          let at = spans
            .get(err.step())
            .map_or(self.notation.span.start, s => s.start)
          raise Mistake(at, "\{err}")
        }
      }
      builder.planner.evaluations += stats.evaluations
      guard builder.planner.evaluations <= MAX_SCORE_EVALUATIONS else {
        raise Mistake(
          self.notation.span.start,
          "chord voicing planning exceeded score evaluation budget (\{MAX_SCORE_EVALUATIONS})",
        )
      }
      voicings.append(realized)
    }
    let mut next = 0
    self.notation.map_words((_, _) => {
      let voicing = voicings[next]
      next += 1
      voicing
    })
  }
  self.planned.val = Some(result)
  result
}

///|
fn HarmonicProgression::plan_notation(
  self : HarmonicProgression,
  builder : Parser,
) -> NotationSyntax[VoicedChord] raise SourceProblem {
  self
  .plan_voicings(builder)
  .map_words((voicing, _) => {
    notes: voicing.pitches().map(pitch => pitch.number),
  })
}

///|
fn midi_pitch(note : @pitch.MidiNote) -> Pitch {
  { text: "\{note.number}", midi: note.number.to_double(), }
}

///|
fn HarmonicProgression::project_arp(
  self : HarmonicProgression,
  builder : Parser,
  pattern : QuotedNotation?,
  method_at : Int32,
) -> NotationSyntax[Pitch] raise SourceProblem {
  let planned = self.plan_voicings(builder)
  let mut expanded_steps : Int32 = 0
  match pattern {
    None =>
      planned.expand_words((step, span) => {
        let pitches = step.pitches()
        expanded_steps += pitches.length()
        guard expanded_steps <= MAX_ARP_EXPANDED_STEPS else {
          raise Mistake(
            method_at,
            "arp() expansion exceeds step limit (\{MAX_ARP_EXPANDED_STEPS})",
          )
        }
        let sub_steps : Array[NotationStep[Pitch]] = pitches.map(note => {
          body: Word(midi_pitch(note), span),
          modifiers: [],
          weight: None,
        })
        Group({
          span,
          slot: CycleShare,
          layers: [{ steps: Equal(sub_steps), span, }],
        })
      })
    Some(quoted) => {
      let arp_syntax = quoted.parse(arp_indices())
      planned.expand_words((step, chord_span) => {
        let mapped = arp_syntax.map_words_to_span(chord_span, (idx, idx_span) => {
          expanded_steps += 1
          guard expanded_steps <= MAX_ARP_EXPANDED_STEPS else {
            raise Mistake(
              method_at,
              "arp() expansion exceeds step limit (\{MAX_ARP_EXPANDED_STEPS})",
            )
          }
          guard step.at_wrapped(idx) is Some(note) else {
            raise Mistake(
              idx_span.start,
              "arp() index \{idx} shifts chord pitch out of MIDI range 0-127",
            )
          }
          midi_pitch(note)
        })
        Group(mapped)
      })
    }
  }
}

///|
fn HarmonicProgression::project_bassline(
  self : HarmonicProgression,
  range : @harmony.PitchRange?,
) -> NotationSyntax[Pitch] raise SourceProblem {
  let target_range = range.unwrap_or(@harmony.PitchRange::bass_default())
  let bass_notes : Array[@pitch.MidiNote] = []
  for layer in self.notation.layers {
    let steps : Array[@harmony.HarmonicStep] = []
    let spans : Array[MiniSpan] = []
    collect_chord_steps([layer], steps, spans)
    let planned = @harmony.plan_bassline(steps, range=target_range) catch {
      err => {
        let at = spans
          .get(err.step())
          .map_or(self.notation.span.start, s => s.start)
        raise Mistake(at, "\{err}")
      }
    }
    bass_notes.append(planned)
  }
  let mut next = 0
  self.notation.map_words((_, _) => {
    let note = bass_notes[next]
    next += 1
    midi_pitch(note)
  })
}
