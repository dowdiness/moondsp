///|
const STEREO_DELAY_DEFAULT_BPM : Double = 120.0

///|
/// Dotted eighth note (3/4 of a beat).
const STEREO_DELAY_DEFAULT_LEFT_BEATS : Double = 0.75

///|
/// Quarter note (1 beat), paired with dotted-eighth left for wide stereo echoes.
const STEREO_DELAY_DEFAULT_RIGHT_BEATS : Double = 1.0

///|
const STEREO_DELAY_DEFAULT_FEEDBACK : Double = 0.42

///|
const STEREO_DELAY_DEFAULT_DAMPING : Double = 0.35

///|
const STEREO_DELAY_DEFAULT_MAX_SECONDS : Double = 2.0

///|
const STEREO_DELAY_MAX_SAMPLES : Int64 = 1048576L

///|
/// A finite, positive tempo in beats per minute.
#valtype
#derive(Eq, Debug)
pub struct Bpm {
  priv bpm : Double
}

///|
pub fn Bpm::Bpm(bpm : Double) -> Bpm raise DspValueError {
  guard is_finite_positive(bpm) else { raise InvalidRatio(bpm) }
  { bpm, }
}

///|
/// `Bpm(bpm)` for a value known to be finite and positive, without raising;
/// aborts otherwise.
pub fn Bpm::or_abort(bpm : Double) -> Bpm {
  guard is_finite_positive(bpm) else { abort("not a valid BPM") }
  { bpm, }
}

///|
/// Default tempo (120 BPM).
pub fn Bpm::default() -> Bpm {
  { bpm: STEREO_DELAY_DEFAULT_BPM, }
}

///|
/// Return the tempo in beats per minute.
pub fn Bpm::value(self : Bpm) -> Double {
  self.bpm
}

///|
/// Validated tempo-synced stereo delay bus configuration.
///
/// `left_beats` and `right_beats` must be finite and positive; `feedback` must
/// lie in `0` to `max_feedback_amount()`, and `damping` in `0` to `0.95`.
#valtype
#derive(Eq, Debug)
pub struct StereoDelayConfig {
  priv left_beats : Double
  priv right_beats : Double
  priv feedback : Double
  priv damping : Double
}

///|
pub fn StereoDelayConfig::StereoDelayConfig(
  left_beats~ : Double = STEREO_DELAY_DEFAULT_LEFT_BEATS,
  right_beats~ : Double = STEREO_DELAY_DEFAULT_RIGHT_BEATS,
  feedback~ : Double = STEREO_DELAY_DEFAULT_FEEDBACK,
  damping~ : Double = STEREO_DELAY_DEFAULT_DAMPING,
) -> StereoDelayConfig raise DspValueError {
  guard is_finite_positive(left_beats) else { raise InvalidRatio(left_beats) }
  guard is_finite_positive(right_beats) else { raise InvalidRatio(right_beats) }
  guard feedback >= 0.0 && feedback <= max_feedback_amount() else {
    raise InvalidFeedbackAmount(feedback)
  }
  guard damping >= 0.0 && damping <= 0.95 else { raise InvalidDamping(damping) }
  { left_beats, right_beats, feedback, damping, }
}

///|
/// Default stereo delay configuration (dotted-eighth left, quarter-note right,
/// 0.42 cross-feedback, 0.35 damping).
pub fn StereoDelayConfig::default() -> StereoDelayConfig {
  {
    left_beats: STEREO_DELAY_DEFAULT_LEFT_BEATS,
    right_beats: STEREO_DELAY_DEFAULT_RIGHT_BEATS,
    feedback: STEREO_DELAY_DEFAULT_FEEDBACK,
    damping: STEREO_DELAY_DEFAULT_DAMPING,
  }
}

///|
/// Return the left-channel delay time in beats.
pub fn StereoDelayConfig::left_beats(self : StereoDelayConfig) -> Double {
  self.left_beats
}

///|
/// Return the right-channel delay time in beats.
pub fn StereoDelayConfig::right_beats(self : StereoDelayConfig) -> Double {
  self.right_beats
}

///|
/// Return the cross-feedback amount.
pub fn StereoDelayConfig::feedback(self : StereoDelayConfig) -> Double {
  self.feedback
}

///|
/// Return the high-frequency damping amount.
pub fn StereoDelayConfig::damping(self : StereoDelayConfig) -> Double {
  self.damping
}

