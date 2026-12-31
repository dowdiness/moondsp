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
/// 5 ms internal de-zipper time constant for `mix` knob changes.
const TAPE_MIX_SMOOTH_SECONDS : Float = 0.005

///|
/// Maximum buffer length in samples (2^24 = exact Float32 integer range,
/// ~349 seconds at 48 kHz).
const TAPE_MAX_BUFFER_SAMPLES : Float = 16_777_216.0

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
/// Mix de-zipper snap threshold.
const TAPE_MIX_SNAP_EPS : Float = 1.0e-5

///|
/// -120 dBFS silence floor used by `is_silent()`.
const TAPE_SILENCE_THRESHOLD : Float = 1.0e-6

///|
/// Cubic soft-clipper coefficient: 4 / 27.
const TAPE_CUBIC_COEFF : Float = 0.14814815

///|
/// Structural construction error for `TapeDelay`.
///
/// Only buffer geometry (`sample_rate`, `max_time`) fails; musical knobs
/// (`time`, `feedback`, `tone`, `low_cut`, `glide`, `mix`) always clamp safely
/// to their physical range.
#derive(Eq, Debug)
pub suberror TapeDelayError {
  BadSampleRate(Float)
  BadMaxTime(Float)
}

///|
/// Clamp a finite `Float` to `[lo, hi]`.
fn clamp_float(value : Float, lo : Float, hi : Float) -> Float {
  if value < lo {
    lo
  } else if value > hi {
    hi
  } else {
    value
  }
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
/// Convert a 1-pole time constant `tau` (seconds) at `sample_rate` into a
/// pure-`Float` per-sample share `1 - exp(-1 / (tau * sr))`.
#inline(never)
fn time_constant_share(tau : Float, sample_rate : Float) -> Float {
  if tau <= 0.0 {
    return 1.0
  }
  let samples = tau * sample_rate
  if !samples.is_finite() || samples <= 0.0 {
    return 1.0
  }
  // 2 * pi * turns = 1 / samples  =>  turns = 1 / (2 * pi * samples)
  let turns : Float = 1.0 / (TAPE_TWO_PI * samples)
  if turns >= NYQUIST_TURNS {
    1.0
  } else {
    one_pole_share_from_turns(turns)
  }
}

///|
/// Pure-`Float` mono damped tape-style delay with feedback soft saturation,
/// smooth capstan delay-time glide, optional per-sample wow/flutter drift,
/// and built-in dry/wet mix.
///
/// Audio-path methods (`tick`, `process`, `process_with_drift`) perform zero
/// heap allocations, zero `Double` conversions, and zero floating-point
/// divisions or square roots.
struct TapeDelay {
  sample_rate : Float
  max_time : Float
  max_delay_samples : Float
  max_delay_samples_int : Int32
  buffer : FixedArray[Float]
  mut write_pos : Int32
  mut written : Int32
  // Delay-time target & relative-error 2nd-order critically damped glide state.
  // Storing relative error `e = cur - target` eliminates Float32 ULP stall.
  mut target_time : Float
  mut target_delay_samples : Float
  mut glide_seconds : Float
  mut glide_omega_dt : Float
  mut glide_decay : Float
  mut glide_err : Float
  mut glide_vel : Float
  // Feedback loop state (HP -> LP -> * feedback -> cubic soft clip).
  mut feedback : Float
  mut tone_hz : Float
  mut lp_share : Float
  mut lp_state : Float
  mut low_cut_hz : Float
  mut hp_share : Float
  mut hp_lp : Float
  // Dry/wet mix with internal 5 ms de-zipper.
  mut target_mix : Float
  mut cur_mix : Float
  mix_share : Float
  // Conservative tail-activity countdown for `is_silent()`.
  mut silence_remaining : Int32
}

///|
/// Create a mono tape-style delay.
///
/// Only `sample_rate` and `max_time` are validated (raising `TapeDelayError`
/// when non-finite, non-positive, or exceeding buffer capacity). All musical
/// knob defaults (`time`, `feedback`, `tone`, `low_cut`, `glide`, `mix`) clamp
/// safely to their physical range.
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
  let max_samples_int = raw_samples.ceil().to_int()
  let max_delay_samples = Float::from_int(max_samples_int)
  let actual_max_time = max_delay_samples / sample_rate
  // +2 slots ensure both linear-interp tap indices stay strictly distinct
  // from the current write index for every delay in [1.0, max_delay_samples].
  let capacity = max_samples_int + 2
  let min_time : Float = 1.0 / sample_rate
  let init_time = if time.is_finite() {
    clamp_float(time, min_time, actual_max_time)
  } else {
    clamp_float(TAPE_DEFAULT_TIME, min_time, actual_max_time)
  }
  let init_delay_samples = clamp_float(
    init_time * sample_rate,
    1.0,
    max_delay_samples,
  )
  let init_feedback = if feedback.is_finite() {
    clamp_float(feedback, TAPE_FEEDBACK_MIN, TAPE_FEEDBACK_MAX)
  } else {
    TAPE_DEFAULT_FEEDBACK
  }
  let init_mix = if mix.is_finite() {
    clamp_float(mix, TAPE_MIX_MIN, TAPE_MIX_MAX)
  } else {
    TAPE_DEFAULT_MIX
  }
  let delay : TapeDelay = {
    sample_rate,
    max_time: actual_max_time,
    max_delay_samples,
    max_delay_samples_int: max_samples_int,
    buffer: FixedArray::make(capacity, 0.0),
    write_pos: 0,
    written: 0,
    target_time: init_delay_samples / sample_rate,
    target_delay_samples: init_delay_samples,
    glide_seconds: 0.0,
    glide_omega_dt: 0.0,
    glide_decay: 0.0,
    glide_err: 0.0,
    glide_vel: 0.0,
    feedback: init_feedback,
    tone_hz: TAPE_DEFAULT_TONE_HZ,
    lp_share: 0.0,
    lp_state: 0.0,
    low_cut_hz: TAPE_DEFAULT_LOW_CUT_HZ,
    hp_share: 0.0,
    hp_lp: 0.0,
    target_mix: init_mix,
    cur_mix: init_mix,
    mix_share: time_constant_share(TAPE_MIX_SMOOTH_SECONDS, sample_rate),
    silence_remaining: 0,
  }
  delay.set_tone(if tone.is_finite() { tone } else { TAPE_DEFAULT_TONE_HZ })
  delay.set_low_cut(
    if low_cut.is_finite() {
      low_cut
    } else {
      TAPE_DEFAULT_LOW_CUT_HZ
    },
  )
  delay.set_glide(
    if glide.is_finite() {
      glide
    } else {
      TAPE_DEFAULT_GLIDE_SECONDS
    },
  )
  delay
}

