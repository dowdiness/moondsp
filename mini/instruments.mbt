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
/// Visit possible words once in source order, without expanding repeats.
fn[W] NotationSyntax::coverage(
  self : NotationSyntax[W],
  visit : (W, MiniSpan) -> Unit,
) -> Coverage {
  fn scan(layers : Array[NotationLayer[W]]) -> Coverage {
    let mut any = false
    let mut full = false
    for layer in layers {
      let mut continuous = true
      for step in layer.steps.all() {
        if step.modifiers.any(m => m.kind is Euclid(None, ..)) {
          continuous = false
          continue
        }
        let body = match step.body {
          Rest(_) => Silent
          Word(word, span) => {
            visit(word, span)
            Continuous
          }
          Group(inner, _) => scan(inner)
        }
        if !(body is Silent) {
          any = true
        }
        if !(body is Continuous) ||
          step.modifiers.any(m => {
            match m.kind {
              Euclid(Some(rhythm), ..) => rhythm.pulses() < rhythm.steps()
              Degrade(..) => true
              Euclid(None, ..) | Slow(_) | Repeat(_) => false
            }
          }) {
          continuous = false
        }
      }
      if continuous {
        full = true
      }
    }
    if full {
      Continuous
    } else if any {
      Partial
    } else {
      Silent
    }
  }
  scan(self.layers)
}

///|
/// The word that actually supplied the sample. Keep its position so
/// requirements follow the source, even when the first use is in reverse.
priv struct SampleUse {
  at : Int32
  sample : @sound.Sample
}

///|
fn SoundName::sample(self : SoundName) -> @sound.Sample? {
  match self {
    Sample(sample) => Some(sample)
    Drum(_) => None
  }
}

///|
fn VoiceName::sample(self : VoiceName) -> @sound.Sample? {
  match self {
    Sample(sample) => Some(sample)
    Instrument(_) => None
  }
}

///|
/// A cycle split can turn an attack into a continuation. Uniform
/// speed changes and repeated attacks preserve each note's first onset.
fn Timing::splits_cycles(self : Timing) -> Bool {
  match self {
    Iter(_) | Rev => true
    Fast(_) | Slow(_) | Ply(_) => false
  }
}

///|
/// Operations between a note and the point where its instrument is
/// heard. Each arm of an every expression has its own set of cycles.
priv enum NoteStep {
  Choose(NotationSyntax[VoiceName])
  Retime(Timing)
  Ordinary(@time.CycleCount)
  Variation(@time.CycleCount)
}

///|
/// The notation reader and onset merge are shared with playback. Apply
/// each assignment on its own clock, including earlier ones heard in gaps.
/// A complete repetition can span several cycles.
priv struct OnsetDocBuilder {
  mut next_id : Int32
}

///|
fn OnsetDocBuilder::fresh_id(self : OnsetDocBuilder) -> @identity.PatternNodeId {
  let serial = self.next_id
  self.next_id = serial + 1
  @identity.PatternNodeId::generated(serial)
}

///|
fn OnsetDocBuilder::lower_structure(
  self : OnsetDocBuilder,
  structure : @score.PatternStructure[@pattern.PatternDoc[SampleUse?]],
) -> @pattern.PatternDoc[SampleUse?] raise @pattern.PatternDocError {
  match structure {
    Silence => @pattern.PatternDoc::silence(id=self.fresh_id())
    Sequence([only]) => only
    Sequence(docs) =>
      @pattern.PatternDoc::sequence(
        id=self.fresh_id(),
        docs=docs.iter().collect(),
      )
    Stack([only]) => only
    Stack(docs) =>
      @pattern.PatternDoc::stack(id=self.fresh_id(), docs=docs.iter().collect())
    Weighted(slots) =>
      @pattern.PatternDoc::sequence_weighted(id=self.fresh_id(), slots~)
    Reverse(doc) => doc.rev(id=self.fresh_id())
    Fast(doc, factor) => doc.fast(id=self.fresh_id(), factor~)
    Slow(doc, factor) => doc.slow(id=self.fresh_id(), factor~)
    Iter(doc, cycles) => doc.iter(id=self.fresh_id(), cycles~)
    Ply(doc, count) => doc.ply(id=self.fresh_id(), count~)
    Euclid(doc, rhythm) => doc.euclid(id=self.fresh_id(), rhythm~)
    // DegradeBy has no repeating period in `repeating_onsets`, so its RNG seed
    // does not affect periodic onset discovery.
    Degrade(doc, p, _) => doc.degrade_by(id=self.fresh_id(), p~)
    Every(base, changed, cycles) =>
      base.every(id=self.fresh_id(), n=cycles, transformed=changed)
  }
}

///|
fn[T] OnsetDocBuilder::lower_notation(
  self : OnsetDocBuilder,
  syntax : NotationSyntax[T],
  sample_of : (T) -> @sound.Sample?,
) -> @pattern.PatternDoc[SampleUse?] raise SourceProblem {
  let tree = lower_notation_to_pattern_tree(syntax, (word, span) => {
    sample_of(word).map(sample => SampleUse::{ at: span.start, sample, })
  })
  tree.fold(combine=s => self.lower_structure(s), leaf=value => {
    @pattern.PatternDoc::pure(id=self.fresh_id(), value~)
  }) catch {
    error => raise lowering(error)
  }
}

///|
fn[W] voices_at_onsets(
  words : NotationSyntax[W],
  steps : @list.List[NoteStep],
  sample_of : (W) -> @sound.Sample?,
) -> Array[SampleUse]? raise SourceProblem {
  let builder : OnsetDocBuilder = { next_id: 0, }
  let mut doc = builder.lower_notation(words, sample_of)
  for step in steps {
    doc = match step {
      Choose(voices) => {
        let choices = builder.lower_notation(voices, VoiceName::sample)
        @pattern.PatternDoc::merge_values(
          id=builder.fresh_id(),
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
            Fast(factor) => doc.fast(id=builder.fresh_id(), factor~)
            Slow(factor) => doc.slow(id=builder.fresh_id(), factor~)
            Rev => doc.rev(id=builder.fresh_id())
            Iter(cycles) => doc.iter(id=builder.fresh_id(), cycles~)
            Ply(count) => doc.ply(id=builder.fresh_id(), count~)
          }
        } catch {
          error => raise lowering(error)
        }
      Ordinary(n) | Variation(n) => {
        let rest = @pattern.PatternDoc::silence(id=builder.fresh_id())
        try {
          if step is Ordinary(_) {
            doc.every(id=builder.fresh_id(), n~, transformed=rest)
          } else {
            rest.every(id=builder.fresh_id(), n~, transformed=doc)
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
  sample_of : (W) -> @sound.Sample?,
  add : (SampleUse) -> Unit,
) -> Unit {
  let candidates = []
  fn consider(sample : @sound.Sample?, span : MiniSpan) -> Unit {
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
      consider(voice.sample(), span)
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
      consider(sample_of(word), span)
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
    let actual = voices_at_onsets(words, steps, sample_of) catch { _ => None }
    if actual is Some(samples) {
      samples.each(add)
      return
    }
  }
  candidates.each(add)
}