///|
/// `value`, or 0 for a value too small to hear, so feedback state holds no
/// denormals.
fn stereo_delay_flush(value : Double) -> Double {
  if value.abs() < 1.0e-30 {
    0.0
  } else {
    value
  }
}

///|
/// Clamp a tempo-derived delay length in samples to `[1.0, max_delay]`.
fn clamp_stereo_delay_samples(raw : Double, max_delay : Double) -> Double {
  if !is_finite(raw) {
    max_delay
  } else if raw < 1.0 {
    1.0
  } else if raw > max_delay {
    max_delay
  } else {
    raw
  }
}

///|
/// Computed stereo delay tap lengths in fractional samples.
#valtype
priv struct DelayTapSamples {
  left : Double
  right : Double
}

///|
/// Compute clamped `[1.0, max_delay]` stereo delay tap lengths in fractional
/// samples from tempo-synced configuration.
fn compute_delay_tap_samples(
  config : StereoDelayConfig,
  bpm : Bpm,
  sample_rate : Double,
  max_delay : Double,
) -> DelayTapSamples {
  {
    left: clamp_stereo_delay_samples(
      config.left_beats * 60.0 / bpm.bpm * sample_rate,
      max_delay,
    ),
    right: clamp_stereo_delay_samples(
      config.right_beats * 60.0 / bpm.bpm * sample_rate,
      max_delay,
    ),
  }
}

///|
/// Wet-only tempo-synced stereo ping-pong delay with preallocated delay lines.
///
/// Left taps at `left_beats` (default `0.75`, dotted eighth) and right taps at
/// `right_beats` (default `1.0`, quarter note), with damped cross-feedback so
/// both centered and panned inputs produce wide tempo-locked stereo echoes.
pub struct StereoDelay {
  priv sample_rate : Double
  priv left_line : FractionalDelayLine
  priv right_line : FractionalDelayLine
  priv mut config : StereoDelayConfig
  priv mut bpm : Bpm
  priv mut left_delay_samples : Double
  priv mut right_delay_samples : Double
  priv mut left_filter_state : Double
  priv mut right_filter_state : Double
}

///|
/// Build a tempo-synced stereo delay scaled to `sample_rate`.
///
/// Preallocates two circular buffers holding `max_delay_seconds` of audio
/// (bounded to at most 1,048,576 samples per channel; larger capacities raise
/// `InvalidSampleRate`). `max_delay_seconds` must be finite and positive.
pub fn StereoDelay::StereoDelay(
  sample_rate : SampleRate,
  bpm~ : Bpm = Bpm::default(),
  config~ : StereoDelayConfig = StereoDelayConfig::default(),
  max_delay_seconds~ : Double = STEREO_DELAY_DEFAULT_MAX_SECONDS,
) -> StereoDelay raise DspValueError {
  guard is_finite_positive(max_delay_seconds) else {
    raise InvalidStageTime(max_delay_seconds)
  }
  let rate = sample_rate.hz()
  let capacity_f = (rate * max_delay_seconds).ceil()
  guard is_finite(capacity_f) &&
    capacity_f >= 1.0 &&
    capacity_f <= STEREO_DELAY_MAX_SAMPLES.to_double() else {
    raise InvalidSampleRate(rate)
  }
  let capacity = capacity_f.to_int()
  let taps = compute_delay_tap_samples(config, bpm, rate, capacity.to_double())
  let zero_feedback = FeedbackAmount::or_abort(0.0)
  let left_line = FractionalDelayLine(
    FractionalDelaySamples::or_abort(taps.left, capacity~),
    feedback=zero_feedback,
  )
  let right_line = FractionalDelayLine(
    FractionalDelaySamples::or_abort(taps.right, capacity~),
    feedback=zero_feedback,
  )
  {
    sample_rate: rate,
    left_line,
    right_line,
    config,
    bpm,
    left_delay_samples: taps.left,
    right_delay_samples: taps.right,
    left_filter_state: 0.0,
    right_filter_state: 0.0,
  }
}

///|
/// Return the active tempo in BPM.
pub fn StereoDelay::bpm(self : StereoDelay) -> Double {
  self.bpm.bpm
}

///|
/// Return the active delay bus configuration.
pub fn StereoDelay::config(self : StereoDelay) -> StereoDelayConfig {
  self.config
}

///|
/// Return the active left-channel delay length in fractional samples.
pub fn StereoDelay::left_delay_samples(self : StereoDelay) -> Double {
  self.left_delay_samples
}

