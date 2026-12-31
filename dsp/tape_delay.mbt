///|
const TAPE_FEEDBACK_MIN : Float = 0.0

///|
const TAPE_FEEDBACK_MAX : Float = 1.2

///|
const TAPE_MIX_MIN : Float = 0.0

///|
const TAPE_MIX_MAX : Float = 1.0

///|
const TAPE_MIN_TONE_HZ : Float = 20.0

///|
const TAPE_MIN_LOW_CUT_HZ : Float = 5.0

///|
const TAPE_MAX_CUTOFF_RATIO : Float = 0.49

///|
const TAPE_DEFAULT_MAX_TIME : Float = 1.0

///|
const TAPE_DEFAULT_TIME : Float = 0.35

///|
const TAPE_DEFAULT_FEEDBACK : Float = 0.45

///|
const TAPE_DEFAULT_TONE_HZ : Float = 3500.0

///|
const TAPE_DEFAULT_LOW_CUT_HZ : Float = 20.0

///|
const TAPE_DEFAULT_GLIDE_SECONDS : Float = 0.05

///|
const TAPE_DEFAULT_MIX : Float = 0.35

///|
/// Maximum buffer length in samples (2^23, ~174.8 seconds at 48 kHz).
/// Keeps every possible relative glide error `|e| < 2^23`, where Float32
/// ULP <= 0.5 so the +0.5 sample/sample slowdown slew never stalls.
const TAPE_MAX_BUFFER_SAMPLES : Float = 8_388_608.0

///|
const TAPE_TWO_PI : Float = 6.2831855

///|
/// Asymmetric +/-1 octave capstan slew limits in samples per sample:
/// +0.5 -> 0.5x tape speed (-1 octave), -1.0 -> 2.0x tape speed (+1 octave).
const TAPE_MAX_SLOWDOWN_SLEW : Float = 0.5

///|
const TAPE_MAX_SPEEDUP_SLEW : Float = -1.0

///|
/// Relative-error snap threshold for the 2nd-order glide smoother.
const TAPE_GLIDE_SNAP_EPS : Float = 1.0e-5

///|
/// Cubic soft-clipper coefficient: 4 / 27.
const TAPE_CUBIC_COEFF : Float = 0.14814815

///|
/// Construction error for `TapeDelay`.
///
/// Buffer geometry (`sample_rate`, `max_time`) must be finite and positive
/// within buffer capacity, and all initial knob values must be finite.
#derive(Eq, Debug)
pub suberror TapeDelayError {
  BadSampleRate(Float)
  BadMaxTime(Float)
  NonFiniteParameter(Float)
}

///|
/// Unity-slope, division-free cubic soft clipper on `[-1.5, 1.5] -> [-1.0, 1.0]`.
///
/// Satisfies `f(0) = 0`, `f'(0) = 1.0`, `f(+-1.5) = +-1.0`, `f'(+-1.5) = 0.0`
/// (C1-continuous) with zero divisions and zero square roots.
fn soft_clip_cubic(x : Float) -> Float {
  if x >= 1.5 {
    1.0
  } else if x <= -1.5 {
    -1.0
  } else {
    x * (1.0 - TAPE_CUBIC_COEFF * x * x)
  }
}

///|
/// Headroom-preserving C1 safety ceiling for the tape write bus.
///
/// Exact identity for `|x| <= 1.0` (0.00 dB transparency on clean unity
/// impulses) and smoothly bounded to `[-2.0, 2.0]` for any larger input.
fn soft_ceiling(x : Float) -> Float {
  if x > 1.0 {
    1.0 + soft_clip_cubic(x - 1.0)
  } else if x < -1.0 {
    -1.0 + soft_clip_cubic(x + 1.0)
  } else {
    x
  }
}

///|
/// Pure-`Float` 1-pole filter share for a clamped cutoff in Hz.
fn cutoff_share(hz : Float, min_hz : Float, sample_rate : Float) -> Float {
  let max_hz = sample_rate * TAPE_MAX_CUTOFF_RATIO
  let floor_hz = if min_hz < max_hz { min_hz } else { max_hz }
  let clamped = hz.clamp(min=floor_hz, max=max_hz)
  one_pole_share_from_turns(clamped / sample_rate)
}

