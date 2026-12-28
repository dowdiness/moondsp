///|
/// The frames of a performance that a file repeats: one pass, after enough of
/// them that it sounds as every later one does.
#derive(Eq, @debug.Debug)
pub struct LoopSpan {
  start : Int32
  end : Int32
  /// The passes played before it, without the ones a one-shot change needs.
  settling : Int32
}

///|
pub(all) suberror LoopError {
  /// The score, or what it repeats, is never the same again.
  NothingRepeats
  LoopTooLong
}

///|
/// The pass to write of a score that rang for `ring` frames after its report's
/// performance.
///
/// A sound that started before the pass must be over, or be in it as it will
/// be in the next. That takes passes as long as the ring. At least one is
/// needed: a kick too quiet to ring still ducks what follows it.
///
/// A pass need not be a whole number of frames. Its frames are those the score
/// gives it when it plays on, so none belongs to two passes.
pub fn RenderSpec::loop_span(
  self : RenderSpec,
  ring~ : Int32,
) -> LoopSpan raise LoopError {
  let (settles, pass, ring) = match self.extent {
    OnePass(lead_in~, pass~) => (lead_in, pass, ring)
    // An excerpt does not tell how long the pass rings.
    LongPass(settles~, pass~) => (settles, pass, self.window.tail_frames())
    WholeSong(_) | NoRepeat => raise NothingRepeats
  }
  fn frame_at(cycle : @time.Rational) -> Int32 raise LoopError {
    match (self.frame_at)(cycle) {
      Some(frame) if frame <= @cuts.MAX_FRAMES => frame.to_int()
      _ => raise LoopTooLong
    }
  }
  let frames = frame_at(pass)
  let settling = @cmp.maximum(1, (ring + frames - 1) / frames)
  let (start, end) = try {
    let start = whole_passes(settles, pass).add_checked(
      pass.mul_checked(@time.Rational::from_int(settling)),
    )
    (start, start.add_checked(pass))
  } catch {
    _ => raise LoopTooLong
  }
  { start: frame_at(start), end: frame_at(end), settling, }
}
