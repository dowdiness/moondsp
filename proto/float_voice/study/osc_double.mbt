// The production Double oscillator before #458 stage C2, pinned as the
// comparison for the phase and waveform candidates. `step` is already folded
// in turns; phase, wrapping, sine evaluation and Float output match that
// implementation.

///|
pub struct OscDouble {
  priv mut phase : Double
}

///|
pub fn OscDouble::OscDouble() -> OscDouble {
  { phase: 0.0, }
}

///|
pub fn OscDouble::phase(self : OscDouble) -> Double {
  self.phase
}

///|
pub fn OscDouble::reset(self : OscDouble) -> Unit {
  self.phase = 0.0
}

///|
pub fn OscDouble::set_phase(self : OscDouble, phase : Double) -> Unit {
  self.phase = phase
}

///|
pub fn OscDouble::copy_state_from(self : OscDouble, source : OscDouble) -> Unit {
  self.phase = source.phase
}

///|
/// `freq_hz / rate_hz`, folded into the pre-C2 `PhaseStep` range
/// `[-0.5, 0.5)`.
pub fn step_turns(freq_hz : Double, rate_hz : Double) -> Double {
  fold_turns(freq_hz / rate_hz)
}

///|
/// Fold finite turns into the pre-C2 `PhaseStep` range `[-0.5, 0.5)`.
pub fn fold_turns(turns : Double) -> Double {
  guard turns < -0.5 || turns >= 0.5 else { return turns }
  let wrapped = turns - @math.floor(turns)
  if wrapped >= 0.5 {
    wrapped - 1.0
  } else {
    wrapped
  }
}

///|
pub fn OscDouble::tick_sine(
  self : OscDouble,
  step~ : Double,
  phase_offset_turns~ : Float = 0.0,
) -> Float {
  let phase = if phase_offset_turns == 0.0 {
    self.phase
  } else {
    let offset = phase_offset_turns.to_double()
    let fraction = if offset.abs() >= 1.0 {
      offset - offset.trunc()
    } else {
      offset
    }
    wrap_phase(self.phase + fraction)
  }
  let out = @math.sin(phase * 2.0 * @math.PI)
  self.phase = advance_phase(self.phase, step)
  Float::from_double(out)
}

///|
fn wrap_phase(phase : Double) -> Double {
  guard phase >= 1.0 || phase < 0.0 else { return phase }
  let wrapped = phase - @math.floor(phase)
  if wrapped >= 1.0 {
    0.0
  } else {
    wrapped
  }
}

///|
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
