///|
/// Stateful fractional-sample delay line backed by a fixed-capacity circular
/// buffer with linear interpolation.
///
/// ## Semantics and invariants
///
/// - **Read/write ordering**: `read` inspects history written prior to the
///   current sample without advancing the write cursor, so callers may issue
///   multiple independent tap reads before calling `write`. `tick`,
///   `tick_with_delay`, `process`, and `process_modulated` read before writing,
///   matching `DelayLine`.
/// - **Causal minimum and maximum delay**:
///   - `read(delay_samples)` has a causal minimum delay of `1.0` sample (the
///     most recently written sample `x[n - 1]`) and a maximum valid delay of
///     `max_delay_samples().to_double()` (`x[n - capacity]`). Finite delays
///     outside `[1.0, capacity]` clamp to that range; non-finite (`NaN`, `±Inf`)
///     delays return `0.0`.
///   - `tick` and `tick_with_delay` accept delays in `[0.0, capacity]`. At
///     `0.0`, the line acts as a zero-delay passthrough (writes `input` with no
///     feedback and returns `input`), matching `DelayLine`. For `0.0 < d < 1.0`,
///     output linearly interpolates `(1 - d) * input + d * x[n - 1]`, and
///     feedback writes `input + d * x[n - 1] * feedback`, which is strictly
///     causal, continuous at both `0.0` and `1.0`, and bounded by `|feedback|`.
///     Finite delays below `0.0` clamp to `0.0` and above `capacity` clamp to
///     `capacity`; non-finite delays return `0.0` and write `input`.
/// - **Reset and valid history**: `reset()` is constant-time and clears the
///   audible history without zeroing the physical buffer. Unwritten indices
///   read as `0.0`, including when an interpolation pair straddles the written
///   boundary.
/// - **Frequency response and interpolation tradeoffs**: Linear interpolation
///   `s0 + frac * (s1 - s0)` is a two-tap FIR filter with unity DC gain and
///   exact reproduction at integer offsets (`frac == 0.0`). At fractional
///   offsets it introduces high-frequency roll-off that peaks at `frac == 0.5`
///   (where the response reaches `cos(pi * f / fs)`, -3 dB at `fs / 4` and a
///   null at Nyquist). This is lightweight and well-suited for chorus,
///   flanging, and modulated delays; higher-order cubic/allpass interpolation
///   would only be needed where bright high-frequency waveguide tuning is
///   critical.
/// - **Modulation discontinuities and feedback**: Continuous per-sample delay
///   modulation (`tick_with_delay`, `process_modulated`) avoids integer-step
///   zipper noise, producing smooth Doppler pitch shift. Abrupt jumps in delay
///   time or hitting the `[0, capacity]` / `[1, capacity]` clamps still cause
///   discontinuities, so control-rate changes should be smoothed with
///   `ParamSmoother` or `ParamRamp`. Feedback is bounded to
///   `[-max_feedback_amount(), max_feedback_amount()]` (`±0.99`) via
///   `FeedbackAmount`, keeping the feedback loop BIBO-stable for finite inputs.
/// - **Precision**: Only ring writes round to binary32. Live input, delay
///   positions, linear interpolation and feedback arithmetic use `Double`.
pub struct FractionalDelayLine {
  priv buffer : FixedArray[Float]
  priv mut write_pos : Int32
  // Before the first wrap after construction/reset, only indices below
  // write_pos are valid. Once has_wrapped is true, the whole buffer is valid.
  priv mut has_wrapped : Bool
  priv mut delay_samples : Double
  priv mut feedback : Double
}

///|
/// A fractional delay length in samples within a delay line's capacity:
/// finite, from `0.0` to `capacity.to_double()`, where `capacity >= 1`.
#valtype
pub struct FractionalDelaySamples {
  priv samples : Double
  priv capacity : Int32
}

///|
pub fn FractionalDelaySamples::FractionalDelaySamples(
  samples : Double,
  capacity~ : Int32,
) -> FractionalDelaySamples raise DspValueError {
  guard is_fractional_delay_samples(samples, capacity) else {
    raise InvalidFractionalDelaySamples(samples, capacity)
  }
  { samples, capacity, }
}

///|
/// `FractionalDelaySamples(samples, capacity~)` for values known to fit,
/// without raising; aborts otherwise.
pub fn FractionalDelaySamples::or_abort(
  samples : Double,
  capacity~ : Int32,
) -> FractionalDelaySamples {
  guard is_fractional_delay_samples(samples, capacity) else {
    abort("fractional delay samples do not fit the capacity")
  }
  { samples, capacity, }
}

