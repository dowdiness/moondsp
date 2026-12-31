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
/// Where a recording of `body` with this ending stops. A musical extension
/// spends the fraction already covered by the body.
fn Ending::window(
  self : Ending,
  body : @cuts.Span,
  rate : @meter.SampleRate,
  tempo : @meter.Tempo,
) -> Window raise RenderError {
  let body_end = body.frames.to_int64()
  fn frames_with(extra : Length) -> Int64 raise RenderError {
    let span = extra.endpoint(rate).measure(rate, tempo, credit=body.excess) catch {
        InvalidDuration(_) => raise InvalidEnding(self)
      }
    body_end + span.frames.to_int64()
  }

  match self {
    Cut => Window::of_span(body)
    LetRing(extra) => {
      let frames = frames_with(extra)
      Window(frames~, onsets_until=body_end) catch {
        InvalidWindow => raise TooLong
      }
    }
    KeepPlaying(extra) => {
      let frames = frames_with(extra)
      Window(frames~) catch {
        InvalidWindow => raise TooLong
      }
    }
  }
}
