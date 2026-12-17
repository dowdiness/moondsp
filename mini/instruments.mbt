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
/// A chord's tones all start together. One onset per word suffices for
/// asking which instrument is in effect there.
fn MiniDocBuilder::onset(
  self : MiniDocBuilder,
  sample : @sound.Sample?,
  span : MiniSpan,
) -> @pattern.PatternDoc[SampleUse?] raise SourceProblem {
  @pattern.PatternDoc::pure(
    id=self.atom_id("onset", "word"),
    value=sample.map(sample => SampleUse::{ at: span.start, sample, }),
  )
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
fn[W] voices_at_onsets(
  words : NotationSyntax[W],
  steps : @list.List[NoteStep],
  sample_of : (W) -> @sound.Sample?,
) -> Array[SampleUse]? raise SourceProblem {
  let builder = MiniDocBuilder()
  let mut doc = builder.notation_doc(words, (b, word, span) => {
    b.onset(sample_of(word), span)
  })
  for step in steps {
    doc = match step {
      Choose(voices) => {
        let choices = builder.notation_doc(voices, (b, voice, span) => {
          b.onset(voice.sample(), span)
        })
        builder.play_on(doc, choices, (_, voice) => voice)
      }
      Retime(timing) => timing.apply(builder, doc)
      Ordinary(n) | Variation(n) => {
        let rest = builder.rest_doc(builder.atom_id("rest", "other cycles"))
        if step is Ordinary(_) {
          builder.every_doc(doc, n, rest)
        } else {
          builder.every_doc(rest, n, doc)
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
