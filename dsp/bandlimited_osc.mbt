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
/// Duty cycle for a band-limited pulse oscillator, in [0.01, 0.99].
///
/// A value of `0.5` is a symmetric square wave with zero DC offset.
/// Values other than `0.5` produce an uncompensated pulse wave in `[-1, 1]`
/// whose DC average is `2 * width - 1`.
#valtype
#derive(Eq, Compare, Debug)
pub struct PulseWidth {
  priv width : Double
}

///|
/// Construct a validated `PulseWidth` in [0.01, 0.99].
pub fn PulseWidth::PulseWidth(width : Double) -> PulseWidth raise DspValueError {
  guard is_pulse_width(width) else { raise InvalidPulseWidth(width) }
  { width, }
}

///|
/// `PulseWidth(width)` for `width` known to be in [0.01, 0.99], without
/// raising; aborts otherwise.
pub fn PulseWidth::from_valid(width : Double) -> PulseWidth {
  guard is_pulse_width(width) else { abort("not a pulse width") }
  { width, }
}

///|
/// Clamp `width` into [0.01, 0.99] for safe real-time pulse-width modulation.
///
/// Non-finite `NaN` maps to `0.5` (symmetric square); `-Inf` and values below
/// `0.01` clamp to `0.01`; `+Inf` and values above `0.99` clamp to `0.99`.
pub fn PulseWidth::clamped(width : Double) -> PulseWidth {
  if width.is_nan() {
    { width: 0.5, }
  } else if width < min_pulse_width() {
    { width: min_pulse_width(), }
  } else if width > max_pulse_width() {
    { width: max_pulse_width(), }
  } else {
    { width, }
  }
}

///|
/// Symmetric 50% duty cycle (`0.5`), equivalent to a square wave.
pub fn PulseWidth::center() -> PulseWidth {
  { width: 0.5, }
}

///|
/// The duty cycle fraction in [0.01, 0.99].
pub fn PulseWidth::value(self : PulseWidth) -> Double {
  self.width
}

