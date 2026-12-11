///|
/// Stateful integer-sample delay line backed by a circular buffer.
///
/// After construction or `reset`, only samples written since that point are
/// audible. Unwritten indices read as silence even if the physical buffer
/// still holds older values.
pub struct DelayLine {
  priv buffer : FixedArray[Float]
  priv mut write_pos : Int32
  // Before the first wrap after construction/reset, only indices below
  // write_pos are valid. Once has_wrapped is true, the whole buffer is valid.
  priv mut has_wrapped : Bool
  priv mut delay_samples : Int32
  priv mut feedback : Double
}

///|
/// A delay length in whole samples within a delay line's capacity: from 0
/// to the capacity, which is at least 1.
#valtype
pub struct DelaySamples {
  priv samples : Int32
  priv capacity : Int32
}

///|
pub fn DelaySamples::DelaySamples(
  samples : Int32,
  capacity~ : Int32,
) -> DelaySamples raise DspValueError {
  guard is_delay_samples(samples, capacity) else {
    raise InvalidDelaySamples(samples, capacity)
  }
  { samples, capacity, }
}

///|
/// `DelaySamples(samples, capacity~)` for values known to fit, without
/// raising; aborts otherwise.
pub fn DelaySamples::from_valid(
  samples : Int32,
  capacity~ : Int32,
) -> DelaySamples {
  guard is_delay_samples(samples, capacity) else {
    abort("delay samples do not fit the capacity")
  }
  { samples, capacity, }
}

///|
fn is_delay_samples(samples : Int32, capacity : Int32) -> Bool {
  capacity >= 1 && samples >= 0 && samples <= capacity
}

///|
/// A delay line's feedback amount, within the stable range of
/// `max_feedback_amount()` either side of 0.
#valtype
pub struct FeedbackAmount {
  priv amount : Double
}

///|
pub fn FeedbackAmount::FeedbackAmount(
  amount : Double,
) -> FeedbackAmount raise DspValueError {
  guard is_feedback_amount(amount) else { raise InvalidFeedbackAmount(amount) }
  { amount, }
}

///|
/// `FeedbackAmount(amount)` for `amount` known to be in range, without
/// raising; aborts otherwise.
pub fn FeedbackAmount::from_valid(amount : Double) -> FeedbackAmount {
  guard is_feedback_amount(amount) else { abort("not a feedback amount") }
  { amount, }
}

///|
/// Whether `FeedbackAmount(amount)` accepts `amount`.
pub fn is_feedback_amount(amount : Double) -> Bool {
  amount >= -max_feedback_amount() && amount <= max_feedback_amount()
}

///|
/// Create a delay line holding `delay`'s capacity of samples, delaying by
/// `delay`.
pub fn DelayLine::DelayLine(
  delay : DelaySamples,
  feedback~ : FeedbackAmount = { amount: 0.0, },
) -> DelayLine {
  {
    buffer: FixedArray::make(delay.capacity, 0.0),
    write_pos: 0,
    has_wrapped: false,
    delay_samples: delay.samples,
    feedback: feedback.amount,
  }
}

///|
/// Return the maximum representable delay length in samples.
pub fn DelayLine::max_delay_samples(self : DelayLine) -> Int32 {
  self.buffer.length()
}

///|
/// Return the active delay length in samples.
pub fn DelayLine::delay_samples(self : DelayLine) -> Int32 {
  self.delay_samples
}

///|
/// Return the active feedback amount.
pub fn DelayLine::feedback(self : DelayLine) -> Double {
  self.feedback
}

///|
/// Update the active delay length; `delay` is for this line's capacity, and
/// one for another capacity aborts.
pub fn DelayLine::set_delay_samples(
  self : DelayLine,
  delay : DelaySamples,
) -> Unit {
  guard delay.capacity == self.buffer.length() else {
    abort("delay samples for another capacity")
  }
  self.delay_samples = delay.samples
}

///|
/// Update the feedback amount.
pub fn DelayLine::set_feedback(
  self : DelayLine,
  feedback : FeedbackAmount,
) -> Unit {
  self.feedback = feedback.amount
}

///|
/// Copy circular-buffer history when capacities match.
///
/// Delay configuration remains owned by the destination. Returns `false` when
/// the capacities differ, leaving the destination history untouched.
pub fn DelayLine::copy_state_from(self : DelayLine, source : DelayLine) -> Bool {
  if self.buffer.length() != source.buffer.length() {
    return false
  }
  for index = 0; index < self.buffer.length(); index = index + 1 {
    self.buffer[index] = source.buffer[index]
  }
  self.write_pos = source.write_pos
  self.has_wrapped = source.has_wrapped
  true
}

///|
/// Clear audible delay state without changing the configured delay.
///
/// This is a constant-time valid-range reset: subsequent reads treat
/// unwritten samples as silence. The physical buffer contents may remain
/// until overwritten.
pub fn DelayLine::reset(self : DelayLine) -> Unit {
  self.has_wrapped = false
  self.write_pos = 0
}

///|
fn delay_flush(value : Float) -> Float {
  if value.abs() < 1.0e-30 {
    0.0
  } else {
    value
  }
}

///|
/// Process one input sample and return the delayed output sample.
pub fn DelayLine::tick(self : DelayLine, input : Float) -> Float {
  if self.delay_samples == 0 {
    let flushed_input = delay_flush(input)
    self.buffer[self.write_pos] = flushed_input
    self.advance_write_pos()
    flushed_input
  } else {
    let read_pos = delayed_read_pos(
      self.write_pos,
      self.delay_samples,
      self.buffer.length(),
    )
    let output = if self.has_wrapped || read_pos < self.write_pos {
      self.buffer[read_pos]
    } else {
      0.0
    }
    // Flush the unrounded sum, then round once at the history write.
    let sum = input.to_double() + output.to_double() * self.feedback
    self.buffer[self.write_pos] = if sum.abs() < 1.0e-30 {
      0.0
    } else {
      Float::from_double(sum)
    }
    self.advance_write_pos()
    output
  }
}

///|
/// Process one block of samples in place.
pub fn DelayLine::process(
  self : DelayLine,
  context : DspContext,
  buffer : AudioBuffer,
) -> Unit {
  let sample_count = effective_sample_count(context, buffer)
  if sample_count <= 0 {
    buffer.fill(0.0)
    return
  }

  for index = 0; index < sample_count; index = index + 1 {
    let input = buffer.get(index)
    buffer.set(index, self.tick(input))
  }

  for index = sample_count; index < buffer.length(); index = index + 1 {
    buffer.set(index, 0.0)
  }
}

///|
fn DelayLine::advance_write_pos(self : DelayLine) -> Unit {
  self.write_pos = self.write_pos + 1
  if self.write_pos >= self.buffer.length() {
    self.write_pos = 0
    self.has_wrapped = true
  }
}

///|
fn delayed_read_pos(
  write_pos : Int32,
  delay_samples : Int32,
  capacity : Int32,
) -> Int32 {
  let read_pos = write_pos - delay_samples
  if read_pos < 0 {
    read_pos + capacity
  } else {
    read_pos
  }
}

///|
pub fn max_feedback_amount() -> Double {
  0.99
}
