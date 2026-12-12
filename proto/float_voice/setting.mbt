///|
/// Why a setting was refused when it was prepared. Durations, sustain
/// levels, smoothing times and phase steps are checked once, when they are
/// made, and raise this instead of aborting; everything the render path
/// takes was made from a setting that passed.
#derive(Eq, Debug)
pub(all) suberror InvalidSetting {
  /// NaN or an infinity, or a value that is not finite once narrowed to
  /// `Float`.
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
  /// A value outside its range: a sustain level outside [0, 1], a pitch
  /// drop ratio below 1.
  OutOfRange
}

///|
/// `sample_rate` if it is positive and finite.
fn checked_rate(sample_rate : Double) -> Double raise InvalidSetting {
  guard sample_rate > 0.0 && sample_rate < @double.infinity else {
    raise NotARate
  }
  sample_rate
}

///|
/// `seconds` if it is finite and not negative.
fn checked_seconds(seconds : Double) -> Double raise InvalidSetting {
  guard !seconds.is_nan() && !seconds.is_inf() else { raise NotFinite }
  guard seconds >= 0.0 else { raise Negative }
  seconds
}
