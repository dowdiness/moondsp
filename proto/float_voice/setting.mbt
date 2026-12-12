///|
/// Why a setting was refused when it was prepared. Sample rates, durations,
/// sustain levels, smoothing times and phase steps are checked once, when
/// they are made, and raise this instead of aborting; everything the render
/// path takes was made from a setting that passed.
#derive(Eq, Debug)
pub(all) suberror InvalidSetting {
  /// NaN or an infinity, or a value that is not finite once narrowed to
  /// `Float`; a sample rate that is not one is `NotARate`.
  NotFinite
  /// A duration below 0 seconds or ticks.
  Negative
  /// A sample rate that is not positive and finite.
  NotARate
  /// A duration of more than 2³¹ − 1 ticks.
  TooLong
  /// A smoothing time whose share of the distance a tick is below 2⁻²⁴, so
  /// that a glide's last unit might never arrive.
  TooSlow
  /// A finite value outside its range, such as a sustain level outside
  /// [0, 1].
  OutOfRange
}

///|
/// A sample rate in Hz, positive and finite: checked once, then taken by
/// every duration and smoothing time made at it.
#valtype
pub struct SampleRate {
  priv hz : Double
}

///|
/// Refused unless `hz` is positive and finite.
pub fn SampleRate::SampleRate(hz : Double) -> SampleRate raise InvalidSetting {
  guard hz > 0.0 && hz < @double.infinity else { raise NotARate }
  { hz, }
}

///|
/// `seconds` if it is finite and not negative.
fn checked_seconds(seconds : Double) -> Double raise InvalidSetting {
  guard !seconds.is_nan() && !seconds.is_inf() else { raise NotFinite }
  guard seconds >= 0.0 else { raise Negative }
  seconds
}
