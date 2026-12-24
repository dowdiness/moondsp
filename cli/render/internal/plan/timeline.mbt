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
pub struct RenderSpec {
  priv layout : @mini.ScoreLayout
  tempo : @transport.Tempo
  window : @cuts.Window
  repeats : Bool
  first_pass : ArrayView[PartRun]
  layers : ArrayView[@mini.ScoreLayer]
  parts : ArrayView[@mini.PartOutline]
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
  let parts = info.outline()
  let repeats = info.layout() is Song(_, repeat=true)
  let first_pass = part_runs(
    parts,
    { repetition: 1L, offset: @time.Rational::from_int(0), },
    sample_at,
    limit,
  ).collect()
  {
    layout: info.layout(),
    tempo,
    window,
    repeats,
    first_pass: first_pass[:],
    layers: if layers {
      info.layers()
    } else {
      []
    },
    parts,
    sample_at,
  }
}

///|
/// One time through a song, `offset` after the first.
priv struct Lap {
  repetition : Int64
  offset : @time.Rational
}

///|
/// The frames `span` covers in this lap, or `None` if it starts too late.
fn Lap::window(
  self : Lap,
  span : @time.Span,
  sample_at : (@time.Rational) -> Int64?,
  limit : Int64,
) -> FrameWindow? {
  let start = span.start.add_checked(self.offset) catch { _ => return None }
  let end = span.end.add_checked(self.offset) catch { _ => return None }
  FrameWindow::intersect(start, end, sample_at, limit)
}

///|
/// The parts one lap starts before `limit`, in source order.
fn part_runs(
  parts : ArrayView[@mini.PartOutline],
  lap : Lap,
  sample_at : (@time.Rational) -> Int64?,
  limit : Int64,
) -> Iter[PartRun] {
  [|
    for part_index, part in parts if lap.window(part.span, sample_at, limit)
    is Some(window) => { part_index, part, repetition: lap.repetition, window, }
  |]
}

///|
/// The laps the played score starts. A pattern has none.
fn RenderSpec::laps(self : RenderSpec) -> Iter[Lap] {
  guard self.layout is Song(duration, repeat~) else { return [||] }
  let limit = self.window.onsets_until.to_int64()
  let count = if repeat { @int64.MAX_VALUE } else { 1L }
  let laps : Iter[Int64] = [| for lap in 0L..<count => lap |]
  laps.map_while(lap => {
    let offset = duration.mul_checked(@time.Rational::from_int64(lap)) catch {
      _ => return None
    }
    guard (self.sample_at)(offset) is Some(start) && start < limit else {
      return None
    }
    Some({ repetition: lap + 1L, offset, })
  })
}

///|
/// How many times the played score starts its song. A pattern has none.
pub fn RenderSpec::repetitions(self : RenderSpec) -> Int32 {
  self.laps().count()
}

///|
/// Every part that lies wholly inside the played score, repetition by
/// repetition in source order.
pub fn RenderSpec::complete_runs(self : RenderSpec) -> Iter[PartRun] {
  let limit = self.window.onsets_until.to_int64()
  self
  .laps()
  .flat_map(lap => part_runs(self.parts, lap, self.sample_at, limit))
  .filter(run => run.window.coverage is Complete)
}
