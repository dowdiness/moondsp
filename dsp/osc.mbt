///|
/// Supported oscillator waveforms for the Phase 1 source primitive.
#derive(Eq)
pub(all) enum Waveform {
  Sine
  Saw
  Square
  Triangle
}

///|
pub extend Waveform with Eq::{not_equal, equal}

///|
/// Stateful oscillator for the first reusable Phase 1 DSP primitive.
pub struct Oscillator {
  priv mut phase : Double
}

///|
/// Create a new oscillator at phase zero.
pub fn Oscillator::Oscillator() -> Oscillator {
  { phase: 0.0, }
}

///|
/// Reset the oscillator to the start of the waveform.
pub fn Oscillator::reset(self : Oscillator) -> Unit {
  self.phase = 0.0
}

///|
/// Expose the current phase for testing and diagnostics.
pub fn Oscillator::phase(self : Oscillator) -> Double {
  self.phase
}

///|
/// Copy only the phase accumulator from another oscillator.
///
/// The destination oscillator remains its own runtime object.
pub fn Oscillator::copy_state_from(
  self : Oscillator,
  source : Oscillator,
) -> Unit {
  self.phase = source.phase
}

///|
/// How far an oscillator's phase moves in one sample, in turns (1.0 is one
/// cycle), folded into [-0.5, 0.5): a whole number of turns does not change
/// the phase sequence.
#valtype
#derive(Eq, Compare, Debug)
pub struct PhaseStep {
  priv turns : Double
}

///|
/// The step of `freq_hz` at `sample_rate`: `freq_hz / sample_rate` turns,
/// folded.
pub fn PhaseStep::PhaseStep(
  freq_hz : Double,
  sample_rate : SampleRate,
) -> PhaseStep raise DspValueError {
  guard is_finite(freq_hz) else { raise InvalidFrequency(freq_hz) }
  fold_step(freq_hz / sample_rate.hz())
}

///|
/// `PhaseStep(freq_hz, sample_rate)` for `freq_hz` known to be finite,
/// without raising; aborts otherwise.
pub fn PhaseStep::or_abort(
  freq_hz : Double,
  sample_rate : SampleRate,
) -> PhaseStep {
  guard is_finite(freq_hz) else { abort("not a finite frequency") }
  fold_step(freq_hz / sample_rate.hz())
}

///|
/// `turns` (finite) folded into [-0.5, 0.5).
fn fold_step(turns : Double) -> PhaseStep {
  guard turns < -0.5 || turns >= 0.5 else { return { turns, } }
  let wrapped = turns - @math.floor(turns)
  { turns: if wrapped >= 0.5 { wrapped - 1.0 } else { wrapped }, }
}

///|
/// The step in turns per sample, in [-0.5, 0.5).
pub fn PhaseStep::turns(self : PhaseStep) -> Double {
  self.turns
}

///|
/// The frequency this step plays at `sample_rate`, in Hz.
pub fn PhaseStep::freq_hz(self : PhaseStep, sample_rate : SampleRate) -> Double {
  self.turns * sample_rate.hz()
}

///|
/// This step times `ratio`: the step of a frequency `ratio` times this one.
pub fn PhaseStep::scale(self : PhaseStep, ratio : FrequencyRatio) -> PhaseStep {
  fold_step(self.turns * ratio.value)
}

///|
/// One frequency as a multiple of another: finite, so a step scaled by it
/// is finite.
#valtype
#derive(Eq, Compare, Debug)
pub struct FrequencyRatio {
  priv value : Double
}

///|
pub fn FrequencyRatio::FrequencyRatio(
  value : Double,
) -> FrequencyRatio raise DspValueError {
  guard is_finite(value) else { raise InvalidRatio(value) }
  { value, }
}

///|
/// `FrequencyRatio(value)` for `value` known to be finite, without raising;
/// aborts otherwise.
pub fn FrequencyRatio::or_abort(value : Double) -> FrequencyRatio {
  guard is_finite(value) else { abort("not a frequency ratio") }
  { value, }
}

///|
/// Generate one sample for the selected waveform and advance the oscillator
/// state by `step`.
///
/// `phase_offset_turns` is phase modulation: the sample is read that many
/// turns (`i` radians is `i / 2π` turns) away from the oscillator's phase.
/// Only `step` advances the phase, so modulation never accumulates in it.
/// The offset is not stored, so it cannot corrupt the oscillator: a
/// non-finite offset makes only that sample NaN.
pub fn Oscillator::tick_waveform(
  self : Oscillator,
  waveform~ : Waveform,
  step~ : PhaseStep,
  phase_offset_turns~ : Double = 0.0,
) -> Double {
  let phase = if phase_offset_turns == 0.0 {
    self.phase
  } else {
    wrap_phase(self.phase + phase_offset_turns)
  }
  let out = sample_for_phase(waveform, phase)
  self.phase = advance_phase(self.phase, step.turns)
  out
}

///|
/// Generate one sine sample and advance the oscillator state. The arguments
/// are as for `Oscillator::tick_waveform`.
pub fn Oscillator::tick(
  self : Oscillator,
  step~ : PhaseStep,
  phase_offset_turns~ : Double = 0.0,
) -> Double {
  self.tick_waveform(waveform=Waveform::Sine, step~, phase_offset_turns~)
}

///|
/// Fill an output buffer with samples for the selected waveform, stepping
/// by `step` each sample.
pub fn Oscillator::process_waveform(
  self : Oscillator,
  context~ : DspContext,
  output~ : AudioBuffer,
  waveform~ : Waveform,
  step~ : PhaseStep,
) -> Unit {
  let sample_count = effective_sample_count(context, output)
  for index in 0..<sample_count {
    output.set(index, Float::from_double(self.tick_waveform(waveform~, step~)))
  }
  for index in sample_count..<output.length() {
    output.set(index, 0.0)
  }
}

///|
/// Fill an output buffer with sine samples.
pub fn Oscillator::process(
  self : Oscillator,
  context~ : DspContext,
  output~ : AudioBuffer,
  step~ : PhaseStep,
) -> Unit {
  self.process_waveform(context~, output~, waveform=Waveform::Sine, step~)
}

///|
fn sample_for_phase(waveform : Waveform, phase : Double) -> Double {
  match waveform {
    Sine => @trig.sine_of_turns(phase)
    Saw => 2.0 * phase - 1.0
    Square =>
      if phase.is_nan() {
        phase
      } else if phase < 0.5 {
        1.0
      } else {
        -1.0
      }
    Triangle => if phase < 0.5 { 4.0 * phase - 1.0 } else { 3.0 - 4.0 * phase }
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
