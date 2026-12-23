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
  part_index : Int32
  part : @mini.PartOutline
  repetition : Int64
  window : FrameWindow
}

///|
pub(all) suberror BoundsError {
  Endless
  PastTransport(@time.Rational)
  InvalidEnding(@offline.Ending)
  TooLong
}

///|
/// Render bounds and first-pass reporting windows without a player or cue.
/// Later occurrences are measured only when a layer's silence checks are read.
pub struct RenderSpec {
  priv layout : @mini.ScoreLayout
  tempo : @transport.Tempo
  window : @cuts.Window
  repeats : Bool
  first_pass : ArrayView[PartRun]
  solos : ArrayView[@mini.Solo]
  priv parts : ArrayView[@mini.PartOutline]
  priv sample_at : (@time.Rational) -> Int64?
}

///|
pub fn RenderSpec::RenderSpec(
  info : @mini.ScoreInfo,
  tempo : @transport.Tempo,
  sample_rate : @transport.SampleRate,
  cycles? : @limits.Cycles,
  ending~ : @offline.Ending,
  layers~ : Bool,
) -> RenderSpec raise BoundsError {
  let end = match cycles {
    Some(cycles) => @time.Rational::from_int(cycles.count())
    None => info.end().unwrap_or_else(() => raise Endless)
  }
  let clock = @transport.Clock::at_start(tempo, sample_rate)
  let sample_at = position => {
    @transport.reachable(position).map(pos => clock.sample_at(pos))
  }
  let body = @cuts.measure(end, sample_rate, tempo) catch {
    Unreachable => raise PastTransport(end)
    TooLong => raise TooLong
  }
  let window = @cuts.Ending::window(ending, body, sample_rate, tempo) catch {
    InvalidExtension => raise InvalidEnding(ending)
    TooLong => raise TooLong
  }
  let limit = window.onsets_until.to_int64()
  let solos = if layers { info.solos() } else { [] }
  let parts = info.outline()
  let repeats = info.layout() is Song(_, repeat=true)
  let first_pass : Array[PartRun] = []
  for part_index, part in parts {
    if FrameWindow::intersect(part.span.begin, part.span.end_, sample_at, limit)
      is Some(window) {
      first_pass.push({ part_index, part, repetition: 1L, window, })
    }
  }
  {
    layout: info.layout(),
    tempo,
    window,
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
) -> Iter[PartRun] {
  guard solo.name() is Some(_) && self.layout is Song(duration, ..) else {
    return [||]
  }
  let parts = [
    for part_index, part in self.parts if solo.used_in(section=part.section) => {
      (part_index, part)
    }
  ]
  guard !parts.is_empty() else { return [||] }
  let sample_at = self.sample_at
  let limit = self.window.onsets_until.to_int64()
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
      let (part_index, part) = parts[index]
      index += 1
      guard part.span.begin.checked_add(offset) is Some(begin) &&
        part.span.end_.checked_add(offset) is Some(end_) &&
        FrameWindow::intersect(begin, end_, sample_at, limit) is Some(window) &&
        window.coverage is Complete else {
        continue
      }
      break Some({ part_index, part, repetition, window, })
    }
  })
}
