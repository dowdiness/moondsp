///|
/// The largest stereo recording that fits in a single interleaved array.
pub const MAX_FRAMES : Int64 = @cuts.MAX_FRAMES

///|
/// Record a number of four-beat cycles, seconds or stereo sample frames.
/// Seconds round to the nearest frame. Cycles use the transport clock.
#derive(Eq, Debug)
pub(all) enum Length {
  Cycles(Int32)
  Seconds(Double)
  Frames(Int64)
}

///|
fn Length::problem(self : Length) -> String {
  let value = match self {
    Cycles(n) => "\{n} cycles"
    Seconds(s) => "\{s} seconds"
    Frames(n) => "\{n} frames"
  }
  "cannot record \{value}: expected 0 to \{MAX_FRAMES} stereo frames"
}

///|
/// A fixed time can be validated before compiling the score. A musical
/// endpoint, including the end of an arrangement, needs its authored tempo.
priv enum Endpoint {
  Frame(Int32)
  Cycle(@time.Rational)
}

///|
fn checked_frames(count : Int64) -> Int32? {
  if count >= 0L && count <= MAX_FRAMES {
    Some(count.to_int())
  } else {
    None
  }
}

///|
fn Length::endpoint(self : Length, rate : @transport.SampleRate) -> Endpoint? {
  match self {
    Frames(n) => checked_frames(n).map(n => Frame(n))
    Seconds(s) => {
      let n = (s * rate.hz()).round()
      guard s >= 0.0 && n <= MAX_FRAMES.to_double() else { return None }
      Some(Frame(n.to_int()))
    }
    Cycles(n) => {
      guard n >= 0 else { return None }
      Some(Cycle(@time.Rational::from_int(n)))
    }
  }
}

///|
fn Endpoint::measure(
  self : Endpoint,
  rate : @transport.SampleRate,
  tempo : @transport.Tempo,
  credit~ : Int64 = 0L,
) -> @cuts.Span? {
  match self {
    Frame(n) => Some(@cuts.Span::whole_frames(n))
    Cycle(end_) => @cuts.measure(end_, rate, tempo, credit~)
  }
}