///|
/// Compute the 2nd-order critically damped natural frequency `omega_dt`
/// (rad/sample), returning `0.0` when glide should snap instantaneously.
fn compute_glide_omega_dt(seconds : Float, sample_rate : Float) -> Float {
  if seconds <= 0.0 {
    return 0.0
  }
  // omega = 2 / tau so critically damped e(tau) = 3*e^-2 (~0.406), matching
  // the feel of a 1-pole time constant tau with zero overshoot.
  let omega_dt : Float = 2.0 / (seconds * sample_rate)
  let turns = omega_dt / TAPE_TWO_PI
  if !turns.is_finite() || turns >= NYQUIST_TURNS {
    0.0
  } else {
    omega_dt
  }
}

///|
/// Compute `exp(-omega_dt)` from `omega_dt`; returns `0.0` for instant snap.
fn compute_glide_decay(omega_dt : Float) -> Float {
  if omega_dt <= 0.0 {
    0.0
  } else {
    1.0 - one_pole_share_from_turns(omega_dt / TAPE_TWO_PI)
  }
}

///|
/// Pure-`Float` mono damped tape-style delay with feedback soft saturation,
/// smooth capstan delay-time glide, optional per-sample wow/flutter drift,
/// and built-in linear dry/wet mix.
///
/// Audio-path methods (`tick`, `process`, `process_with_drift`) perform zero
/// heap allocations, zero `Double` conversions, and zero floating-point
/// divisions or square roots.
struct TapeDelay {
  sample_rate : Float
  max_delay_samples : Float
  buffer : FixedArray[Float]
  mut write_pos : Int32
  mut written : Int32
  // Delay-time target & relative-error 2nd-order critically damped glide.
  // `glide_decay == 0.0` is the single source of truth for instant snap mode.
  mut target_delay_samples : Float
  mut glide_omega_dt : Float
  mut glide_decay : Float
  mut glide_err : Float
  mut glide_vel : Float
  // Feedback loop: HP (DC/dub low-cut) -> LP (tape damping) -> * fb -> soft clip.
  mut feedback : Float
  mut lp_share : Float
  mut lp_state : Float
  mut hp_share : Float
  mut hp_lp : Float
  // Linear dry/wet mix in [0.0, 1.0].
  mut mix : Float
}

///|
/// Create a mono tape-style delay.
///
/// Raises `TapeDelayError` when `sample_rate` or `max_time` is invalid or any
/// initial parameter is non-finite. Finite knob values clamp cleanly to their
/// physical range.
pub fn TapeDelay::TapeDelay(
  sample_rate : Float,
  max_time~ : Float = TAPE_DEFAULT_MAX_TIME,
  time~ : Float = TAPE_DEFAULT_TIME,
  feedback~ : Float = TAPE_DEFAULT_FEEDBACK,
  tone~ : Float = TAPE_DEFAULT_TONE_HZ,
  low_cut~ : Float = TAPE_DEFAULT_LOW_CUT_HZ,
  glide~ : Float = TAPE_DEFAULT_GLIDE_SECONDS,
  mix~ : Float = TAPE_DEFAULT_MIX,
) -> TapeDelay raise TapeDelayError {
  guard sample_rate.is_finite() && sample_rate > 0.0 else {
    raise TapeDelayError::BadSampleRate(sample_rate)
  }
  guard max_time.is_finite() && max_time > 0.0 else {
    raise TapeDelayError::BadMaxTime(max_time)
  }
  let raw_samples = max_time * sample_rate
  guard raw_samples.is_finite() &&
    raw_samples >= 1.0 &&
    raw_samples <= TAPE_MAX_BUFFER_SAMPLES else {
    raise TapeDelayError::BadMaxTime(max_time)
  }
  guard time.is_finite() else { raise TapeDelayError::NonFiniteParameter(time) }
  guard feedback.is_finite() else {
    raise TapeDelayError::NonFiniteParameter(feedback)
  }
  guard tone.is_finite() else { raise TapeDelayError::NonFiniteParameter(tone) }
  guard low_cut.is_finite() else {
    raise TapeDelayError::NonFiniteParameter(low_cut)
  }
  guard glide.is_finite() else {
    raise TapeDelayError::NonFiniteParameter(glide)
  }
  guard mix.is_finite() else { raise TapeDelayError::NonFiniteParameter(mix) }
  let max_samples_int = raw_samples.ceil().to_int()
  let max_delay_samples = Float::from_int(max_samples_int)
  // +2 slots keep both linear-interp tap indices strictly distinct from
  // `write_pos` for every delay in [1.0, max_delay_samples].
  let capacity = max_samples_int + 2
  let omega_dt = compute_glide_omega_dt(glide, sample_rate)
  {
    sample_rate,
    max_delay_samples,
    buffer: FixedArray::make(capacity, 0.0),
    write_pos: 0,
    written: 0,
    target_delay_samples: (time * sample_rate).clamp(
      min=1.0,
      max=max_delay_samples,
    ),
    glide_omega_dt: omega_dt,
    glide_decay: compute_glide_decay(omega_dt),
    glide_err: 0.0,
    glide_vel: 0.0,
    feedback: feedback.clamp(min=TAPE_FEEDBACK_MIN, max=TAPE_FEEDBACK_MAX),
    lp_share: cutoff_share(tone, TAPE_MIN_TONE_HZ, sample_rate),
    lp_state: 0.0,
    hp_share: cutoff_share(low_cut, TAPE_MIN_LOW_CUT_HZ, sample_rate),
    hp_lp: 0.0,
    mix: mix.clamp(min=TAPE_MIX_MIN, max=TAPE_MIX_MAX),
  }
}

