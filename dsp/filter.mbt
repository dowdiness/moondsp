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
/// A filter cutoff frequency at a sample rate, held as cycles per sample. It is
/// above 0 and at most `MAX_CUTOFF_TURNS`.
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
/// The cutoff at `hz`. One between 0.49 and 0.5 of the sample rate is at 0.49.
pub fn CutoffFrequency::hz(
  hz : Double,
  sample_rate : SampleRate,
) -> CutoffFrequency raise DspValueError {
  guard CutoffFrequency::is_valid(hz, sample_rate) else {
    raise InvalidCutoffFrequency(hz)
  }
  { turns: at_most_max_cutoff(Float::from_double(hz / sample_rate.hz())), }
}

///|
/// The nearest cutoff to `hz` from 10 Hz to 0.49 of the sample rate, for one
/// that a signal gives every sample. `period` is the length of a sample in
/// seconds. NaN gives the lowest.
pub fn CutoffFrequency::nearest_hz(
  hz : Float,
  period~ : Float,
) -> CutoffFrequency {
  let hz = if hz > MIN_SIGNAL_CUTOFF_HZ { hz } else { MIN_SIGNAL_CUTOFF_HZ }
  { turns: at_most_max_cutoff(hz * period), }
}

///|
fn at_most_max_cutoff(turns : Float) -> Float {
  if turns < MAX_CUTOFF_TURNS {
    turns
  } else {
    MAX_CUTOFF_TURNS
  }
}

///|
/// Whether `CutoffFrequency::hz(hz, sample_rate)` accepts `hz`.
pub fn CutoffFrequency::is_valid(hz : Double, sample_rate : SampleRate) -> Bool {
  hz > 0.0 && hz < sample_rate.hz() * 0.5
}

///|
/// A filter resonance: finite and above 0, with a finite reciprocal.
#valtype
pub struct QFactor {
  priv q : Double
}

///|
pub fn QFactor::QFactor(q : Double) -> QFactor raise DspValueError {
  guard QFactor::is_valid(q) else { raise InvalidQFactor(q) }
  { q, }
}

///|
/// `QFactor(q)` for `q` known to be accepted, without raising; aborts
/// otherwise.
pub fn QFactor::assume_valid(q : Double) -> QFactor {
  guard QFactor::is_valid(q) else { abort("not a Q factor") }
  { q, }
}

///|
/// Whether `QFactor(q)` accepts `q`.
pub fn QFactor::is_valid(q : Double) -> Bool {
  is_finite_positive(q) && is_finite(1.0 / q)
}
