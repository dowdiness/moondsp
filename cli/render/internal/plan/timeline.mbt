///|
#derive(Eq, @debug.Debug)
priv enum Coverage {
  Complete
  Clipped
}

///|
/// A nonempty half-open part interval after intersecting with the render.
#derive(Eq, @debug.Debug)
pub struct FrameWindow {
  start : Int32
  end : Int32
  priv coverage : Coverage
}

///|
fn FrameWindow::intersect(
  begin : @time.Rational,
  end_ : @time.Rational,
  sample_at : (@time.Rational) -> Int64?,
  limit : Int64,
) -> FrameWindow? {
  guard sample_at(begin) is Some(start) && start < limit else { return None }
  match sample_at(end_) {
    Some(end) if end <= start => None
    Some(end) if end <= limit =>
      Some({ start: start.to_int(), end: end.to_int(), coverage: Complete, })
    // A transport-unreachable end is beyond the render, like a reachable
    // one above the limit. Neither makes the clipped window diagnostic.
    _ =>
      Some({ start: start.to_int(), end: limit.to_int(), coverage: Clipped, })
  }
}

///|
pub fn FrameWindow::contains(self : FrameWindow, sample : Int64) -> Bool {
  sample >= self.start.to_int64() && sample < self.end.to_int64()
}

///|
#derive(Eq, @debug.Debug)
pub struct PartRun {
  part : @mini.PartOutline
  repetition : Int64
  window : FrameWindow
}

///|
/// One part occurrence with a nonempty frame window fully inside the render.
pub struct CompletePartRun {
  run : PartRun
  occurrence : @song.SectionOccurrence[
    @pattern.TrackedPatternSnapshot[@score.ScoreEvent],
  ]
}

///|
priv struct TimelinePart {
  outline : @mini.PartOutline
  occurrence : @song.SectionOccurrence[
    @pattern.TrackedPatternSnapshot[@score.ScoreEvent],
  ]
}

///|
pub(all) suberror BoundsError {
  Endless
  PastTransport(@time.Rational)
  TooLong
}

///|
/// Render bounds and first-pass reporting windows without a player or cue.
/// Later occurrences are measured only when a layer's silence checks are read.
pub struct RenderSpec {
  material : @mini.AdmittedMaterial
  tempo : @transport.Tempo
  frames : @offline.Frames
  repeats : Bool
  first_pass : ArrayView[PartRun]
  solos : ArrayView[@mini.Solo]
  priv parts : Array[TimelinePart]
  priv sample_at : (@time.Rational) -> Int64?
}

///|
pub fn RenderSpec::RenderSpec(
  playable : @mini.Playable,
  tempo : @transport.Tempo,
  sample_rate : @transport.SampleRate,
  score_end : @time.Rational?,
  cycles? : @limits.Cycles,
  tail~ : @limits.Tail,
  layers~ : Bool,
) -> RenderSpec raise BoundsError {
  let end = match cycles {
    Some(cycles) => @time.Rational::from_int(cycles.count())
    None => score_end.unwrap_or_else(() => raise Endless)
  }
  let clock = @transport.Clock::at_start(tempo, sample_rate)
  let sample_at = position => {
    @transport.reachable(position).map(pos => clock.sample_at(pos))
  }
  guard sample_at(end) is Some(end_frame) else { raise PastTransport(end) }
  let frames = @offline.Frames(end_frame + tail.frames_at(sample_rate)) catch {
    _ => raise TooLong
  }
  let solos = if layers { playable.solos() } else { [] }
  let material = playable.material()
  let (parts, repeats) = match material {
    Loop(_) => ([], false)
    Song(song, repeats) => {
      let outlines = Map([])
      for part in playable.outline() {
        outlines[part.id.value()] = part
      }
      let parts = [
        for occurrence in song.occurrences() => {
          { outline: outlines[occurrence.id().value()], occurrence, }
        }
      ]
      (parts, repeats)
    }
  }
  let limit = frames.count().to_int64()
  let first_pass = parts
    .iter()
    .filter_map(part => {
      let occurrence = part.occurrence
      FrameWindow::intersect(
        occurrence.start(),
        occurrence.end_(),
        sample_at,
        limit,
      ).map(window => { part: part.outline, repetition: 1L, window, })
    })
    .collect()
  {
    material,
    tempo,
    frames,
    repeats,
    first_pass: first_pass[:],
    solos: solos[:],
    parts,
    sample_at,
  }
}

///|
/// Enumerate complete occurrences of parts that reference this named layer.
/// Preserve declaration order within each repetition without storing the runs.
pub fn RenderSpec::silence_checks_for(
  self : RenderSpec,
  solo : @mini.Solo,
) -> Iter[CompletePartRun] {
  guard solo.name is Some(_) && self.material is Song(song, _) else {
    return [||]
  }
  let parts = [
    for part in self.parts if solo.used_in(section=part.outline.section) => part
  ]
  guard !parts.is_empty() else { return [||] }
  let duration = song.duration()
  let sample_at = self.sample_at
  let limit = self.frames.count().to_int64()
  let mut offset = @time.Rational::from_int(0)
  let mut repetition = 1L
  let mut index = 0
  Iter(() => {
    for ;; {
      if index == parts.length() {
        guard self.repeats &&
          offset.checked_add(duration) is Some(next) &&
          sample_at(next) is Some(next_frame) &&
          next_frame < limit else {
          break None
        }
        offset = next
        repetition += 1L
        index = 0
      }
      let part = parts[index]
      index += 1
      guard part.occurrence.checked_shift(offset) is Some(occurrence) &&
        FrameWindow::intersect(
          occurrence.start(),
          occurrence.end_(),
          sample_at,
          limit,
        )
        is Some(window) &&
        window.coverage is Complete else {
        continue
      }
      let run = { part: part.outline, repetition, window, }
      break Some({ run, occurrence, })
    }
  })
}