///|
/// Set target delay time in seconds with smooth capstan glide (produces
/// tape-speed pitch shifts while moving). Clamps to `[1/sr, max_time]` and
/// ignores non-finite values.
pub fn TapeDelay::set_time(self : TapeDelay, seconds : Float) -> Unit {
  guard seconds.is_finite() else { return }
  let new_samples = (seconds * self.sample_rate).clamp(
    min=1.0,
    max=self.max_delay_samples,
  )
  let old_samples = self.target_delay_samples
  self.target_delay_samples = new_samples
  if self.glide_decay == 0.0 {
    self.glide_err = 0.0
    self.glide_vel = 0.0
  } else {
    // Preserve current position `target + err` across retargeting.
    self.glide_err = self.glide_err + (old_samples - new_samples)
    self.clamp_glide_velocity()
  }
}

///|
/// Jump delay time immediately to `seconds` without pitch-glide motion.
/// Clamps to `[1/sr, max_time]` and ignores non-finite values.
pub fn TapeDelay::snap_time(self : TapeDelay, seconds : Float) -> Unit {
  guard seconds.is_finite() else { return }
  self.target_delay_samples = (seconds * self.sample_rate).clamp(
    min=1.0,
    max=self.max_delay_samples,
  )
  self.glide_err = 0.0
  self.glide_vel = 0.0
}

///|
/// Set feedback amount in `[0.0, 1.2]`. Values above `1.0` enter bounded
/// tape self-oscillation. Ignores non-finite values.
pub fn TapeDelay::set_feedback(self : TapeDelay, amount : Float) -> Unit {
  guard amount.is_finite() else { return }
  self.feedback = amount.clamp(min=TAPE_FEEDBACK_MIN, max=TAPE_FEEDBACK_MAX)
}

///|
/// Set high-frequency damping cutoff in Hz. Clamps to `[20 Hz, 0.49 * sr]`
/// and ignores non-finite values.
pub fn TapeDelay::set_tone(self : TapeDelay, hz : Float) -> Unit {
  guard hz.is_finite() else { return }
  self.lp_share = cutoff_share(hz, TAPE_MIN_TONE_HZ, self.sample_rate)
}

///|
/// Set feedback low-cut (high-pass) cutoff in Hz. Clamps to `[5 Hz, 0.49 * sr]`
/// so DC blocking remains active under high feedback. Ignores non-finite values.
pub fn TapeDelay::set_low_cut(self : TapeDelay, hz : Float) -> Unit {
  guard hz.is_finite() else { return }
  self.hp_share = cutoff_share(hz, TAPE_MIN_LOW_CUT_HZ, self.sample_rate)
}

