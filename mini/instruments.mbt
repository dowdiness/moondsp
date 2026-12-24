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

///|
/// The word that actually supplied the sample. Keep its position so
/// requirements follow the source, even when the first use is in reverse.
priv struct SampleUse {
  at : Int32
  sample : @sound.Sound
}

///|
fn sample_of(sound : @sound.Sound) -> @sound.Sound? {
  match sound.kind {
    Sample => Some(sound)
    Instrument => None
  }
}

///|
/// A cycle split can turn an attack into a continuation. Uniform
/// speed changes and repeated attacks preserve each note's first onset.
fn Timing::splits_cycles(self : Timing) -> Bool {
  match self {
    Iter(_) | LoopCycle(_) | Scramble(_) | Rev => true
    Fast(_) | Slow(_) | Ply(_) => false
  }
}

///|
/// Operations between a note and the point where its instrument is
/// heard. Each arm of an every expression has its own set of cycles.
priv enum NoteStep {
  Choose(NotationSyntax[@sound.Sound])
  Retime(Timing)
  Ordinary(@time.CycleCount)
  Variation(@time.CycleCount)
}

///|
/// The notation reader and onset merge are shared with playback. Apply
/// each assignment on its own clock, including earlier ones heard in gaps.
/// A complete repetition can span several cycles.
fn[T] lower_onset_notation(
  syntax : NotationSyntax[T],
  pick_sample : (T) -> @sound.Sound?,
  next_id~ : () -> @identity.PatternNodeId,
) -> @pattern.PatternDoc[SampleUse?] raise SourceProblem {
  let tree = lower_notation_to_pattern_tree(syntax, (word, span) => {
    pick_sample(word).map(sample => SampleUse::{ at: span.start, sample, })
  })
  tree.to_doc(next_id~) catch {
    error => raise lowering(error)
  }
}

///|
fn[W] voices_at_onsets(
  words : NotationSyntax[W],
  steps : @list.List[NoteStep],
  pick_sample : (W) -> @sound.Sound?,
) -> Array[SampleUse]? raise SourceProblem {
  let mut next_id = 0
  fn fresh_id() -> @identity.PatternNodeId {
    let serial = next_id
    next_id = serial + 1
    @identity.PatternNodeId::generated(serial)
  }
  let mut doc = lower_onset_notation(words, pick_sample, next_id=fresh_id)
  for step in steps {
    doc = match step {
      Choose(voices) => {
        let choices = lower_onset_notation(voices, sample_of, next_id=fresh_id)
        @pattern.PatternDoc::merge_values(
          id=fresh_id(),
          left=doc,
          right=choices,
          apply=(_, voice) => voice,
        ) catch {
          error => raise lowering(error)
        }
      }
      Retime(timing) =>
        try {
          match timing {
            Fast(factor) => doc.fast(id=fresh_id(), factor~)
            Slow(factor) => doc.slow(id=fresh_id(), factor~)
            Rev => doc.rev(id=fresh_id())
            Iter(cycles) => doc.iter(id=fresh_id(), cycles~)
            LoopCycle(span) => doc.loop_cycle(id=fresh_id(), span~)
            Scramble(scramble) => doc.scramble(id=fresh_id(), scramble~)
            Ply(count) => doc.ply(id=fresh_id(), count~)
          }
        } catch {
          error => raise lowering(error)
        }
      Ordinary(n) | Variation(n) => {
        let rest = @pattern.PatternDoc::silence(id=fresh_id())
        try {
          if step is Ordinary(_) {
            doc.every(id=fresh_id(), n~, transformed=rest)
          } else {
            rest.every(id=fresh_id(), n~, transformed=doc)
          }
        } catch {
          error => raise lowering(error)
        }
      }
    }
  }
  let choices = doc.repeating_onsets(within=cost => {
    query_excess(cost, work_limit=CAPTURE_WORK_LIMIT) is None
  }) catch {
    error => raise lowering(error)
  }
  choices.map(events => events.filter_map(choice => choice))
}

///|
/// A varying or unbounded phrase may need a different waveform on a
/// future pass. Collect candidates from the outside in, stopping at the
/// first assignment that covers every onset. Only a choice between words
/// or cycles needs the timing projection.
fn[W] phrase_samples(
  words : NotationSyntax[W],
  steps : @list.List[NoteStep],
  pick_sample : (W) -> @sound.Sound?,
  add : (SampleUse) -> Unit,
) -> Unit {
  let candidates = []
  fn consider(sample : @sound.Sound?, span : MiniSpan) -> Unit {
    if sample is Some(sample) {
      candidates.push(SampleUse::{ at: span.start, sample, })
    }
  }
  let mut assigned = false
  let mut varies = false
  for step in steps.rev() {
    guard step is Choose(voices) else { continue }
    let mut count = 0
    let coverage = voices.coverage((voice, span) => {
      consider(sample_of(voice), span)
      count += 1
    })
    if count > 1 || coverage is Partial {
      varies = true
    }
    if coverage is Continuous {
      assigned = true
      break
    }
  }
  let body = words.coverage((word, span) => {
    if !assigned {
      consider(pick_sample(word), span)
    }
  })
  if body is Silent || candidates.is_empty() {
    return
  }
  if varies ||
    steps.any(step => {
      match step {
        Ordinary(_) | Variation(_) => true
        Retime(timing) => timing.splits_cycles()
        Choose(_) => false
      }
    }) {
    // This analysis can only narrow a validated cue. If the complete
    // projection cannot be built, no candidate can safely be dropped.
    let actual = voices_at_onsets(words, steps, pick_sample) catch { _ => None }
    if actual is Some(samples) {
      samples.each(add)
      return
    }
  }
  candidates.each(add)
}
