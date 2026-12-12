///|
/// Minimum supported pulse width (1% duty cycle).
///
/// Keeping duty cycles away from 0.0 and 1.0 prevents the pulse wave from
/// collapsing to pure DC under modulation.
pub fn min_pulse_width() -> Double {
  0.01
}

///|
/// Maximum supported pulse width (99% duty cycle).
pub fn max_pulse_width() -> Double {
  0.99
}

///|
/// Whether `PulseWidth(width)` accepts `width`.
pub fn is_pulse_width(width : Double) -> Bool {
  width >= min_pulse_width() && width <= max_pulse_width()
}

///|
/// Duty cycle for a band-limited pulse oscillator: the share of a turn,
/// from [0.01, 0.99], where the pulse falls. Held as a Q0.32 fraction of a
/// turn, as the oscillator's phase is, truncated to whole units (2⁻³²) and
/// kept at least 0.01, so `value()` is in [0.01, 0.99] and makes the same
/// width again.
///
/// A value of `0.5` is a symmetric square wave with zero DC offset.
/// Values other than `0.5` produce an uncompensated pulse wave in `[-1, 1]`
/// whose DC average is `2 * width - 1`.
#valtype
#derive(Eq, Compare, Debug)
pub struct PulseWidth {
  priv units : UInt32
}

///|
/// Construct a validated `PulseWidth` in [0.01, 0.99].
pub fn PulseWidth::PulseWidth(width : Double) -> PulseWidth raise DspValueError {
  guard is_pulse_width(width) else { raise InvalidPulseWidth(width) }
  width_of_turns(width)
}

///|
/// `PulseWidth(width)` for `width` known to be in [0.01, 0.99], without
/// raising; aborts otherwise.
pub fn PulseWidth::from_valid(width : Double) -> PulseWidth {
  guard is_pulse_width(width) else { abort("not a pulse width") }
  width_of_turns(width)
}

///|
/// Clamp `width` into [0.01, 0.99] for safe real-time pulse-width modulation.
///
/// Non-finite `NaN` maps to `0.5` (symmetric square); `-Inf` and values below
/// `0.01` clamp to `0.01`; `+Inf` and values above `0.99` clamp to `0.99`.
pub fn PulseWidth::clamped(width : Double) -> PulseWidth {
  if width.is_nan() {
    PulseWidth::center()
  } else {
    width_of_turns(width.max(min_pulse_width()).min(max_pulse_width()))
  }
}

///|
/// Symmetric 50% duty cycle (`0.5`), equivalent to a square wave.
pub fn PulseWidth::center() -> PulseWidth {
  { units: HALF_TURN, }
}

///|
/// The duty cycle fraction, exactly, in [0.01, 0.99]: within one unit below
/// the width asked for.
pub fn PulseWidth::value(self : PulseWidth) -> Double {
  self.units.to_double() * TWO_POW_MINUS_32
}

///|
/// The fewest units at least 0.01 turn: 0.01 · 2³² = 42949672.96.
const LOWEST_WIDTH_UNITS : Int64 = 42949673

///|
/// `width` (in [0.01, 0.99]) in whole units, truncated and at least
/// `LOWEST_WIDTH_UNITS`; below 2³².
fn width_of_turns(width : Double) -> PulseWidth {
  let units = (width * TWO_POW_32).to_int64().max(LOWEST_WIDTH_UNITS)
  { units: units.to_int().reinterpret_as_uint(), }
}

///|
pub impl Smoothable for PulseWidth with fn toward(current, target, keep) {
  let units = units_toward(
    current.units.to_uint64().reinterpret_as_int64(),
    target.units.to_uint64().reinterpret_as_int64(),
    keep,
  )
  { units: units.to_int().reinterpret_as_uint(), }
}

///|
/// Waveforms supported by `BandLimitedOscillator`.
#derive(Eq, Debug)
pub(all) enum BandLimitedWaveform {
  Saw
  Square
  Pulse
}

///|
pub extend BandLimitedWaveform with Eq::{not_equal, equal}

///|
/// Stateful PolyBLEP (Polynomial Band-Limited Step) oscillator for musical
/// synthesis.
///
/// ## Algorithm & Residual
///
/// The phase is a Q0.32 fraction of a turn that wraps by overflow, as
/// `Oscillator`'s is (ADR-0044). A 2-sample piecewise-quadratic PolyBLEP
/// residual is applied at each waveform discontinuity (the single wrap
/// discontinuity at phase `0` for sawtooth, and both the rising edge at
/// phase `0` and falling edge at `pulse_width` for square/pulse):
///
/// - For `t < dt` with `u = t / dt`: `residual = 2u - u^2 - 1` (in `[-1, 0)`)
/// - For `t > 1 - dt` with `u = (1 - t) / dt`: `residual = (1 - u)^2` (in `(0, 1]`)
/// - Elsewhere or when `dt == 0`: `residual = 0`
///
/// where `t` is the phase past the discontinuity and `dt = |step|`, both as
/// shares of a turn. Both are whole units of 2⁻³² turn, so the distances to
/// an edge are exact integers; the residual runs in `Float`.
///
/// ## Operating Range, Modulation & Scope
///
/// - **Zero allocation**: holds only its phase and performs no heap
///   allocations on `tick_*` or `process_*`.
/// - **Frequency sweeps & negative steps**: `PhaseStep` folds into `[-0.5, 0.5)`
///   turns/sample. Because the PolyBLEP residual is odd around `t = 0`, using
///   `dt = |step|` handles forward (`step > 0`), reverse (`step < 0`),
///   stopped (`step == 0`), and near-Nyquist (`|step| -> 0.5`) steps cleanly
///   with outputs bounded in `[-1, 1]`.
/// - **Aliasing & DC behavior**: PolyBLEP provides strong alias suppression
///   across musical pitch ranges (typically 15–30+ dB reduction in alias power
///   relative to naive saw/square), with gradual high-frequency roll-off near
///   Nyquist. Saw and square (`pulse_width = 0.5`) have zero DC offset;
///   variable pulse waves remain bounded in `[-1, 1]` with DC offset
///   `2 * width - 1` (apply a DC blocker or subtract `2 * width - 1` if a
///   DC-free signal is needed).
/// - **Phase modulation scope**: `tick_waveform_offset` offsets the read
///   phase without accumulating in the oscillator state (a non-finite offset
///   makes only that sample NaN). Carrier-step PolyBLEP does not band-limit
///   arbitrary audio-rate phase modulation of discontinuous waveforms or PM
///   sideband aliasing; those require oversampling or dedicated PM
///   techniques.
pub struct BandLimitedOscillator {
  priv mut phase : UInt32
}