///|
/// Set capstan glide time constant in seconds (`<= 0.0` snaps immediately).
/// Ignores non-finite values.
pub fn TapeDelay::set_glide(self : TapeDelay, seconds : Float) -> Unit {
  guard seconds.is_finite() else { return }
  let omega_dt = compute_glide_omega_dt(seconds, self.sample_rate)
  self.glide_omega_dt = omega_dt
  self.glide_decay = compute_glide_decay(omega_dt)
  if self.glide_decay == 0.0 {
    self.glide_err = 0.0
    self.glide_vel = 0.0
  } else {
    self.clamp_glide_velocity()
  }
}

///|
/// Clamp glide velocity to the critically damped zero-overshoot bound
/// (`v` toward target `<= omega_dt * |e|`).
fn TapeDelay::clamp_glide_velocity(self : TapeDelay) -> Unit {
  let err = self.glide_err
  let bound = -self.glide_omega_dt * err
  if err < 0.0 && self.glide_vel > bound {
    self.glide_vel = bound
  } else if err > 0.0 && self.glide_vel < bound {
    self.glide_vel = bound
  } else if err == 0.0 {
    self.glide_vel = 0.0
  }
}

///|
/// Set linear dry/wet mix in `[0.0, 1.0]` (`0.0` = dry, `1.0` = 100% wet).
/// Ignores non-finite values.
pub fn TapeDelay::set_mix(self : TapeDelay, amount : Float) -> Unit {
  guard amount.is_finite() else { return }
  self.mix = amount.clamp(min=TAPE_MIX_MIN, max=TAPE_MIX_MAX)
}

///|
/// Target delay time in seconds.
pub fn TapeDelay::time(self : TapeDelay) -> Float {
  self.target_delay_samples / self.sample_rate
}

///|
/// Current gliding delay time in seconds.
pub fn TapeDelay::current_time(self : TapeDelay) -> Float {
  let cur = (self.target_delay_samples + self.glide_err).clamp(
    min=1.0,
    max=self.max_delay_samples,
  )
  cur / self.sample_rate
}

///|
/// Maximum delay capacity in seconds.
pub fn TapeDelay::max_time(self : TapeDelay) -> Float {
  self.max_delay_samples / self.sample_rate
}

///|
/// Current feedback amount in `[0.0, 1.2]`.
pub fn TapeDelay::feedback(self : TapeDelay) -> Float {
  self.feedback
}

///|
/// Current dry/wet mix in `[0.0, 1.0]`.
pub fn TapeDelay::mix(self : TapeDelay) -> Float {
  self.mix
}

///|
/// Silence the tape buffer and feedback filters in O(1) time without changing
/// any knob settings. Snaps any in-progress glide to its target.
pub fn TapeDelay::clear(self : TapeDelay) -> Unit {
  self.write_pos = 0
  self.written = 0
  self.glide_err = 0.0
  self.glide_vel = 0.0
  self.lp_state = 0.0
  self.hp_lp = 0.0
}

///|
/// Cold NaN/Inf firewall recovery path.
#inline(never)
fn TapeDelay::recover_non_finite(self : TapeDelay) -> Float {
  self.clear()
  0.0
}

///|
/// Advance the relative-error 2nd-order critically damped glide by 1 sample
/// and return the current delay in samples.
fn TapeDelay::advance_glide(self : TapeDelay) -> Float {
  let e0 = self.glide_err
  let v0 = self.glide_vel
  if e0 == 0.0 && v0 == 0.0 {
    return self.target_delay_samples
  }
  let w = self.glide_omega_dt
  let decay = self.glide_decay
  let raw_e1 = decay * ((1.0 + w) * e0 + v0)
  let raw_v1 = decay * (-w * w * e0 + (1.0 - w) * v0)
  // Asymmetric +/-1 octave capstan slew clamp prevents backwards playback.
  let delta = raw_e1 - e0
  let e1 = if delta > TAPE_MAX_SLOWDOWN_SLEW {
    e0 + TAPE_MAX_SLOWDOWN_SLEW
  } else if delta < TAPE_MAX_SPEEDUP_SLEW {
    e0 + TAPE_MAX_SPEEDUP_SLEW
  } else {
    raw_e1
  }
  let v1 = if delta > TAPE_MAX_SLOWDOWN_SLEW {
    TAPE_MAX_SLOWDOWN_SLEW
  } else if delta < TAPE_MAX_SPEEDUP_SLEW {
    TAPE_MAX_SPEEDUP_SLEW
  } else {
    raw_v1
  }
  if e1.abs() < TAPE_GLIDE_SNAP_EPS && v1.abs() < TAPE_GLIDE_SNAP_EPS {
    self.glide_err = 0.0
    self.glide_vel = 0.0
    self.target_delay_samples
  } else {
    self.glide_err = e1
    self.glide_vel = v1
    (self.target_delay_samples + e1).clamp(min=1.0, max=self.max_delay_samples)
  }
}

