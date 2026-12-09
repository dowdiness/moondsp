///|
const STEREO_DELAY_DEFAULT_MAX_SECONDS : Double = 4.0

///|
const STEREO_DELAY_MAX_SAMPLES : Int64 = 1048576L

///|
const STEREO_DELAY_MAX_FEEDBACK : Double = 0.95

///|
/// Wet-only stereo echo delay backed by two preallocated circular delay lines.
///
/// Delay length and feedback can be updated at audio rate without allocating.
/// `process` writes wet stereo echoes only; inputs and outputs may be reused
/// across calls.
pub struct StereoDelay {
  priv left : DelayLine
  priv right : DelayLine
  priv max_delay_samples : Int32
}

///|
/// Build a stereo delay with capacity for `max_delay_seconds` at `sample_rate`.
///
/// The preallocated capacity is bounded to at most 1,048,576 samples per
/// channel; requests that exceed this bound or use a non-positive/non-finite
/// `max_delay_seconds` raise `InvalidDelayTime`.
pub fn StereoDelay::StereoDelay(
  sample_rate : SampleRate,
  max_delay_seconds~ : Double = STEREO_DELAY_DEFAULT_MAX_SECONDS,
) -> StereoDelay raise DspValueError {
  let rate = sample_rate.hz()
  guard is_finite_positive(max_delay_seconds) else {
    raise InvalidDelayTime(max_delay_seconds)
  }
  let raw_samples = (rate * max_delay_seconds).round()
  guard is_finite(raw_samples) &&
    raw_samples >= 1.0 &&
    raw_samples <= STEREO_DELAY_MAX_SAMPLES.to_double() else {
    raise InvalidDelayTime(max_delay_seconds)
  }
  let capacity = raw_samples.to_int()
  let initial_delay = DelaySamples::or_abort(1, capacity~)
  let initial_feedback = FeedbackAmount::or_abort(0.0)
  {
    left: DelayLine(initial_delay, feedback=initial_feedback),
    right: DelayLine(initial_delay, feedback=initial_feedback),
    max_delay_samples: capacity,
  }
}

///|
/// Maximum representable delay length in samples.
pub fn StereoDelay::max_delay_samples(self : StereoDelay) -> Int32 {
  self.max_delay_samples
}

///|
/// Active delay length in samples.
pub fn StereoDelay::delay_samples(self : StereoDelay) -> Int32 {
  self.left.delay_samples()
}

///|
/// Active feedback amount.
pub fn StereoDelay::feedback(self : StereoDelay) -> Double {
  self.left.feedback()
}

///|
/// Update the active delay length in samples, clamped to `1..max_delay_samples`.
/// Allocates nothing.
pub fn StereoDelay::set_delay_samples(
  self : StereoDelay,
  samples : Int32,
) -> Unit {
  let clamped = if samples < 1 {
    1
  } else if samples > self.max_delay_samples {
    self.max_delay_samples
  } else {
    samples
  }
  if self.left.delay_samples != clamped {
    self.left.delay_samples = clamped
  }
  if self.right.delay_samples != clamped {
    self.right.delay_samples = clamped
  }
}

///|
/// Update the feedback amount, clamped to `0.0..0.95` (respecting
/// `max_feedback_amount()`). Allocates nothing.
pub fn StereoDelay::set_feedback(self : StereoDelay, amount : Double) -> Unit {
  let limit = if STEREO_DELAY_MAX_FEEDBACK < max_feedback_amount() {
    STEREO_DELAY_MAX_FEEDBACK
  } else {
    max_feedback_amount()
  }
  let clamped = if !is_finite(amount) || amount < 0.0 {
    0.0
  } else if amount > limit {
    limit
  } else {
    amount
  }
  if self.left.feedback != clamped {
    self.left.feedback = clamped
  }
  if self.right.feedback != clamped {
    self.right.feedback = clamped
  }
}

///|
/// Clear audible delay state without changing the configured delay length or
/// feedback. Allocates nothing.
pub fn StereoDelay::reset(self : StereoDelay) -> Unit {
  self.left.reset()
  self.right.reset()
}

///|
/// Render wet stereo echoes for the sub-range `[start, start + count)`.
/// Allows callers to split a block at sample-accurate parameter changes
/// without allocating.
pub fn StereoDelay::process_range(
  self : StereoDelay,
  input~ : StereoBuffer,
  output~ : StereoBuffer,
  start~ : Int32,
  count~ : Int32,
) -> Unit {
  if start < 0 || count <= 0 {
    return
  }
  let left_input = input.left()
  let right_input = input.right()
  let left_output = output.left()
  let right_output = output.right()
  let mut end = start + count
  if input.length() < end {
    end = input.length()
  }
  if output.length() < end {
    end = output.length()
  }
  for i in start..<end {
    let raw_l = left_input.get(i)
    let raw_r = right_input.get(i)
    if !raw_l.is_finite() || !raw_r.is_finite() {
      self.reset()
      left_output.set(i, 0.0)
      right_output.set(i, 0.0)
      continue
    }
    // DelayLine already flushes every history write.
    let out_l = self.left.tick(delay_flush(raw_l))
    let out_r = self.right.tick(delay_flush(raw_r))
    if !out_l.is_finite() || !out_r.is_finite() {
      self.reset()
      left_output.set(i, 0.0)
      right_output.set(i, 0.0)
    } else {
      left_output.set(i, out_l)
      right_output.set(i, out_r)
    }
  }
}

///|
/// Render wet stereo echoes only. Inputs and outputs may be reused across
/// calls; no allocation occurs in this audio-rate path. Non-finite inputs or
/// outputs clear the delay state so subsequent blocks stay clean.
pub fn StereoDelay::process(
  self : StereoDelay,
  context : DspContext,
  input~ : StereoBuffer,
  output~ : StereoBuffer,
) -> Unit {
  let mut count = effective_sample_count(context, input.left())
  if output.length() < count {
    count = output.length()
  }
  self.process_range(input~, output~, start=0, count~)
  let left_output = output.left()
  let right_output = output.right()
  for i in count..<output.length() {
    left_output.set(i, 0.0)
    right_output.set(i, 0.0)
  }
}