///|
/// Whether `FractionalDelaySamples(samples, capacity~)` accepts `samples` and
/// `capacity`.
pub fn is_fractional_delay_samples(samples : Double, capacity : Int32) -> Bool {
  capacity >= 1 &&
  is_finite(samples) &&
  samples >= 0.0 &&
  samples <= capacity.to_double()
}

///|
/// Return the delay length in fractional samples.
pub fn FractionalDelaySamples::samples(self : FractionalDelaySamples) -> Double {
  self.samples
}

///|
/// Return the capacity in samples this delay value was validated against.
pub fn FractionalDelaySamples::capacity(self : FractionalDelaySamples) -> Int32 {
  self.capacity
}

///|
/// Create a fractional delay line holding `delay`'s capacity of samples,
/// delaying by `delay`.
pub fn FractionalDelayLine::FractionalDelayLine(
  delay : FractionalDelaySamples,
  feedback~ : FeedbackAmount = { amount: 0.0, },
) -> FractionalDelayLine {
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
pub fn FractionalDelayLine::max_delay_samples(
  self : FractionalDelayLine,
) -> Int32 {
  self.buffer.length()
}

///|
/// Return the active delay length in fractional samples.
pub fn FractionalDelayLine::delay_samples(self : FractionalDelayLine) -> Double {
  self.delay_samples
}

///|
/// Return the active feedback amount.
pub fn FractionalDelayLine::feedback(self : FractionalDelayLine) -> Double {
  self.feedback
}

///|
/// Update the active delay length; `delay` is for this line's capacity, and
/// one for another capacity aborts.
pub fn FractionalDelayLine::set_delay_samples(
  self : FractionalDelayLine,
  delay : FractionalDelaySamples,
) -> Unit {
  guard delay.capacity == self.buffer.length() else {
    abort("fractional delay samples for another capacity")
  }
  self.delay_samples = delay.samples
}

///|
/// Update the feedback amount.
pub fn FractionalDelayLine::set_feedback(
  self : FractionalDelayLine,
  feedback : FeedbackAmount,
) -> Unit {
  self.feedback = feedback.amount
}

///|
/// Copy circular-buffer history when capacities match.
///
/// Delay configuration remains owned by the destination. Returns `false` when
/// the capacities differ, leaving the destination history untouched.
pub fn FractionalDelayLine::copy_state_from(
  self : FractionalDelayLine,
  source : FractionalDelayLine,
) -> Bool {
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
/// Clear audible delay state without changing the configured delay or feedback.
///
/// This is a constant-time valid-range reset: subsequent reads treat unwritten
/// samples as silence. The physical buffer contents may remain until
/// overwritten.
pub fn FractionalDelayLine::reset(self : FractionalDelayLine) -> Unit {
  self.has_wrapped = false
  self.write_pos = 0
}

///|
/// Read a linearly interpolated sample at `delay_samples` behind the write
/// head without advancing write state.
///
/// Safe to call multiple times per sample for multi-tap reads before calling
/// `write`. Causal minimum delay is `1.0` sample (`x[n - 1]`) and maximum is
/// `max_delay_samples().to_double()` (`x[n - capacity]`). Finite out-of-range
/// values clamp to `[1.0, capacity]`; non-finite (`NaN`, `±Inf`) values return
/// `0.0`.
pub fn FractionalDelayLine::read(
  self : FractionalDelayLine,
  delay_samples : Double,
) -> Double {
  if !is_finite(delay_samples) {
    return 0.0
  }
  self.read_clamped(delay_samples)
}

///|
/// Write one sample into the circular buffer and advance the write cursor by
/// one slot. Values that are non-finite after rounding to `Float` are stored
/// as zero so they cannot poison the buffer or feedback loop.
pub fn FractionalDelayLine::write(
  self : FractionalDelayLine,
  sample : Double,
) -> Unit {
  let stored = Float::from_double(sample)
  self.buffer[self.write_pos] = if stored.is_finite() { stored } else { 0.0 }
  self.advance_write_pos()
}

///|
/// Process one input sample at the configured `delay_samples` and `feedback`,
/// returning the delayed output sample.
pub fn FractionalDelayLine::tick(
  self : FractionalDelayLine,
  input : Double,
) -> Double {
  self.tick_with_delay(input, self.delay_samples)
}

///|
/// Process one input sample at a per-sample `delay_samples` offset using the
/// configured `feedback`, without modifying `self.delay_samples`.
///
/// Non-finite `delay_samples` returns `0.0` and writes `input` with no
/// feedback. Finite values `<= 0.0` pass `input` through with no feedback.
/// Values in `(0.0, 1.0)` interpolate between `input` and `x[n - 1]` with
/// causal feedback `d * x[n - 1] * feedback`. Values in `[1.0, capacity]`
/// interpolate historical samples and write `input + output * feedback`.
/// Values above `capacity` clamp to `capacity`.
pub fn FractionalDelayLine::tick_with_delay(
  self : FractionalDelayLine,
  input : Double,
  delay_samples : Double,
) -> Double {
  if !is_finite(delay_samples) {
    self.write(input)
    return 0.0
  }
  if delay_samples <= 0.0 {
    self.write(input)
    return input
  }
  if delay_samples < 1.0 {
    let s1 = self.read_history(1)
    let raw_output = input + delay_samples * (s1 - input)
    let output = if is_finite(input) && !is_finite(raw_output) {
      (1.0 - delay_samples) * input + delay_samples * s1
    } else {
      raw_output
    }
    self.write(input + delay_samples * s1 * self.feedback)
    return output
  }
  let output = self.read_clamped(delay_samples)
  self.write(input + output * self.feedback)
  output
}

///|
/// Process one block of samples in place at the configured delay and feedback.
pub fn FractionalDelayLine::process(
  self : FractionalDelayLine,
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
    buffer.set(index, Float::from_double(self.tick(input.to_double())))
  }

  for index = sample_count; index < buffer.length(); index = index + 1 {
    buffer.set(index, 0.0)
  }
}

///|
/// Process one block of samples in place using per-sample fractional delay
/// offsets (in samples) read from `delay_samples`.
pub fn FractionalDelayLine::process_modulated(
  self : FractionalDelayLine,
  context : DspContext,
  buffer : AudioBuffer,
  delay_samples : BufferView,
) -> Unit {
  let mut sample_count = effective_sample_count(context, buffer)
  if delay_samples.length() < sample_count {
    sample_count = delay_samples.length()
  }
  if sample_count <= 0 {
    buffer.fill(0.0)
    return
  }

  for index = 0; index < sample_count; index = index + 1 {
    let input = buffer.get(index)
    buffer.set(
      index,
      Float::from_double(
        self.tick_with_delay(
          input.to_double(),
          delay_samples.get(index).to_double(),
        ),
      ),
    )
  }

  for index = sample_count; index < buffer.length(); index = index + 1 {
    buffer.set(index, 0.0)
  }
}

///|
fn FractionalDelayLine::read_history(
  self : FractionalDelayLine,
  offset : Int32,
) -> Double {
  let pos = delayed_read_pos(self.write_pos, offset, self.buffer.length())
  if self.has_wrapped || pos < self.write_pos {
    self.buffer[pos].to_double()
  } else {
    0.0
  }
}

///|
fn FractionalDelayLine::read_clamped(
  self : FractionalDelayLine,
  delay_samples : Double,
) -> Double {
  let capacity = self.buffer.length()
  let max_delay = capacity.to_double()
  let clamped = if delay_samples < 1.0 {
    1.0
  } else if delay_samples > max_delay {
    max_delay
  } else {
    delay_samples
  }
  let base = clamped.floor().to_int()
  let frac = clamped - base.to_double()
  let pos0 = delayed_read_pos(self.write_pos, base, capacity)
  let s0 = if self.has_wrapped || pos0 < self.write_pos {
    self.buffer[pos0].to_double()
  } else {
    0.0
  }
  if frac == 0.0 || base >= capacity {
    s0
  } else {
    let pos1 = if pos0 == 0 { capacity - 1 } else { pos0 - 1 }
    let s1 = if self.has_wrapped || pos1 < self.write_pos {
      self.buffer[pos1].to_double()
    } else {
      0.0
    }
    s0 + frac * (s1 - s0)
  }
}

///|
fn FractionalDelayLine::advance_write_pos(self : FractionalDelayLine) -> Unit {
  self.write_pos = self.write_pos + 1
  if self.write_pos >= self.buffer.length() {
    self.write_pos = 0
    self.has_wrapped = true
  }
}
