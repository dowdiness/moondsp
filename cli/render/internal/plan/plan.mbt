///|
/// The frames of what is played of a part of the song. It has at least one.
#derive(Eq, @debug.Debug)
pub struct PartRun {
  /// Among all the parts the score declares.
  part_index : Int32
  part : @mini.PartOutline
  /// Shorter than the part where a range cuts it.
  cycles : @time.Span
  start : Int32
  end : Int32
}

///|
pub fn PartRun::is_whole(self : PartRun) -> Bool {
  self.cycles == self.part.span
}

///|
pub(all) suberror BoundsError {
  PastTransport(@time.Rational)
  TooLong
  /// It is this long.
  PastSong(@time.Rational)
  /// The range has no frame.
  EmptyRange
}

///|
/// What the performance that the report measures plays, known before it starts.
pub struct RenderSpec {
  tempo : @meter.Tempo
  /// What is played without a range.
  extent : Extent
  /// What is measured.
  cycles : @time.Span
  /// Whether that is a range of the score, and not all of `extent`. It has no ring.
  is_range : Bool
  /// The frame of the score where it starts. All other frames count from it.
  from : Int64
  /// Its frames are the most the render may take, its tail the most it may ring.
  window : @cuts.Window
  /// The parts that are played, as a song plays them once. A pattern has none.
  parts : ArrayView[PartRun]
  /// How many parts the score declares, also those shorter than a frame.
  part_count : Int32
  layers : ArrayView[@mini.ScoreLayer]
  /// The first frame of the score at or after a cycle, if the transport reaches it.
  priv frame_at : (@time.Rational) -> Int64?
}

///|
pub fn RenderSpec::RenderSpec(
  info : @mini.ScoreInfo,
  tempo : @meter.Tempo,
  sample_rate : @meter.SampleRate,
  range? : @time.Span,
) -> RenderSpec raise BoundsError {
  let extent = Extent(info, tempo)
  let cycles = range.unwrap_or(
    @time.Span(@time.Rational::zero(), extent.cycles()),
  )
  if range is Some(range) &&
    info.layout() is Song(duration, ..) &&
    range.end > duration {
    raise PastSong(duration)
  }
  let clock = @transport.Clock::at_start(tempo, sample_rate)
  let frame_at = cycle => {
    @meter.reachable(cycle).map(cycle => clock.sample_at(cycle))
  }
  guard frame_at(cycles.start) is Some(from) &&
    frame_at(cycles.end) is Some(until) else {
    raise PastTransport(cycles.end)
  }
  guard range is None || from < until else { raise EmptyRange }
  let ring = if range is None {
    (sample_rate.hz() * LONGEST_RING).to_int64()
  } else {
    0L
  }
  let window = @cuts.Window(
    frames=until - from + ring,
    onsets_until=until - from,
  ) catch {
    _ => raise TooLong
  }
  let outline = info.outline()
  let parts = []
  for i, part in outline {
    let played = @time.Span(
      @cmp.maximum(part.span.start, cycles.start),
      @cmp.minimum(part.span.end, cycles.end),
    )
    if played.start < played.end &&
      frame_at(played.start) is Some(start) &&
      frame_at(played.end) is Some(end) &&
      start < end {
      parts.push({
        part_index: i,
        part,
        cycles: played,
        start: (start - from).to_int(),
        end: (end - from).to_int(),
      })
    }
  }
  {
    tempo,
    extent,
    cycles,
    is_range: range is Some(_),
    from,
    window,
    parts: parts[:],
    part_count: outline.length(),
    layers: info.layers(),
    frame_at,
  }
}

///|
/// The first frame of the score at or after `cycle`, one that the score has.
pub fn RenderSpec::frame_of(self : RenderSpec, cycle : @time.Rational) -> Int64 {
  guard (self.frame_at)(cycle) is Some(frame) else {
    abort("the transport reaches all of a score that is played")
  }
  frame
}
