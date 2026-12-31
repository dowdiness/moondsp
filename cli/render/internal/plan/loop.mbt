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
pub(all) suberror LoopTooLong {
  LoopTooLong
}

///|
/// What a score repeats.
struct Repeating {
  spec : RenderSpec
  /// When the one-shot changes are over.
  settles : @time.Rational
  pass : @time.Rational
}

///|
/// Nothing when the score is never played again the same way.
pub fn RenderSpec::repeating(self : RenderSpec) -> Repeating? {
  match self.extent {
    OnePass(lead_in=settles, pass~) | LongPass(settles~, pass~) =>
      Some({ spec: self, settles, pass, })
    WholeSong(_) | NoRepeat => None
  }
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
pub fn Repeating::loop_span(
  self : Repeating,
  ring~ : Int32,
) -> LoopSpan raise LoopTooLong {
  let { spec, settles, pass, } = self
  // An excerpt does not tell how long the pass rings.
  let ring = if spec.extent is LongPass(..) {
    spec.window.tail_frames()
  } else {
    ring
  }
  fn frame_at(cycle : @time.Rational) -> Int32 raise LoopTooLong {
    match (spec.frame_at)(cycle) {
      Some(frame) if frame <= @render.MAX_FRAMES => frame.to_int()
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