///|
/// Set target delay time in seconds with smooth capstan glide (produces
/// tape-speed pitch shifts while moving). Clamps to `[1/sr, max_time]` and
/// ignores non-finite values.
pub fn TapeDelay::set_time(self : TapeDelay, seconds : Float) -> Unit {
  guard seconds.is_finite() else { return }
  let new_samples = clamp_float(
    seconds * self.sample_rate,
    1.0,
    self.max_delay_samples,
  )
  let old_samples = self.target_delay_samples
  self.target_delay_samples = new_samples
  self.target_time = new_samples / self.sample_rate
  if self.glide_seconds <= 0.0 {
    self.glide_err = 0.0
    self.glide_vel = 0.0
  } else {
    // Preserve current position `target + err` and velocity across retargeting.
    self.glide_err = self.glide_err + (old_samples - new_samples)
  }
}

///|
/// Jump delay time immediately to `seconds` without pitch-glide motion.
/// Useful for preset recall or initial setup. Clamps to `[1/sr, max_time]`
/// and ignores non-finite values.
pub fn TapeDelay::snap_time(self : TapeDelay, seconds : Float) -> Unit {
  guard seconds.is_finite() else { return }
  let new_samples = clamp_float(
    seconds * self.sample_rate,
    1.0,
    self.max_delay_samples,
  )
  self.target_delay_samples = new_samples
  self.target_time = new_samples / self.sample_rate
  self.glide_err = 0.0
  self.glide_vel = 0.0
}

///|
/// Set feedback amount in `[0.0, 1.2]`. Values above `1.0` enter bounded
/// tape self-oscillation. Ignores non-finite values.
pub fn TapeDelay::set_feedback(self : TapeDelay, amount : Float) -> Unit {
  guard amount.is_finite() else { return }
  self.feedback = clamp_float(amount, TAPE_FEEDBACK_MIN, TAPE_FEEDBACK_MAX)
}