///|
/// Create a new band-limited oscillator at phase zero.
pub fn BandLimitedOscillator::BandLimitedOscillator() -> BandLimitedOscillator {
  { phase: 0, }
}

///|
/// Reset the oscillator to phase zero.
pub fn BandLimitedOscillator::reset(self : BandLimitedOscillator) -> Unit {
  self.phase = 0
}

///|
/// The phase in turns, in [0, 1), exactly, for tests and diagnostics.
pub fn BandLimitedOscillator::phase(self : BandLimitedOscillator) -> Double {
  self.phase.to_double() * TWO_POW_MINUS_32
}

///|
/// Copy only the phase from another band-limited oscillator.
///
/// The destination oscillator remains its own runtime object.
pub fn BandLimitedOscillator::copy_state_from(
  self : BandLimitedOscillator,
  source : BandLimitedOscillator,
) -> Unit {
  self.phase = source.phase
}

///|
/// Generate one sample for the selected `BandLimitedWaveform` at the
/// oscillator's phase and advance the phase by `step`.
///
/// `pulse_width` is used when `waveform` is `BandLimitedWaveform::Pulse` and
/// ignored for `Saw` and `Square`.
pub fn BandLimitedOscillator::tick_waveform(
  self : BandLimitedOscillator,
  waveform~ : BandLimitedWaveform,
  step~ : PhaseStep,
  pulse_width~ : PulseWidth = PulseWidth::center(),
) -> Float {
  let phase = self.phase
  self.phase = phase + step.units.reinterpret_as_uint()
  band_limited_at(waveform, phase, step.magnitude(), pulse_width.units)
}

///|
/// Phase modulation: one sample read `phase_offset_turns` away from the
/// oscillator's phase, converted to Q0.32 as `Oscillator::tick_waveform_offset`
/// converts it, then a step. Only `step` advances the phase, and a
/// non-finite offset makes only that sample NaN. `pulse_width` is used for
/// `Pulse` only, as in `tick_waveform`.
pub fn BandLimitedOscillator::tick_waveform_offset(
  self : BandLimitedOscillator,
  waveform~ : BandLimitedWaveform,
  step~ : PhaseStep,
  pulse_width~ : PulseWidth = PulseWidth::center(),
  phase_offset_turns~ : Float,
) -> Float {
  let phase = self.phase
  self.phase = phase + step.units.reinterpret_as_uint()
  match units_of_turns(phase_offset_turns) {
    Some(offset) =>
      band_limited_at(
        waveform,
        phase + offset,
        step.magnitude(),
        pulse_width.units,
      )
    None => @float.not_a_number
  }
}

///|
/// Fill `output` with samples for the selected `BandLimitedWaveform`.
pub fn BandLimitedOscillator::process_waveform(
  self : BandLimitedOscillator,
  output~ : MutArrayView[Float],
  waveform~ : BandLimitedWaveform,
  step~ : PhaseStep,
  pulse_width~ : PulseWidth = PulseWidth::center(),
) -> Unit {
  for index in 0..<output.length() {
    output[index] = self.tick_waveform(waveform~, step~, pulse_width~)
  }
}

///|
/// The band-limited waveform at `phase` for a step of `dt` units and a
/// pulse falling at `width`.
fn band_limited_at(
  waveform : BandLimitedWaveform,
  phase : UInt32,
  dt : UInt32,
  width : UInt32,
) -> Float {
  match waveform {
    Saw => sample_at(Saw, phase) - poly_blep(phase, dt)
    Square => pulse_at(phase, dt, HALF_TURN)
    Pulse => pulse_at(phase, dt, width)
  }
}

///|
/// A pulse rising at phase 0 and falling at `width`.
fn pulse_at(phase : UInt32, dt : UInt32, width : UInt32) -> Float {
  let naive : Float = if phase < width { 1.0 } else { -1.0 }
  naive + poly_blep(phase, dt) - poly_blep(phase - width, dt)
}

///|
/// The two-sample PolyBLEP residual, in [-1, 1], of a rising edge from -1
/// to 1, `after` units past it (modulo a turn) for a step of `dt` units.
/// Both distances to the edge are exact integers, so the side of the edge
/// is never misread; only their conversion to `Float` (beyond 2²⁴), their
/// ratio and the polynomial round.
fn poly_blep(after : UInt32, dt : UInt32) -> Float {
  if after < dt {
    let u = Float::from_uint(after) / Float::from_uint(dt)
    u + u - u * u - 1.0
  } else {
    let before = 0U - after
    if before < dt {
      let v : Float = 1.0 - Float::from_uint(before) / Float::from_uint(dt)
      v * v
    } else {
      0.0
    }
  }
}
