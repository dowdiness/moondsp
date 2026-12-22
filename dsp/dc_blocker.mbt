///|
/// Default DC-blocker cutoff frequency in Hz.
const DEFAULT_DC_BLOCKER_CUTOFF_HZ : Double = 15.0

///|
/// Upper bound on normalized cutoff used when deriving the default DC-blocker
/// pole at very low sample rates.
const MAX_DEFAULT_DC_BLOCKER_TURNS : Float = 0.25

///|
/// Maximum pole radius in binary32 so `pole < 1.0` strictly holds and DC
/// convergence never stalls.
const MAX_DC_BLOCKER_POLE : Float = 0.99999

///|
#inline(never)
fn dc_blocker_pole_from_turns(turns : Float) -> Float {
  let pole : Float = 1.0 - one_pole_share_from_turns(turns)
  if pole > MAX_DC_BLOCKER_POLE {
    MAX_DC_BLOCKER_POLE
  } else {
    pole
  }
}

///|
/// Lightweight allocation-free `Float` 1-pole DC-blocking high-pass filter:
/// `output = sample - prev_input + pole * prev_output`.
pub struct DcBlocker {
  priv mut pole : Float
  priv mut prev_input : Float
  priv mut prev_output : Float
}

///|
/// Create a DC blocker for `sample_rate` using the default ~15 Hz cutoff.
pub fn DcBlocker::DcBlocker(sample_rate : SampleRate) -> DcBlocker {
  let raw_turns = Float::from_double(
    DEFAULT_DC_BLOCKER_CUTOFF_HZ / sample_rate.hz(),
  )
  let turns = if raw_turns > MAX_DEFAULT_DC_BLOCKER_TURNS {
    MAX_DEFAULT_DC_BLOCKER_TURNS
  } else {
    raw_turns
  }
  {
    pole: dc_blocker_pole_from_turns(turns),
    prev_input: 0.0,
    prev_output: 0.0,
  }
}

///|
/// Create a DC blocker with an explicit validated `CutoffFrequency`.
pub fn DcBlocker::with_cutoff(cutoff : CutoffFrequency) -> DcBlocker {
  {
    pole: dc_blocker_pole_from_turns(Float::from_double(cutoff.turns)),
    prev_input: 0.0,
    prev_output: 0.0,
  }
}

///|
/// Update the DC blocker cutoff frequency, preserving delay state.
pub fn DcBlocker::set_cutoff(
  self : DcBlocker,
  cutoff : CutoffFrequency,
) -> Unit {
  self.pole = dc_blocker_pole_from_turns(Float::from_double(cutoff.turns))
}

///|
/// Clear the delay state without changing the pole coefficient.
pub fn DcBlocker::reset(self : DcBlocker) -> Unit {
  self.prev_input = 0.0
  self.prev_output = 0.0
}

///|
/// Copy the delay state while retaining the destination pole coefficient.
pub fn DcBlocker::copy_state_from(self : DcBlocker, source : DcBlocker) -> Unit {
  self.prev_input = source.prev_input
  self.prev_output = source.prev_output
}

///|
/// Filter one input sample. Resets state and returns `0.0` on non-finite
/// input/output.
pub fn DcBlocker::tick(self : DcBlocker, sample : Float) -> Float {
  guard sample.is_finite() else {
    self.reset()
    return 0.0
  }
  let output = sample - self.prev_input + self.pole * self.prev_output
  guard output.is_finite() else {
    self.reset()
    return 0.0
  }
  self.prev_input = sample
  self.prev_output = flush_denormal(output)
  self.prev_output
}

///|
/// Filter one block of samples in place.
pub fn DcBlocker::process_in_place(
  self : DcBlocker,
  buffer : MutArrayView[Float],
) -> Unit {
  for index in 0..<buffer.length() {
    buffer[index] = self.tick(buffer[index])
  }
}