///|
/// Set high-frequency damping cutoff in Hz. Clamps to `[20 Hz, 0.49 * sr]`
/// and ignores non-finite values.
pub fn TapeDelay::set_tone(self : TapeDelay, hz : Float) -> Unit {
  guard hz.is_finite() else { return }
  let max_hz = self.sample_rate * TAPE_MAX_CUTOFF_RATIO
  let min_hz = if TAPE_MIN_TONE_HZ < max_hz { TAPE_MIN_TONE_HZ } else { max_hz }
  let clamped = clamp_float(hz, min_hz, max_hz)
  self.tone_hz = clamped
  self.lp_share = one_pole_share_from_turns(clamped / self.sample_rate)
}

///|
/// Set feedback low-cut (high-pass) cutoff in Hz. Clamps to `[5 Hz, 0.49 * sr]`
/// so DC blocking always remains active under high feedback. Ignores
/// non-finite values.
pub fn TapeDelay::set_low_cut(self : TapeDelay, hz : Float) -> Unit {
  guard hz.is_finite() else { return }
  let max_hz = self.sample_rate * TAPE_MAX_CUTOFF_RATIO
  let min_hz = if TAPE_MIN_LOW_CUT_HZ < max_hz {
    TAPE_MIN_LOW_CUT_HZ
  } else {
    max_hz
  }
  let clamped = clamp_float(hz, min_hz, max_hz)
  self.low_cut_hz = clamped
  self.hp_share = one_pole_share_from_turns(clamped / self.sample_rate)
}

///|
/// Set capstan glide time constant in seconds (`<= 0.0` snaps immediately).
/// Ignores non-finite values.
pub fn TapeDelay::set_glide(self : TapeDelay, seconds : Float) -> Unit {
  guard seconds.is_finite() else { return }
  if seconds <= 0.0 {
    self.glide_seconds = 0.0
    self.glide_omega_dt = 0.0
    self.glide_decay = 0.0
    self.glide_err = 0.0
    self.glide_vel = 0.0
    return
  }
  self.glide_seconds = seconds
  // Natural frequency omega = 2 / tau so critically damped e(tau) = 3*e^-2
  // (~0.406), matching the feel of a 1-pole time constant tau with 0 overshoot.
  let omega_dt : Float = 2.0 / (seconds * self.sample_rate)
  let turns = omega_dt / TAPE_TWO_PI
  if !turns.is_finite() || turns >= NYQUIST_TURNS {
    self.glide_omega_dt = 0.0
    self.glide_decay = 0.0
    self.glide_err = 0.0
    self.glide_vel = 0.0
  } else {
    self.glide_omega_dt = omega_dt
    self.glide_decay = 1.0 - one_pole_share_from_turns(turns)
  }
}

///|
/// Set dry/wet mix in `[0.0, 1.0]` (`0.0` = 100% dry, `1.0` = 100% wet).
/// Internally smoothed over 5 ms to prevent zipper noise. Ignores non-finite
/// values.
pub fn TapeDelay::set_mix(self : TapeDelay, amount : Float) -> Unit {
  guard amount.is_finite() else { return }
  self.target_mix = clamp_float(amount, TAPE_MIX_MIN, TAPE_MIX_MAX)
}

///|
/// Target delay time in seconds.
pub fn TapeDelay::time(self : TapeDelay) -> Float {
  self.target_time
}

///|
/// Current gliding delay time in seconds.
pub fn TapeDelay::current_time(self : TapeDelay) -> Float {
  let cur = clamp_float(
    self.target_delay_samples + self.glide_err,
    1.0,
    self.max_delay_samples,
  )
  cur / self.sample_rate
}

///|
/// Maximum delay capacity in seconds.
pub fn TapeDelay::max_time(self : TapeDelay) -> Float {
  self.max_time
}

///|
/// Current feedback amount in `[0.0, 1.2]`.
pub fn TapeDelay::feedback(self : TapeDelay) -> Float {
  self.feedback
}

///|
/// Current high-frequency damping cutoff in Hz.
pub fn TapeDelay::tone(self : TapeDelay) -> Float {
  self.tone_hz
}

///|
/// Current feedback low-cut cutoff in Hz.
pub fn TapeDelay::low_cut(self : TapeDelay) -> Float {
  self.low_cut_hz
}

///|
/// Current capstan glide time constant in seconds.
pub fn TapeDelay::glide(self : TapeDelay) -> Float {
  self.glide_seconds
}

