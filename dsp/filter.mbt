///|
/// Which part of the sound an `Svf` lets through. A band-pass is 1 at its cutoff,
/// whatever the resonance.
#derive(Eq)
pub(all) enum BiquadMode {
  LowPass
  HighPass
  BandPass
}

///|
/// A filter cutoff frequency at a sample rate: above 0 and below the
/// Nyquist frequency, held as cycles per sample.
#valtype
pub struct CutoffFrequency {
  priv turns : Double
}

///|
pub fn CutoffFrequency::hz(
  hz : Double,
  sample_rate : SampleRate,
) -> CutoffFrequency raise DspValueError {
  guard CutoffFrequency::is_valid(hz, sample_rate) else {
    raise InvalidCutoffFrequency(hz)
  }
  { turns: hz / sample_rate.hz(), }
}

///|
/// `CutoffFrequency::hz(hz, sample_rate)` for `hz` known to be in range,
/// without raising; aborts otherwise.
pub fn CutoffFrequency::assume_valid_hz(
  hz : Double,
  sample_rate : SampleRate,
) -> CutoffFrequency {
  guard CutoffFrequency::is_valid(hz, sample_rate) else {
    abort("not a cutoff frequency")
  }
  { turns: hz / sample_rate.hz(), }
}

///|
/// The cutoff at a fraction of the sample rate, for one that a signal moves.
/// Below 0.0002 (about 10 Hz at 48 kHz) it is 0.0002, as for NaN, and above
/// 0.49 it is 0.49: at 0 a filter would hold its state for ever, and at 0.5
/// it has no response.
pub fn CutoffFrequency::from_float_turns(turns : Float) -> CutoffFrequency {
  let turns = if turns > MIN_MOVING_CUTOFF_TURNS {
    turns
  } else {
    MIN_MOVING_CUTOFF_TURNS
  }
  let turns = if turns < MAX_SVF_CUTOFF_TURNS {
    turns
  } else {
    MAX_SVF_CUTOFF_TURNS
  }
  { turns: turns.to_double(), }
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
