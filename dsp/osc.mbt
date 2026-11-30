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
pub fn Oscillator::tick_waveform(
  self : Oscillator,
  waveform~ : Waveform,
  freq_hz~ : Double,
  sample_rate~ : Double,
) -> Double {
  if !is_finite(freq_hz) || !is_finite(sample_rate) || sample_rate <= 0.0 {
    return 0.0
  }
  let out = sample_for_phase(waveform, self.phase)
  self.phase = wrap_phase(self.phase + freq_hz / sample_rate)
  out
}

///|
/// Generate one sine sample and advance the oscillator state.
pub fn Oscillator::tick(
  self : Oscillator,
  freq_hz~ : Double,
  sample_rate~ : Double,
) -> Double {
  self.tick_waveform(waveform=Waveform::Sine, freq_hz~, sample_rate~)
}

///|
/// Generate one sine sample read `phase_offset_turns` away from the
/// oscillator's phase, and advance the oscillator state.
///
/// This is phase modulation: pass a modulator's output scaled to turns
/// (1.0 is one cycle; a modulation index of `i` radians is `i / 2π` turns).
/// The offset moves only this sample's read position. The phase advances by
/// `freq_hz / sample_rate` alone, so modulation never accumulates in it.
/// With a zero offset the output and state match `Oscillator::tick`
/// exactly. Non-finite inputs or a non-positive sample rate return 0.0 and
/// leave the phase unchanged.
pub fn Oscillator::tick_phase_modulated(
  self : Oscillator,
  freq_hz~ : Double,
  sample_rate~ : Double,
  phase_offset_turns~ : Double,
) -> Double {
  guard is_finite(freq_hz) &&
    is_finite(sample_rate) &&
    sample_rate > 0.0 &&
    is_finite(phase_offset_turns) else {
    return 0.0
  }
  // The phase is already in [0, 1], so a zero offset reads it unchanged and
  // matches `tick`; only a read position outside [0, 1] is wrapped.
  let read = self.phase + phase_offset_turns
  let out = sample_for_phase(
    Waveform::Sine,
    if read >= 0.0 && read <= 1.0 {
      read
    } else {
      wrap_phase(read)
    },
  )
  self.phase = wrap_phase(self.phase + freq_hz / sample_rate)
  out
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
    output.set(index, self.tick_step(waveform, phase_increment))
  }

  for index = sample_count; index < output.length(); index = index + 1 {
    output.set(index, 0.0)
  }
}

///|
/// Step the oscillator by `phase_increment` and return the current sample.
/// Callers must ensure `phase_increment` is finite.
fn Oscillator::tick_step(
  self : Oscillator,
  waveform : Waveform,
  phase_increment : Double,
) -> Double {
  let out = sample_for_phase(waveform, self.phase)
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
fn wrap_phase(phase : Double) -> Double {
  if phase >= 1.0 {
    phase - @math.floor(phase)
  } else if phase < 0.0 {
    phase - @math.floor(phase)
  } else {
    phase
  }
}