///|
/// Target dry/wet mix in `[0.0, 1.0]`.
pub fn TapeDelay::mix(self : TapeDelay) -> Float {
  self.target_mix
}

///|
/// Estimated -60 dB echo tail duration in seconds (`+inf` when `feedback >= 1.0`).
pub fn TapeDelay::tail(self : TapeDelay) -> Float {
  if self.feedback >= 1.0 {
    return @float.infinity
  }
  if self.feedback <= 0.0 {
    return self.target_time
  }
  // N repeats such that feedback^N <= 1e-3 (-60 dB): N = -ln(1000) / ln(fb)
  let repeats = -6.907755278982137 / @math.ln(self.feedback.to_double())
  let count = if repeats < 1.0 { 1.0 } else { repeats.ceil() }
  Float::from_double(count) * self.target_time
}

///|
/// Return `true` when the internal tape loop and feedback filters are silent
/// below -120 dBFS (independent of `mix`).
pub fn TapeDelay::is_silent(self : TapeDelay) -> Bool {
  self.silence_remaining == 0 &&
  self.hp_lp.abs() <= TAPE_SILENCE_THRESHOLD &&
  self.lp_state.abs() <= TAPE_SILENCE_THRESHOLD
}

///|
/// Silence the tape buffer and feedback filters in O(1) time without changing
/// any knob settings. Snaps any in-progress glide and mix transition to their
/// targets.
pub fn TapeDelay::clear(self : TapeDelay) -> Unit {
  self.write_pos = 0
  self.written = 0
  self.glide_err = 0.0
  self.glide_vel = 0.0
  self.lp_state = 0.0
  self.hp_lp = 0.0
  self.cur_mix = self.target_mix
  self.silence_remaining = 0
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
    clamp_float(self.target_delay_samples + e1, 1.0, self.max_delay_samples)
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
  let read_delay = clamp_float(
    cur_delay + drift * self.sample_rate,
    1.0,
    self.max_delay_samples,
  )
  // Linear interpolation read from circular buffer.
  let capacity = self.buffer.length()
  let d_int = read_delay.to_int()
  let frac = read_delay - Float::from_int(d_int)
  let w = self.write_pos
  let i0 = if w >= d_int { w - d_int } else { w - d_int + capacity }
  let i1 = if i0 > 0 { i0 - 1 } else { capacity - 1 }
  let wet = if self.written < capacity {
    let s0 : Float = if d_int <= self.written { self.buffer[i0] } else { 0.0 }
    let s1 : Float = if d_int + 1 <= self.written {
      self.buffer[i1]
    } else {
      0.0
    }
    s0 + frac * (s1 - s0)
  } else {
    let s0 = self.buffer[i0]
    let s1 = self.buffer[i1]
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
  self.buffer[w] = to_write
  let next_w = w + 1
  self.write_pos = if next_w >= capacity { 0 } else { next_w }
  if self.written < capacity {
    self.written = self.written + 1
  }
  // Track conservative tail activity for `is_silent()`.
  if input.abs() > TAPE_SILENCE_THRESHOLD ||
    wet.abs() > TAPE_SILENCE_THRESHOLD ||
    to_write.abs() > TAPE_SILENCE_THRESHOLD {
    self.silence_remaining = self.max_delay_samples_int + 2
  } else if self.silence_remaining > 0 {
    self.silence_remaining = self.silence_remaining - 1
  }
  // De-zippered dry/wet mix.
  if self.cur_mix != self.target_mix {
    let diff = self.target_mix - self.cur_mix
    if diff.abs() < TAPE_MIX_SNAP_EPS {
      self.cur_mix = self.target_mix
    } else {
      self.cur_mix = self.cur_mix + self.mix_share * diff
    }
  }
  let dry_gain : Float = 1.0 - self.cur_mix
  let out = dry_gain * input + self.cur_mix * wet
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
/// If `drift` is shorter than `samples`, remaining samples use `0.0` drift.
pub fn TapeDelay::process_with_drift(
  self : TapeDelay,
  samples : MutArrayView[Float],
  drift : ArrayView[Float],
) -> Unit {
  let n = samples.length()
  let m = drift.length()
  let shared = if n < m { n } else { m }
  for i in 0..<shared {
    samples[i] = self.tick(samples[i], drift=drift[i])
  }
  for i in shared..<n {
    samples[i] = self.tick(samples[i])
  }
}
