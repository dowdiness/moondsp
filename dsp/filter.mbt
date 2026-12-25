///|
/// Which part of the sound an `Svf` lets through. A band-pass is 1 at its cutoff,
/// whatever the resonance.
#derive(Eq)
pub(all) enum FilterMode {
  LowPass
  HighPass
  BandPass
}

///|
/// A filter cutoff frequency at a sample rate, held as cycles per sample, at
/// most `MAX_CUTOFF_TURNS`.
#valtype
pub struct CutoffFrequency {
  priv turns : Float
}

///|
/// The highest cutoff, as a fraction of the sample rate: so far below the
/// Nyquist frequency that `tan(pi * turns)` is accurate in `Float`.
const MAX_CUTOFF_TURNS : Float = 0.49

///|
/// The lowest cutoff, in Hz, that a signal gives. At 0 a filter would hold its
/// state for ever, and a voice with it.
const MIN_SIGNAL_CUTOFF_HZ : Float = 10.0

///|
/// The cutoff at `hz`, above 0 and at most 0.49 of the sample rate.
pub fn CutoffFrequency::hz(
  hz : Double,
  sample_rate : SampleRate,
) -> CutoffFrequency raise DspValueError {
  let turns = Float::from_double(hz / sample_rate.hz())
  guard turns > 0.0 && turns <= MAX_CUTOFF_TURNS else {
    raise InvalidCutoffFrequency(hz)
  }
  { turns, }
}

///|
/// The nearest cutoff to `hz` from 10 Hz to 0.49 of the sample rate, for one
/// that a signal gives every sample. NaN gives the lowest.
pub fn CutoffFrequency::nearest_hz(
  hz : Float,
  sample_rate : SampleRate,
) -> CutoffFrequency {
  let hz = if hz > MIN_SIGNAL_CUTOFF_HZ { hz } else { MIN_SIGNAL_CUTOFF_HZ }
  let turns = Float::from_double(hz.to_double() / sample_rate.hz())
  { turns: if turns < MAX_CUTOFF_TURNS { turns } else { MAX_CUTOFF_TURNS }, }
}

///|
/// The least resonance: so little that a lower one sounds the same, and far
/// from where `Float` could no longer hold what a filter computes with it.
const MIN_Q : Double = 0.0001

///|
/// The greatest resonance. A filter fades by less each sample the higher it is,
/// and soon by less than `Float` rounds: at 100,000 a 20 Hz filter grows.
const MAX_Q : Double = 1000.0

///|
/// A filter resonance, from 0.0001 to 1000. It is held as its
/// reciprocal, the damping.
#valtype
pub struct QFactor {
  priv damping : Float
}

///|
pub fn QFactor::QFactor(q : Double) -> QFactor raise DspValueError {
  guard QFactor::is_valid(q) else { raise InvalidQFactor(q) }
  { damping: Float::from_double(1.0 / q), }
}

///|
/// `QFactor(q)` for `q` known to be accepted, without raising; aborts
/// otherwise.
pub fn QFactor::assume_valid(q : Double) -> QFactor {
  guard QFactor::is_valid(q) else { abort("not a Q factor") }
  { damping: Float::from_double(1.0 / q), }
}

///|
/// Whether `QFactor(q)` accepts `q`.
pub fn QFactor::is_valid(q : Double) -> Bool {
  q >= MIN_Q && q <= MAX_Q
}
