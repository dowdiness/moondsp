///|
/// The longest pass, with what comes before it, that is played in full.
const LONGEST_SECONDS : Double = 180.0

///|
let unrepeated_cycles : @time.Rational = @time.Rational::from_int(8)

///|
/// Why the score is played for as long as it is.
#derive(Eq, @debug.Debug)
pub enum Extent {
  WholeSong(@time.Rational)
  /// One `pass` of what repeats, after `lead_in` cycles of one-shot changes.
  OnePass(lead_in~ : @time.Rational, pass~ : @time.Rational)
  /// An excerpt: nothing repeats.
  NoRepeat
  /// An excerpt: changes until `settles`, and then a `pass`, take too long.
  LongPass(settles~ : @time.Rational, pass~ : @time.Rational)
}

///|
fn Extent::Extent(info : @mini.ScoreInfo, tempo : @transport.Tempo) -> Extent {
  let zero = @time.Rational::zero()
  match info.layout() {
    Song(duration, repeat=false) => WholeSong(duration)
    Song(duration, repeat=true) => OnePass(lead_in=zero, pass=duration)
    Loop =>
      match info.repeat() {
        Some({ settles: At(end) | (Already with end = zero), then: Steady, }) =>
          Extent::one_pass(end, @time.Rational::one(), tempo)
        Some(
          { settles: At(end) | (Already with end = zero), then: Repeats(p), },
        ) => Extent::one_pass(end, p.whole_cycles(), tempo)
        Some({ settles: Never, .. } | { then: Varies, .. }) | None => NoRepeat
      }
  }
}

///|
/// The lead-in is whole passes, so that the last one starts where the loop does.
fn Extent::one_pass(
  settles : @time.Rational,
  pass : @time.Rational,
  tempo : @transport.Tempo,
) -> Extent {
  let settles = @cmp.maximum(settles, @time.Rational::zero())
  try {
    let lead_in = whole_passes(settles, pass)
    let cycles = lead_in.add_checked(pass)
    // An excerpt that is longer than all of it would be no shortcut.
    guard cycles <= unrepeated_cycles ||
      cycles.to_double() * 240.0 / tempo.bpm() <= LONGEST_SECONDS else {
      return LongPass(settles~, pass~)
    }
    OnePass(lead_in~, pass~)
  } catch {
    _ => LongPass(settles~, pass~)
  }
}

///|
/// The cycles of the fewest whole passes that last until `settles`.
fn whole_passes(
  settles : @time.Rational,
  pass : @time.Rational,
) -> @time.Rational raise @time.RationalError {
  let passes = @time.Rational::from_int64(settles.div_checked(pass).ceil())
  passes.mul_checked(pass)
}

///|
pub fn Extent::cycles(self : Extent) -> @time.Rational {
  match self {
    WholeSong(n) => n
    OnePass(lead_in~, pass~) => lead_in + pass
    NoRepeat | LongPass(..) => unrepeated_cycles
  }
}

///|
/// Seconds the sound may ring before the render stops waiting for silence.
pub const LONGEST_RING : Double = 60.0
