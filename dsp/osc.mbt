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
/// `phase_increment` is the phase step of one sample in turns (1.0 is one
/// cycle): `freq_hz / sample_rate`. `phase_offset_turns` is phase modulation:
/// the sample is read that many turns (`i` radians is `i / 2π` turns) away
/// from the oscillator's phase. Only the increment advances the phase, so
/// modulation never accumulates in it.
///
/// Both must be finite; nothing is checked per sample. Convert and check a
/// frequency where it enters, at control rate when it can be (as
/// `process_waveform` does once per block). A non-finite offset makes that
/// sample NaN; a non-finite increment makes the phase NaN until `reset`.
pub fn Oscillator::tick_waveform(
  self : Oscillator,
  waveform~ : Waveform,
  phase_increment~ : Double,
  phase_offset_turns~ : Double = 0.0,
) -> Double {
  let out = sample_for_phase(
    waveform,
    wrap_phase(self.phase + phase_offset_turns),
  )
  self.phase = wrap_phase(self.phase + phase_increment)
  out
}

///|
/// Generate one sine sample and advance the oscillator state. The arguments
/// are as for `Oscillator::tick_waveform`.
pub fn Oscillator::tick(
  self : Oscillator,
  phase_increment~ : Double,
  phase_offset_turns~ : Double = 0.0,
) -> Double {
  self.tick_waveform(
    waveform=Waveform::Sine,
    phase_increment~,
    phase_offset_turns~,
  )
}

///|
/// Fill an output buffer with samples for the selected waveform. A
/// non-finite frequency, an invalid sample rate, or a phase step that
/// overflows writes silence and leaves the phase unchanged.
pub fn Oscillator::process_waveform(
  self : Oscillator,
  context~ : DspContext,
  output~ : AudioBuffer,
  waveform~ : Waveform,
  freq_hz~ : Double,
) -> Unit {
  let sample_rate = context.sample_rate()
  let sample_count = effective_sample_count(context, output)
  let phase_increment = freq_hz / sample_rate
  guard is_finite_positive(sample_rate) &&
    is_finite(phase_increment) &&
    sample_count > 0 else {
    output.fill(0.0)
    return
  }
  for index in 0..<sample_count {
    output.set(index, self.tick_waveform(waveform~, phase_increment~))
  }
  for index in sample_count..<output.length() {
    output.set(index, 0.0)
  }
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
