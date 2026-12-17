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
/// Fixed times can be validated before compiling the score. Keep a requested
/// cycle count until the score supplies its tempo.
priv enum Endpoint {
  Fixed(@cuts.Span)
  Cycles(Int32)
}

///|
priv suberror InvalidDuration {
  InvalidDuration(Length)
}

///|
fn Length::endpoint(
  self : Length,
  rate : @transport.SampleRate,
) -> Endpoint raise InvalidDuration {
  let frames = match self {
    Frames(n) => n
    Seconds(s) => {
      let n = (s * rate.hz()).round()
      guard s >= 0.0 && n <= MAX_FRAMES.to_double() else {
        raise InvalidDuration(self)
      }
      n.to_int64()
    }
    Cycles(n) => {
      guard n >= 0 else { raise InvalidDuration(self) }
      return Cycles(n)
    }
  }
  guard @cuts.Span::from_frames(frames) is Some(span) else {
    raise InvalidDuration(self)
  }
  Fixed(span)
}

///|
fn Endpoint::measure(
  self : Endpoint,
  rate : @transport.SampleRate,
  tempo : @transport.Tempo,
  credit~ : Int64 = 0L,
) -> @cuts.Span raise InvalidDuration {
  match self {
    Fixed(span) if span.frames == 0 => @cuts.Span::empty(credit~)
    Fixed(span) => span
    Cycles(n) =>
      @cuts.measure(@time.Rational::from_int(n), rate, tempo, credit~) catch {
        _ => raise InvalidDuration(Cycles(n))
      }
  }
}
