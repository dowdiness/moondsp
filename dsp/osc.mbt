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
/// Generate one sample for the selected waveform and advance the oscillator
/// state.
///
/// `phase_offset_turns` is phase modulation: the sample is read that many
/// turns (1.0 is one cycle; `i` radians is `i / 2π` turns) away from the
/// oscillator's phase. The offset moves only this sample's read position; the
/// phase advances by `freq_hz / sample_rate` alone, so modulation never
/// accumulates in it. Non-finite inputs, a non-positive sample rate, or a
/// phase step that overflows return 0.0 and leave the phase unchanged.
pub fn Oscillator::tick_waveform(
  self : Oscillator,
  waveform~ : Waveform,
  freq_hz~ : Double,
  sample_rate~ : Double,
  phase_offset_turns~ : Double = 0.0,
) -> Double {
  guard is_finite(freq_hz) &&
    is_finite(sample_rate) &&
    sample_rate > 0.0 &&
    is_finite(phase_offset_turns) else {
    return 0.0
  }
  let phase_increment = freq_hz / sample_rate
  guard is_finite(phase_increment) else { return 0.0 }
  self.tick_step(waveform, phase_increment, phase_offset_turns)
}

///|
/// Generate one sine sample and advance the oscillator state.
/// `phase_offset_turns` is as for `Oscillator::tick_waveform`.
pub fn Oscillator::tick(
  self : Oscillator,
  freq_hz~ : Double,
  sample_rate~ : Double,
  phase_offset_turns~ : Double = 0.0,
) -> Double {
  self.tick_waveform(
    waveform=Waveform::Sine,
    freq_hz~,
    sample_rate~,
    phase_offset_turns~,
  )
}

///|
/// Fill an output buffer with samples for the selected waveform.
pub fn Oscillator::process_waveform(
  self : Oscillator,
  context~ : DspContext,
  output~ : AudioBuffer,
  waveform~ : Waveform,
  freq_hz~ : Double,
) -> Unit {
  let sample_rate = context.sample_rate()
  let sample_count = effective_sample_count(context, output)

  if !is_finite(freq_hz) ||
    !is_finite(sample_rate) ||
    sample_rate <= 0.0 ||
    sample_count <= 0 {
    output.fill(0.0)
    return
  }

  let phase_increment = freq_hz / sample_rate
  if !is_finite(phase_increment) {
    output.fill(0.0)
    return
  }
  for index = 0; index < sample_count; index = index + 1 {
    output.set(index, self.tick_step(waveform, phase_increment, 0.0))
  }

  for index = sample_count; index < output.length(); index = index + 1 {
    output.set(index, 0.0)
  }
}

///|
/// Read the sample `phase_offset_turns` away from the phase, then step the
/// phase by `phase_increment`. The one implementation behind every tick.
/// Callers must ensure both arguments are finite.
fn Oscillator::tick_step(
  self : Oscillator,
  waveform : Waveform,
  phase_increment : Double,
  phase_offset_turns : Double,
) -> Double {
  let out = sample_for_phase(
    waveform,
    wrap_phase(self.phase + phase_offset_turns),
  )
  self.phase = wrap_phase(self.phase + phase_increment)
  out
}

///|
/// Fill an output buffer with oscillator samples.
pub fn Oscillator::process(
  self : Oscillator,
  context~ : DspContext,
  output~ : AudioBuffer,
  freq_hz~ : Double,
) -> Unit {
  self.process_waveform(context~, output~, waveform=Waveform::Sine, freq_hz~)
}

///|
fn sample_for_phase(waveform : Waveform, phase : Double) -> Double {
  match waveform {
    Sine => @trig.sine_of_turns(phase)
    Saw => 2.0 * phase - 1.0
    Square => if phase < 0.5 { 1.0 } else { -1.0 }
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
