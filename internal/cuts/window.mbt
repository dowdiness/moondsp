///|
/// Exclusive frame limits measured from the start of one recording. The
/// score supplies attacks up to the first limit. Voices and effects run
/// all the way to the second.
#valtype
#derive(Eq, Debug)
pub struct Window {
  onsets_until : Int32
  frames : Int32
}

///|
pub(all) suberror WindowError {
  InvalidExtension
  TooLong
}

///|
/// Only recording clients need to turn a musical ending into sample limits.
pub(open) trait Ending {
  fn window(Self, Span, @transport.SampleRate, @transport.Tempo) -> Window raise WindowError
}

///|
/// Stop admitting attacks while existing voices and effects keep sounding.
pub(open) trait Performance {
  fn finish_score(Self) -> Unit
}

///|
/// A measured span already fits one stereo buffer. Continuous takes use
/// this window so a following attack always stays with the next take.
pub fn Span::window(self : Span) -> Window {
  { onsets_until: self.frames, frames: self.frames, }
}

///|
pub fn Window::Window(
  frames~ : Int64,
  onsets_until~ : Int64 = frames,
) -> Window raise WindowError {
  guard 0L <= onsets_until && onsets_until <= frames && frames <= MAX_FRAMES else {
    raise TooLong
  }
  { onsets_until: onsets_until.to_int(), frames: frames.to_int(), }
}

///|
pub fn Window::tail_frames(self : Window) -> Int32 {
  self.frames - self.onsets_until
}

///|
/// The first block of a tail is the only transition that retires the score.
#valtype
#derive(Eq, Debug)
pub(all) enum Step {
  Done
  Render(Int32)
  BeginTail(Int32)
}

///|
/// No block crosses the last allowed attack or the end of the output.
pub fn Window::next(self : Window, written : Int32, capacity : Int32) -> Step {
  guard written < self.frames else { return Done }
  if written < self.onsets_until {
    return Render((self.onsets_until - written).min(capacity))
  }
  let frames = (self.frames - written).min(capacity)
  if written == self.onsets_until {
    BeginTail(frames)
  } else {
    Render(frames)
  }
}

///|
pub fn[P : Performance] Window::next_block(
  self : Window,
  performance : P,
  written : Int32,
  capacity : Int32,
) -> Int32 {
  match self.next(written, capacity) {
    Done => 0
    Render(n) => n
    BeginTail(n) => {
      performance.finish_score()
      n
    }
  }
}