///|
/// Process one mono sample.
///
/// `drift` adds an instantaneous per-sample delay offset in seconds (for wow
/// and flutter LFOs). Defaults to `0.0` with zero allocation and zero
/// branching overhead.
pub fn TapeDelay::tick(
  self : TapeDelay,
  input : Float,
  drift~ : Float = 0.0,
) -> Float {
  guard input.is_finite() && drift.is_finite() else {
    return self.recover_non_finite()
  }
  let cur_delay = self.advance_glide()
  let read_delay = (cur_delay + drift * self.sample_rate).clamp(
    min=1.0,
    max=self.max_delay_samples,
  )
  // Linear interpolation read from circular buffer.
  let capacity = self.buffer.length()
  let d_int = read_delay.to_int()
  let frac = read_delay - Float::from_int(d_int)
  let w = self.write_pos
  let i0 = if w >= d_int { w - d_int } else { w - d_int + capacity }
  let i1 = if i0 > 0 { i0 - 1 } else { capacity - 1 }
  // Safety: `capacity = max_samples + 2`, `1 <= d_int <= max_samples`, and
  // `0 <= w < capacity`, so `i0`, `i1`, and `w` are always in `[0, capacity)`.
  let wet = if self.written < capacity {
    let s0 : Float = if d_int <= self.written {
      self.buffer.unsafe_get(i0)
    } else {
      0.0
    }
    let s1 : Float = if d_int + 1 <= self.written {
      self.buffer.unsafe_get(i1)
    } else {
      0.0
    }
    s0 + frac * (s1 - s0)
  } else {
    let s0 = self.buffer.unsafe_get(i0)
    let s1 = self.buffer.unsafe_get(i1)
    s0 + frac * (s1 - s0)
  }
  // Feedback loop: HP (DC/dub low-cut) -> LP (tape damping) -> * fb -> cubic soft clip.
  let hp_lp = flush_denormal(self.hp_lp + self.hp_share * (wet - self.hp_lp))
  self.hp_lp = hp_lp
  let hp_out = wet - hp_lp
  let lp_state = flush_denormal(
    self.lp_state + self.lp_share * (hp_out - self.lp_state),
  )
  self.lp_state = lp_state
  let fb_sig = soft_clip_cubic(lp_state * self.feedback)
  // Headroom-preserving write to tape buffer.
  let to_write = flush_denormal(soft_ceiling(input + fb_sig))
  self.buffer.unsafe_set(w, to_write)
  let next_w = w + 1
  self.write_pos = if next_w >= capacity { 0 } else { next_w }
  if self.written < capacity {
    self.written = self.written + 1
  }
  let dry_gain : Float = 1.0 - self.mix
  let out = dry_gain * input + self.mix * wet
  guard out.is_finite() else { return self.recover_non_finite() }
  out
}

///|
/// Process a mono buffer in place with zero modulation.
pub fn TapeDelay::process(
  self : TapeDelay,
  samples : MutArrayView[Float],
) -> Unit {
  for i in 0..<samples.length() {
    samples[i] = self.tick(samples[i])
  }
}

///|
/// Process a mono buffer in place with per-sample delay `drift` (in seconds).
/// `samples` and `drift` must have the same length.
#callsite(autofill(loc))
pub fn TapeDelay::process_with_drift(
  self : TapeDelay,
  samples : MutArrayView[Float],
  drift : ArrayView[Float],
  loc~ : SourceLoc,
) -> Unit {
  let n = samples.length()
  guard n == drift.length() else {
    abort("TapeDelay::process_with_drift: length mismatch at \{loc}")
  }
  for i in 0..<n {
    samples[i] = self.tick(samples[i], drift=drift[i])
  }
}
