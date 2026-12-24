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
  /// See `RenderSpec::run_index`.
  index : Int32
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
  /// The laps the played score starts. A pattern has none.
  priv laps : Array[Lap]
  run_count : Int32
  first_pass : ArrayView[PartRun]
  layers : ArrayView[@mini.ScoreLayer]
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
  let layout = info.layout()
  let parts = info.outline()
  let laps = laps_before(limit, layout, sample_at)
  let run_count = match layout {
    Loop => 1L
    Song(_) => laps.length().to_int64() * parts.length().to_int64()
  }
  guard run_count <= @int.MAX_VALUE.to_int64() else { raise TooLong }
  let first_pass = laps
    .iter()
    .take(1)
    .flat_map(lap => part_runs(parts, lap, sample_at, limit))
    .collect()
  {
    layout,
    tempo,
    window,
    laps,
    run_count: run_count.to_int(),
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
pub fn RenderSpec::repeats(self : RenderSpec) -> Bool {
  self.layout is Song(_, repeat=true)
}

///|
/// One time through a song, `offset` after the first.
priv struct Lap {
  index : Int32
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
fn laps_before(
  limit : Int64,
  layout : @mini.ScoreLayout,
  sample_at : (@time.Rational) -> Int64?,
) -> Array[Lap] {
  guard layout is Song(duration, repeat~) else { return [] }
  let laps = []
  for index in 0..<(if repeat { @int.MAX_VALUE } else { 1 }) {
    let offset = duration.mul_checked(@time.Rational::from_int(index)) catch {
      _ => break
    }
    guard sample_at(offset) is Some(start) && start < limit else { break }
    laps.push({ index, offset, })
  }
  laps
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
    for i, part in parts if lap.window(part.span, sample_at, limit)
    is Some(window) => {
      {
        index: lap.index * parts.length() + i,
        part,
        repetition: lap.index.to_int64() + 1L,
        window,
      }
    }
  |]
}

///|
/// The number, below `run_count`, of the run that started a note. A song has
/// one run for each part of each repetition, and a pattern is a single run.
pub fn RenderSpec::run_index(
  self : RenderSpec,
  part_index~ : Int32,
  repetition~ : Int64,
) -> Int32 {
  match self.layout {
    Loop => 0
    Song(_) => (repetition.to_int() - 1) * self.parts.length() + part_index
  }
}

///|
/// The runs in which `layer` plays but nothing is heard, given what was heard
/// by run. Only parts that lie wholly inside the played score are judged. The
/// run of a pattern has no part.
pub fn RenderSpec::silent_runs(
  self : RenderSpec,
  layer : @mini.ScoreLayer,
  heard : FixedArray[Bool],
) -> Array[PartRun?] {
  guard self.layout is Song(_) else {
    return if heard[0] { [] } else { [None] }
  }
  let limit = self.window.onsets_until.to_int64()
  self.laps
  .iter()
  .flat_map(lap => part_runs(self.parts, lap, self.sample_at, limit))
  .filter(run => {
    run.window.coverage is Complete &&
    layer.used_in(section=run.part.section) &&
    !heard[run.index]
  })
  .map(run => Some(run))
  .collect()
}