///|
pub impl Smoothable for PulseWidth with fn toward(current, target, keep) {
  if !is_finite(keep) || keep <= 0.0 {
    return target
  }
  if keep >= 1.0 {
    return current
  }
  let raw = keep * current.width + (1.0 - keep) * target.width
  let lo = if current.width < target.width {
    current.width
  } else {
    target.width
  }
  let hi = if current.width > target.width {
    current.width
  } else {
    target.width
  }
  let width = if !is_finite(raw) {
    target.width
  } else if raw < lo {
    lo
  } else if raw > hi {
    hi
  } else {
    raw
  }
  { width, }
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
/// Applies a 2-sample piecewise-quadratic PolyBLEP residual at each waveform
/// discontinuity (the single wrap discontinuity at phase `0` for sawtooth, and
/// both the rising edge at phase `0` and falling edge at `pulse_width` for
/// square/pulse):
///
/// - For `t < dt` with `u = t / dt`: `residual = 2u - u^2 - 1` (in `[-1, 0)`)
/// - For `t > 1 - dt` with `u = (t - 1) / dt`: `residual = u^2 + 2u + 1` (in `(0, 1]`)
/// - Elsewhere or when `dt == 0`: `residual = 0`
///
/// where `t` is wrapped phase in `[0, 1)` and `dt = |step.turns()|` in `[0, 0.5]`.
///
/// ## Operating Range, Modulation & Scope
///
/// - **Zero allocation**: holds only a single `Double` phase accumulator and
///   performs no heap allocations on `tick_*` or `process_*`.
/// - **Frequency sweeps & negative steps**: `PhaseStep` folds into `[-0.5, 0.5)`
///   turns/sample. Because the PolyBLEP residual is odd around `t = 0`, using
///   `dt = |step.turns()|` handles forward (`step > 0`), reverse (`step < 0`),
///   stopped (`step == 0`), and near-Nyquist (`|step| -> 0.5`) steps cleanly
///   with outputs strictly bounded in `[-1, 1]`.
/// - **Aliasing & DC behavior**: PolyBLEP provides strong alias suppression
///   across musical pitch ranges (typically 15–30+ dB reduction in alias power
///   relative to naive saw/square), with gradual high-frequency roll-off near
///   Nyquist. Saw and square (`pulse_width = 0.5`) have zero DC offset;
///   variable pulse waves remain bounded in `[-1, 1]` with DC offset
///   `2 * width - 1` (apply a DC blocker or subtract `2 * width - 1` if a
///   DC-free signal is needed).
/// - **Phase modulation scope**: `phase_offset_turns` offsets the read phase
///   without accumulating in the oscillator state (a non-finite offset spoils
///   only that sample). Carrier-step PolyBLEP does not band-limit arbitrary
///   audio-rate phase modulation of discontinuous waveforms or PM sideband
///   aliasing; those require oversampling or dedicated PM techniques.
pub struct BandLimitedOscillator {
  priv mut phase : Double
}

///|
/// Create a new band-limited oscillator at phase zero.
pub fn BandLimitedOscillator::BandLimitedOscillator() -> BandLimitedOscillator {
  { phase: 0.0, }
}

///|
/// Reset the oscillator to phase zero.
pub fn BandLimitedOscillator::reset(self : BandLimitedOscillator) -> Unit {
  self.phase = 0.0
}

///|
/// Expose the current phase in `[0, 1)` for testing and diagnostics.
pub fn BandLimitedOscillator::phase(self : BandLimitedOscillator) -> Double {
  self.phase
}

///|
/// Copy only the phase accumulator from another band-limited oscillator.
///
/// The destination oscillator remains its own runtime object.
pub fn BandLimitedOscillator::copy_state_from(
  self : BandLimitedOscillator,
  source : BandLimitedOscillator,
) -> Unit {
  self.phase = source.phase
}

///|
/// Generate one PolyBLEP band-limited sawtooth sample and advance phase by
/// `step`.
pub fn BandLimitedOscillator::tick_saw(
  self : BandLimitedOscillator,
  step~ : PhaseStep,
  phase_offset_turns~ : Float = 0.0,
) -> Float {
  let phase = read_phase(self.phase, phase_offset_turns)
  let dt = step.turns().abs()
  let out = poly_blep_saw(phase, dt)
  self.phase = advance_phase(self.phase, step.turns())
  Float::from_double(out)
}

///|
/// Generate one PolyBLEP band-limited square sample (50% duty cycle) and
/// advance phase by `step`.
pub fn BandLimitedOscillator::tick_square(
  self : BandLimitedOscillator,
  step~ : PhaseStep,
  phase_offset_turns~ : Float = 0.0,
) -> Float {
  self.tick_pulse(step~, pulse_width=PulseWidth::center(), phase_offset_turns~)
}

///|
/// Generate one PolyBLEP band-limited pulse sample with duty cycle
/// `pulse_width` (default `0.5`, identical to `tick_square`) and advance phase
/// by `step`.
pub fn BandLimitedOscillator::tick_pulse(
  self : BandLimitedOscillator,
  step~ : PhaseStep,
  pulse_width~ : PulseWidth = PulseWidth::center(),
  phase_offset_turns~ : Float = 0.0,
) -> Float {
  let phase = read_phase(self.phase, phase_offset_turns)
  let dt = step.turns().abs()
  let out = poly_blep_pulse(phase, dt, pulse_width.width)
  self.phase = advance_phase(self.phase, step.turns())
  Float::from_double(out)
}

///|
/// Generate one sample for the selected `BandLimitedWaveform` and advance
/// phase by `step`.
///
/// `pulse_width` is used when `waveform` is `BandLimitedWaveform::Pulse` and
/// ignored for `Saw` and `Square`.
pub fn BandLimitedOscillator::tick_waveform(
  self : BandLimitedOscillator,
  waveform~ : BandLimitedWaveform,
  step~ : PhaseStep,
  pulse_width~ : PulseWidth = PulseWidth::center(),
  phase_offset_turns~ : Float = 0.0,
) -> Float {
  match waveform {
    Saw => self.tick_saw(step~, phase_offset_turns~)
    Square => self.tick_square(step~, phase_offset_turns~)
    Pulse => self.tick_pulse(step~, pulse_width~, phase_offset_turns~)
  }
}

///|
/// Fill `output` with PolyBLEP band-limited sawtooth samples.
pub fn BandLimitedOscillator::process_saw(
  self : BandLimitedOscillator,
  output~ : MutArrayView[Float],
  step~ : PhaseStep,
) -> Unit {
  for index in 0..<output.length() {
    output[index] = self.tick_saw(step~)
  }
}

///|
/// Fill `output` with PolyBLEP band-limited square samples (50% duty cycle).
pub fn BandLimitedOscillator::process_square(
  self : BandLimitedOscillator,
  output~ : MutArrayView[Float],
  step~ : PhaseStep,
) -> Unit {
  for index in 0..<output.length() {
    output[index] = self.tick_square(step~)
  }
}

///|
/// Fill `output` with PolyBLEP band-limited pulse samples.
pub fn BandLimitedOscillator::process_pulse(
  self : BandLimitedOscillator,
  output~ : MutArrayView[Float],
  step~ : PhaseStep,
  pulse_width~ : PulseWidth = PulseWidth::center(),
) -> Unit {
  for index in 0..<output.length() {
    output[index] = self.tick_pulse(step~, pulse_width~)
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
  match waveform {
    Saw => self.process_saw(output~, step~)
    Square => self.process_square(output~, step~)
    Pulse => self.process_pulse(output~, step~, pulse_width~)
  }
}

///|
/// `phase` wrapped into [0, 1). NaN and infinities give NaN.
fn wrap_phase(phase : Double) -> Double {
  guard phase >= 1.0 || phase < 0.0 else { return phase }
  let wrapped = phase - @math.floor(phase)
  // A tiny negative phase rounds up to exactly 1.0 here; that is 0.0.
  if wrapped >= 1.0 {
    0.0
  } else {
    wrapped
  }
}

///|
/// Advance `phase` in [0, 1) by `step` in [-0.5, 0.5), keeping [0, 1)
/// without calling `@math.floor`.
fn advance_phase(phase : Double, step : Double) -> Double {
  let next = phase + step
  if next >= 1.0 {
    next - 1.0
  } else if next < 0.0 {
    let wrapped = next + 1.0
    if wrapped >= 1.0 {
      0.0
    } else {
      wrapped
    }
  } else {
    next
  }
}

///|
fn read_phase(phase : Double, phase_offset_turns : Float) -> Double {
  if phase_offset_turns == 0.0 {
    phase
  } else {
    let offset = phase_offset_turns.to_double()
    let fraction = if offset.abs() >= 1.0 {
      offset - offset.trunc()
    } else {
      offset
    }
    wrap_phase(phase + fraction)
  }
}

///|
/// Two-sample PolyBLEP residual at phase 0 for wrapped `t` in `[0, 1)` and
/// step magnitude `dt` in `[0, 0.5]`.
fn poly_blep(t : Double, dt : Double) -> Double {
  if t.is_nan() {
    return t
  }
  if dt <= 0.0 {
    return 0.0
  }
  if t < dt {
    let u = t / dt
    u + u - u * u - 1.0
  } else if t > 1.0 - dt {
    let u = (t - 1.0) / dt
    u * u + u + u + 1.0
  } else {
    0.0
  }
}

///|
fn poly_blep_saw(phase : Double, dt : Double) -> Double {
  if phase.is_nan() {
    return phase
  }
  2.0 * phase - 1.0 - poly_blep(phase, dt)
}

///|
/// Two-sample PolyBLEP residual at an interior discontinuity `edge` in `(0, 1)`
/// for wrapped `phase` in `[0, 1)` and step magnitude `dt` in `[0, 0.5]`.
///
/// Computing the signed distance `phase - edge` directly avoids wrapping
/// `(phase - edge) + 1.0` into `[0, 1)`, where a tiny negative `phase - edge`
/// (e.g. `phase` 1 ULP below `edge`) rounds to `1.0`, wraps to `0.0`, and flips
/// the residual sign from `+1` to `-1` (producing a `+2.0` spike).
fn poly_blep_at_edge(phase : Double, dt : Double, edge : Double) -> Double {
  if dt <= 0.0 {
    return 0.0
  }
  if phase >= edge {
    let d = phase - edge
    if d < dt {
      let u = d / dt
      u + u - u * u - 1.0
    } else if d > 1.0 - dt {
      let u = (d - 1.0) / dt
      u * u + u + u + 1.0
    } else {
      0.0
    }
  } else {
    let d = phase - edge
    if d > -dt {
      let u = d / dt
      u * u + u + u + 1.0
    } else {
      let wrapped = d + 1.0
      if wrapped < dt {
        let u = wrapped / dt
        u + u - u * u - 1.0
      } else {
        0.0
      }
    }
  }
}

///|
fn poly_blep_pulse(phase : Double, dt : Double, width : Double) -> Double {
  if phase.is_nan() {
    return phase
  }
  let naive = if phase < width { 1.0 } else { -1.0 }
  naive + poly_blep(phase, dt) - poly_blep_at_edge(phase, dt, width)
}
