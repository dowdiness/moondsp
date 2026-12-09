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
pub struct PartProbe {
  run : PartRun
  occurrence : @song.SectionOccurrence[
    @pattern.TrackedPatternSnapshot[@score.ScoreEvent],
  ]
}

///|
priv struct PartTimeline {
  repeats : Bool
  first_pass : Array[PartRun]
  probes : Array[PartProbe]
}

///|
/// The same measurement window feeds the first-pass table and, if complete,
/// its diagnostic. Later repetitions only need windows when diagnosing layers.
fn PartTimeline::PartTimeline(
  playable : @mini.Playable,
  frames : @offline.Frames,
  sample_at : (@time.Rational) -> Int64?,
  diagnose~ : Bool,
) -> PartTimeline {
  guard playable.material() is Song(song, repeats) else {
    return { repeats: false, first_pass: [], probes: [], }
  }
  let limit = frames.count().to_int64()
  let outline = Map([])
  for part in playable.outline() {
    outline[part.id.value()] = part
  }
  let first_pass = []
  let probes = []
  let zero = @time.Rational::from_int(0)
  for offset = zero, repetition = 1L {
    for original in song.occurrences() {
      guard original.checked_shift(offset) is Some(occurrence) &&
        FrameWindow::intersect(
          occurrence.start(),
          occurrence.end_(),
          sample_at,
          limit,
        )
        is Some(window) else {
        continue
      }
      let part = outline[occurrence.id().value()]
      let run = { part, repetition, window, }
      if repetition == 1L {
        first_pass.push(run)
      }
      if diagnose && window.coverage is Complete {
        probes.push({ run, occurrence, })
      }
    }
    guard diagnose &&
      repeats &&
      offset.checked_add(song.duration()) is Some(next) &&
      sample_at(next) is Some(next_frame) &&
      next_frame < limit else {
      break
    }
    continue next, repetition + 1L
  }
  { repeats, first_pass, probes, }
}

///|
pub(all) suberror BoundsError {
  Endless
  PastTransport(@time.Rational)
  TooLong
}

///|
/// Render limits, first-pass reporting windows, and complete diagnostic
/// candidates determined without a player, cue, or live transport.
pub struct RenderSpec {
  material : @mini.AdmittedMaterial
  tempo : @transport.Tempo
  frames : @offline.Frames
  repeats : Bool
  first_pass : ArrayView[PartRun]
  solos : ArrayView[@mini.Solo]
  priv probes : Array[PartProbe]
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
  let timeline = PartTimeline(
    playable,
    frames,
    sample_at,
    diagnose=!solos.is_empty(),
  )
  {
    material: playable.material(),
    tempo,
    frames,
    repeats: timeline.repeats,
    first_pass: timeline.first_pass[:],
    solos: solos[:],
    probes: timeline.probes,
  }
}

///|
/// Diagnostics apply only to named definitions used in the part, even if
/// that reference produces no onsets. Select lazily without copying probes.
pub fn RenderSpec::probes_for(
  self : RenderSpec,
  solo : @mini.Solo,
) -> Iter[PartProbe] {
  guard solo.name is Some(_) else { return [||] }
  self.probes
  .iter()
  .filter(probe => solo.used_in(section=probe.run.part.section))
}
