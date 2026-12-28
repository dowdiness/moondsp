///|
/// The frames of a part of the song. It has at least one.
#derive(Eq, @debug.Debug)
pub struct PartRun {
  /// Among all the parts the score declares.
  part_index : Int32
  part : @mini.PartOutline
  start : Int32
  end : Int32
}

///|
pub(all) suberror BoundsError {
  PastTransport(@time.Rational)
  TooLong
}

///|
/// What the performance that the report measures plays, known before it starts.
pub struct RenderSpec {
  tempo : @transport.Tempo
  extent : Extent
  /// Its frames are the most the render may take, its tail the most it may ring.
  window : @cuts.Window
  /// The parts as a song plays them once. A pattern has none.
  parts : ArrayView[PartRun]
  /// How many parts the score declares, also those shorter than a frame.
  part_count : Int32
  layers : ArrayView[@mini.ScoreLayer]
  /// The first frame at or after a cycle, if the transport reaches it.
  priv frame_at : (@time.Rational) -> Int64?
}

///|
pub fn RenderSpec::RenderSpec(
  info : @mini.ScoreInfo,
  tempo : @transport.Tempo,
  sample_rate : @transport.SampleRate,
) -> RenderSpec raise BoundsError {
  let extent = Extent(info, tempo)
  let end = extent.cycles()
  let body = @cuts.measure(end, sample_rate, tempo) catch {
    Unreachable => raise PastTransport(end)
    TooLong => raise TooLong
  }
  let score = body.window().onsets_until.to_int64()
  let ring = (sample_rate.hz() * LONGEST_RING).to_int64()
  let window = @cuts.Window(frames=score + ring, onsets_until=score) catch {
    _ => raise TooLong
  }
  let clock = @transport.Clock::at_start(tempo, sample_rate)
  let frame_at = cycle => {
    @transport.reachable(cycle).map(cycle => clock.sample_at(cycle))
  }
  let outline = info.outline()
  let parts = [
    for i, part in outline if frame_at(part.span.start) is Some(start) &&
    frame_at(part.span.end) is Some(end) &&
    start < end => {
      { part_index: i, part, start: start.to_int(), end: end.to_int(), }
    }
  ]
  {
    tempo,
    extent,
    window,
    parts,
    part_count: outline.length(),
    layers: info.layers(),
    frame_at,
  }
}
