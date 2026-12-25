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
/// A part as one repetition of the song plays it.
#derive(Eq, @debug.Debug)
pub struct PartRun {
  part_index : Int32
  part : @mini.PartOutline
  repetition : Int64
  window : FrameWindow
}

///|
pub(all) suberror BoundsError {
  PastTransport(@time.Rational)
  TooLong
}

///|
/// Render bounds and first-pass reporting windows without a player or cue.
pub struct RenderSpec {
  priv timeline : Timeline
  tempo : @transport.Tempo
  extent : Extent
  /// Its frames are the most the render may take, its tail the most it may ring.
  window : @cuts.Window
  first_pass : ArrayView[PartRun]
  layers : ArrayView[@mini.ScoreLayer]
}

///|
pub fn RenderSpec::RenderSpec(
  info : @mini.ScoreInfo,
  tempo : @transport.Tempo,
  sample_rate : @transport.SampleRate,
  cycles? : @limits.Cycles,
  layers~ : Bool,
) -> RenderSpec raise BoundsError {
  let extent = Extent(info, tempo, cycles)
  let end = extent.cycles()
  let clock = @transport.Clock::at_start(tempo, sample_rate)
  let sample_at = position => {
    @transport.reachable(position).map(pos => clock.sample_at(pos))
  }
  let body = @cuts.measure(end, sample_rate, tempo) catch {
    Unreachable => raise PastTransport(end)
    TooLong => raise TooLong
  }
  let score = body.window().onsets_until.to_int64()
  let ring = match extent {
    Requested(_) => 0L
    _ => (sample_rate.hz() * LONGEST_RING).to_int64()
  }
  let window = @cuts.Window(frames=score + ring, onsets_until=score) catch {
    _ => raise TooLong
  }
  let timeline = {
    layout: info.layout(),
    parts: info.outline(),
    sample_at,
    limit: window.onsets_until.to_int64(),
  }
  {
    timeline,
    tempo,
    extent,
    window,
    first_pass: timeline.first_pass()[:],
    layers: if layers {
      info.layers()
    } else {
      []
    },
  }
}

///|
/// How many parts the score declares. A pattern has none.
pub fn RenderSpec::part_count(self : RenderSpec) -> Int32 {
  self.timeline.parts.length()
}

///|
pub fn RenderSpec::repeats(self : RenderSpec) -> Bool {
  self.timeline.layout is Song(_, repeat=true)
}

///|
/// When the played score starts each part, up to `limit`.
priv struct Timeline {
  layout : @mini.ScoreLayout
  parts : ArrayView[@mini.PartOutline]
  sample_at : (@time.Rational) -> Int64?
  limit : Int64
}

///|
/// One time through a song, `offset` after the first.
priv struct Lap {
  index : Int32
  offset : @time.Rational
}

///|
/// The laps the played score starts. A pattern has none.
fn Timeline::laps(self : Timeline) -> Iter[Lap] {
  guard self.layout is Song(duration, repeat~) else { return [||] }
  let count = if repeat { @int.MAX_VALUE } else { 1 }
  let indices : Iter[Int32] = [| for index in 0..<count => index |]
  indices.map_while(index => {
    let offset = duration.mul_checked(@time.Rational::from_int(index)) catch {
      _ => return None
    }
    guard (self.sample_at)(offset) is Some(start) && start < self.limit else {
      return None
    }
    Some({ index, offset, })
  })
}

///|
/// The part at `part_index` as one lap plays it, or `None` if it starts too
/// late or has no frames.
fn Timeline::run(self : Timeline, lap : Lap, part_index : Int32) -> PartRun? {
  let part = self.parts[part_index]
  let start = part.span.start.add_checked(lap.offset) catch { _ => return None }
  let end = part.span.end.add_checked(lap.offset) catch { _ => return None }
  FrameWindow::intersect(start, end, self.sample_at, self.limit).map(window => {
    part_index,
    part,
    repetition: lap.index.to_int64() + 1L,
    window,
  })
}

///|
fn Timeline::first_pass(self : Timeline) -> Array[PartRun] {
  self
  .laps()
  .take(1)
  .flat_map(lap => {
    [|
      for i in 0..<self.parts.length() if self.run(lap, i) is Some(run) => run
    |]
  })
  .collect()
}