///|
/// Return the active right-channel delay length in fractional samples.
pub fn StereoDelay::right_delay_samples(self : StereoDelay) -> Double {
  self.right_delay_samples
}

///|
/// Return the active left-channel delay time in beats.
pub fn StereoDelay::left_beats(self : StereoDelay) -> Double {
  self.config.left_beats
}

///|
/// Return the active right-channel delay time in beats.
pub fn StereoDelay::right_beats(self : StereoDelay) -> Double {
  self.config.right_beats
}

///|
/// Return the active cross-feedback amount.
pub fn StereoDelay::feedback(self : StereoDelay) -> Double {
  self.config.feedback
}

///|
/// Return the active high-frequency damping amount.
pub fn StereoDelay::damping(self : StereoDelay) -> Double {
  self.config.damping
}

///|
fn StereoDelay::update_delay_samples(self : StereoDelay) -> Unit {
  let taps = compute_delay_tap_samples(
    self.config,
    self.bpm,
    self.sample_rate,
    self.left_line.max_delay_samples().to_double(),
  )
  self.left_delay_samples = taps.left
  self.right_delay_samples = taps.right
}

///|
/// Update the tempo in BPM without allocating or clearing existing delay
/// history. Delay lengths are clamped to `[1.0, max_delay_samples]`.
pub fn StereoDelay::set_bpm(self : StereoDelay, bpm : Bpm) -> Unit {
  if bpm == self.bpm {
    return
  }
  self.bpm = bpm
  self.update_delay_samples()
}

///|
/// Update the tempo-synced delay times, cross-feedback, and damping without
/// allocating or clearing delay history.
pub fn StereoDelay::configure(
  self : StereoDelay,
  config : StereoDelayConfig,
) -> Unit {
  let times_changed = config.left_beats != self.config.left_beats ||
    config.right_beats != self.config.right_beats
  self.config = config
  if times_changed {
    self.update_delay_samples()
  }
}

///|
/// Clear the complete delay state in constant time. Ordinary zero-input
/// processing preserves and drains the tail; reset is for an explicit hard
/// stop or restart.
pub fn StereoDelay::reset(self : StereoDelay) -> Unit {
  self.left_line.reset()
  self.right_line.reset()
  self.left_filter_state = 0.0
  self.right_filter_state = 0.0
}

///|
/// Render wet stereo only. Inputs and outputs may be reused across calls; no
/// allocation occurs in this audio-rate path. A non-finite input sample comes
/// out as computed and clears the delay state.
pub fn StereoDelay::process(
  self : StereoDelay,
  context : DspContext,
  left_input : AudioBuffer,
  right_input : AudioBuffer,
  left_output : AudioBuffer,
  right_output : AudioBuffer,
) -> Unit {
  let mut count = effective_sample_count(context, left_input)
  if right_input.length() < count {
    count = right_input.length()
  }
  if left_output.length() < count {
    count = left_output.length()
  }
  if right_output.length() < count {
    count = right_output.length()
  }
  let damping = self.config.damping
  let feedback = self.config.feedback
  let one_minus_damping = 1.0 - damping
  for i in 0..<count {
    let raw_l = left_input.get(i)
    let raw_r = right_input.get(i)
    if !raw_l.is_finite() || !raw_r.is_finite() {
      self.reset()
      left_output.set(i, raw_l)
      right_output.set(i, raw_r)
      continue
    }
    let delayed_l = self.left_line.read(self.left_delay_samples)
    let delayed_r = self.right_line.read(self.right_delay_samples)
    let filt_l = stereo_delay_flush(
      delayed_l.to_double() * one_minus_damping +
      self.left_filter_state * damping,
    )
    let filt_r = stereo_delay_flush(
      delayed_r.to_double() * one_minus_damping +
      self.right_filter_state * damping,
    )
    self.left_filter_state = filt_l
    self.right_filter_state = filt_r
    let write_l = Float::from_double(
      stereo_delay_flush(raw_l.to_double() + filt_r * feedback),
    )
    let write_r = Float::from_double(
      stereo_delay_flush(raw_r.to_double() + filt_l * feedback),
    )
    self.left_line.write(write_l)
    self.right_line.write(write_r)
    left_output.set(i, delayed_l)
    right_output.set(i, delayed_r)
  }
  for i in count..<left_output.length() {
    left_output.set(i, 0.0)
  }
  for i in count..<right_output.length() {
    right_output.set(i, 0.0)
  }
}
