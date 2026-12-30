///|
const DEFAULT_DUCK_RELEASE_SECONDS : Double = 0.160

///|
const MAX_DUCK_RELEASE_SECONDS : Double = 2.0

///|
const DUCK_SILENCE_FLOOR : Float = 1.0e-6

///|
fn release_decay_coefficient(
  sample_rate : SampleRate,
  release_seconds : Double,
) -> Float {
  let release_samples = release_seconds * sample_rate.hz
  Float::from_double(@math.exp(-1.0 / release_samples))
}

///|
/// Allocation-free trigger-driven exponential decay envelope for sidechain
/// ducking. Calling `trigger()` snaps the envelope to `1.0` at the onset sample
/// boundary, then `fill()` writes a smooth exponential release curve into
/// a preallocated `AudioBuffer`.
struct DuckEnvelope {
  release_seconds : Double
  release_decay : Float
  mut level : Float
}

///|
/// Create a ducking envelope with the default 160 ms release time.
pub fn DuckEnvelope::default(sample_rate : SampleRate) -> DuckEnvelope {
  {
    release_seconds: DEFAULT_DUCK_RELEASE_SECONDS,
    release_decay: release_decay_coefficient(
      sample_rate,
      DEFAULT_DUCK_RELEASE_SECONDS,
    ),
    level: (0.0 : Float),
  }
}

///|
pub fn DuckEnvelope::DuckEnvelope(
  sample_rate : SampleRate,
  release_seconds~ : Double = DEFAULT_DUCK_RELEASE_SECONDS,
) -> DuckEnvelope raise DspValueError {
  guard is_finite_positive(release_seconds) &&
    release_seconds <= MAX_DUCK_RELEASE_SECONDS else {
    raise InvalidDynamicsTime(release_seconds)
  }
  {
    release_seconds,
    release_decay: release_decay_coefficient(sample_rate, release_seconds),
    level: (0.0 : Float),
  }
}

///|
/// Snap the ducking envelope to full depth (`1.0`) at a trigger onset.
pub fn DuckEnvelope::trigger(self : DuckEnvelope) -> Unit {
  self.level = (1.0 : Float)
}

///|
/// The seconds until a trigger has fallen by 75 dB.
pub fn DuckEnvelope::tail(self : DuckEnvelope) -> Double {
  self.release_seconds * FALL
}

///|
/// Clear the envelope back to rest (`0.0`).
pub fn DuckEnvelope::reset(self : DuckEnvelope) -> Unit {
  self.level = (0.0 : Float)
}

///|
/// True while the envelope is still above the silence floor.
pub fn DuckEnvelope::is_active(self : DuckEnvelope) -> Bool {
  self.level > DUCK_SILENCE_FLOOR
}

///|
/// Current envelope level in `[0.0, 1.0]`.
pub fn DuckEnvelope::level(self : DuckEnvelope) -> Float {
  self.level
}

///|
/// Write decaying ducking envelope samples into `output` without allocating.
pub fn DuckEnvelope::fill(
  self : DuckEnvelope,
  output : MutArrayView[Float],
) -> Unit {
  let limit = output.length()
  if limit <= 0 {
    return
  }
  let zero : Float = 0.0
  let release_decay = self.release_decay
  let mut level = self.level
  for sample_index in 0..<limit {
    output[sample_index] = level
    let decayed = level * release_decay
    level = if decayed <= DUCK_SILENCE_FLOOR { zero } else { decayed }
  }
  self.level = level
}
