///|
/// What to record after the requested phrase. Cut stops at its end.
/// LetRing records existing voices, releases and effects for the extra
/// length. KeepPlaying also lets the score start new notes during that time.
#derive(Eq, Debug)
pub(all) enum Ending {
  Cut
  LetRing(Length)
  KeepPlaying(Length)
}

///|
fn Ending::problem(self : Ending) -> String {
  match self {
    Cut => "Cut takes no extra time"
    LetRing(extra) => "invalid LetRing duration: \{extra.problem()}"
    KeepPlaying(extra) => "invalid KeepPlaying duration: \{extra.problem()}"
  }
}

///|
/// What one recording has of a score. Notes start before the frame `until`.
priv struct Window {
  until : Int32
  span : @cuts.Span
}

///|
/// The window of `body` with this ending. A musical extension spends the
/// fraction already covered by the body.
fn Ending::window(
  self : Ending,
  body : @cuts.Span,
  rate : @meter.SampleRate,
  tempo : @meter.Tempo,
) -> Window raise RenderError {
  fn with_extra(extra : Length) -> @cuts.Span raise RenderError {
    let extra = extra.endpoint(rate).measure(rate, tempo, credit=body.excess) catch {
        InvalidDuration(_) => raise InvalidEnding(self)
      }
    let frames = body.frames.to_int64() + extra.frames.to_int64()
    guard @cuts.Span::from_frames(frames) is Some(span) else { raise TooLong }
    span
  }

  match self {
    Cut => { until: body.frames, span: body, }
    LetRing(extra) => { until: body.frames, span: with_extra(extra), }
    KeepPlaying(extra) => {
      let span = with_extra(extra)
      { until: span.frames, span, }
    }
  }
}
