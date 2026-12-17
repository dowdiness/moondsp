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
/// The CLI and the two one-shot entry points use the same sample clock.
/// A musical extension spends the fraction already covered by the body.
pub impl @cuts.Ending for Ending with fn window(self, body, rate, tempo) {
  let body_end = body.frames.to_int64()
  fn frames_with(extra : Length) -> Int64 raise @cuts.WindowError {
    let span = extra.endpoint(rate).measure(rate, tempo, credit=body.excess) catch {
        InvalidDuration(_) => raise InvalidExtension
      }
    body_end + span.frames.to_int64()
  }

  match self {
    Cut => body.window()
    LetRing(extra) =>
      @cuts.Window(frames=frames_with(extra), onsets_until=body_end)
    KeepPlaying(extra) => @cuts.Window(frames=frames_with(extra))
  }
}
