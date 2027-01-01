///|
const REVERB_REFERENCE_SAMPLE_RATE : Double = 44100.0

///|
const REVERB_INPUT_GAIN : Double = 0.015

///|
const REVERB_OUTPUT_GAIN : Double = 0.12

///|
const REVERB_DEFAULT_DECAY_SECONDS : Double = 2.4

///|
const REVERB_DEFAULT_DAMPING : Double = 0.35

///|
priv struct ReverbComb {
  buffer : FixedArray[Float]
  mut position : Int32
  feedback : Double
  damping : Double
  mut filter_state : Double
}

///|
fn ReverbComb::ReverbComb(
  size : Int32,
  sample_rate : Double,
  decay_seconds : Double,
  damping : Double,
) -> ReverbComb {
  {
    buffer: FixedArray::make(size, 0.0),
    position: 0,
    feedback: reverb_feedback(size, sample_rate, decay_seconds),
    damping,
    filter_state: 0.0,
  }
}

///|
/// What a loop of `size` samples keeps each time, to fall by 60 dB in `decay_seconds`.
fn reverb_feedback(
  size : Int32,
  sample_rate : Double,
  decay_seconds : Double,
) -> Double {
  let delay_seconds = size.to_double() / sample_rate
  @math.pow(0.001, delay_seconds / decay_seconds)
}

///|
/// `value`, or 0 for a value too small to hear, so the state holds no
/// denormals.
fn reverb_flush(value : Double) -> Double {
  if value.abs() < 1.0e-30 {
    0.0
  } else {
    value
  }
}

///|
fn ReverbComb::reset(self : ReverbComb) -> Unit {
  self.buffer.fill(0.0)
  self.position = 0
  self.filter_state = 0.0
}

///|
/// The delayed sample, or the non-finite value written in its place.
fn ReverbComb::tick(self : ReverbComb, input : Double) -> Double {
  let delayed = self.buffer[self.position].to_double()
  let filtered = reverb_flush(
    delayed * (1.0 - self.damping) + self.filter_state * self.damping,
  )
  let written = Float::from_double(
    reverb_flush(input + filtered * self.feedback),
  )
  self.filter_state = filtered
  self.buffer[self.position] = written
  self.position += 1
  if self.position == self.buffer.length() {
    self.position = 0
  }
  if written.is_finite() {
    delayed
  } else {
    written.to_double()
  }
}

///|
priv struct ReverbAllpass {
  buffer : FixedArray[Float]
  mut position : Int32
}

///|
fn ReverbAllpass::ReverbAllpass(size : Int32) -> ReverbAllpass {
  { buffer: FixedArray::make(size, 0.0), position: 0, }
}

///|
fn ReverbAllpass::reset(self : ReverbAllpass) -> Unit {
  self.buffer.fill(0.0)
  self.position = 0
}

///|
/// The allpass output, or the non-finite value written in its place.
fn ReverbAllpass::tick(self : ReverbAllpass, input : Double) -> Double {
  let delayed = self.buffer[self.position].to_double()
  let output = reverb_flush(delayed - input)
  let written = Float::from_double(reverb_flush(input + delayed * 0.5))
  self.buffer[self.position] = written
  self.position += 1
  if self.position == self.buffer.length() {
    self.position = 0
  }
  if written.is_finite() {
    output
  } else {
    written.to_double()
  }
}

///|
/// Wet-only stereo room reverb with fixed delay lengths and preallocated state.
///
/// The network is eight parallel damped feedback combs followed by four serial
/// allpasses per channel. Delay lengths use the published Freeverb tunings,
/// scaled once for the requested sample rate. `decay_seconds` is the low-
/// frequency T60, from 0.2 to 20 seconds; `damping` is a normalized
/// high-frequency loss coefficient, from 0 to 0.95.
struct StereoReverb {
  decay_seconds : Double
  left_combs : Array[ReverbComb]
  right_combs : Array[ReverbComb]
  left_allpasses : Array[ReverbAllpass]
  right_allpasses : Array[ReverbAllpass]
}

///|
/// How long its lines are at the reference rate, in samples.
let comb_tunings : ReadOnlyArray[Int32] = [
  1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617,
]

///|
let allpass_tunings : ReadOnlyArray[Int32] = [556, 441, 341, 225]

///|
/// How much longer those of the right ear are.
const REVERB_STEREO_SPREAD : Int32 = 23

///|
const REVERB_MAX_DELAY_SAMPLES : Int64 = 1048576L

///|
fn reverb_scaled_delay_i64(base : Int32, sample_rate : Double) -> Int64 {
  let scaled = (base.to_double() * sample_rate / REVERB_REFERENCE_SAMPLE_RATE).round()
  if !is_finite(scaled) || scaled > REVERB_MAX_DELAY_SAMPLES.to_double() {
    REVERB_MAX_DELAY_SAMPLES + 1L
  } else if scaled >= 1.0 {
    scaled.to_int64()
  } else {
    1L
  }
}

///|
fn reverb_scaled_delay(base : Int32, sample_rate : Double) -> Int32 {
  let scaled = reverb_scaled_delay_i64(base, sample_rate)
  if scaled > REVERB_MAX_DELAY_SAMPLES {
    REVERB_MAX_DELAY_SAMPLES.to_int()
  } else {
    scaled.to_int()
  }
}

///|
fn check_room(
  decay_seconds : Double,
  damping : Double,
) -> Unit raise DspValueError {
  guard decay_seconds >= 0.2 && decay_seconds <= 20.0 else {
    raise InvalidDecayTime(decay_seconds)
  }
  guard damping >= 0.0 && damping <= 0.95 else { raise InvalidDamping(damping) }
}

///|
/// Build a stereo reverb scaled to `sample_rate`.
///
/// Each scaled delay line is bounded to at most 1,048,576 samples, which
/// limits `sample_rate` to at most 28,196,468 Hz; higher sample rates raise
/// `InvalidSampleRate`. `decay_seconds` must be in 0.2 to 20 seconds and
/// `damping` in 0 to 0.95.
pub fn StereoReverb::StereoReverb(
  sample_rate : SampleRate,
  decay_seconds~ : Double = REVERB_DEFAULT_DECAY_SECONDS,
  damping~ : Double = REVERB_DEFAULT_DAMPING,
) -> StereoReverb raise DspValueError {
  check_room(decay_seconds, damping)
  let rate = sample_rate.hz
  let stereo_spread_i64 = reverb_scaled_delay_i64(REVERB_STEREO_SPREAD, rate)
  let longest = comb_tunings[comb_tunings.length() - 1]
  let max_delay_i64 = reverb_scaled_delay_i64(longest, rate) + stereo_spread_i64
  guard max_delay_i64 <= REVERB_MAX_DELAY_SAMPLES else {
    raise InvalidSampleRate(rate)
  }
  let stereo_spread = stereo_spread_i64.to_int()
  {
    decay_seconds,
    left_combs: [
      for n in comb_tunings => {
        ReverbComb(reverb_scaled_delay(n, rate), rate, decay_seconds, damping)
      }
    ],
    right_combs: [
      for n in comb_tunings => {
        ReverbComb(
          reverb_scaled_delay(n, rate) + stereo_spread,
          rate,
          decay_seconds,
          damping,
        )
      }
    ],
    left_allpasses: [
      for n in allpass_tunings => ReverbAllpass(reverb_scaled_delay(n, rate))
    ],
    right_allpasses: [
      for n in allpass_tunings => {
        ReverbAllpass(reverb_scaled_delay(n, rate) + stereo_spread)
      }
    ],
  }
}

///|
/// The seconds until what is in it has fallen by 75 dB.
pub fn StereoReverb::tail(self : StereoReverb) -> Double {
  // It falls by 60 dB in its decay.
  self.decay_seconds * 75.0 / 60.0
}

///|
/// All that it remembers of both ears, in seconds.
pub fn StereoReverb::past() -> Double {
  let samples = [..comb_tunings, ..allpass_tunings]
    .iter()
    .fold(init=0, (sum, left) => {
      let right = left + REVERB_STEREO_SPREAD
      sum + left + right
    })
  samples.to_double() / REVERB_REFERENCE_SAMPLE_RATE
}

///|
/// The samples that the longest way through its lines takes once. After so long a silence
/// in and out nothing is left in it.
pub fn StereoReverb::longest_way(self : StereoReverb) -> Int32 {
  let allpasses = for line in self.right_allpasses; sum = 0 {
    continue sum + line.buffer.length()
  } nobreak {
    sum
  }
  for comb in self.right_combs; longest = 0 {
    continue longest.max(comb.buffer.length())
  } nobreak {
    longest + allpasses
  }
}

///|
/// Clear the complete late-field state. Ordinary zero-input processing should
/// be used to preserve and drain a tail; reset is for an explicit hard stop.
pub fn StereoReverb::reset(self : StereoReverb) -> Unit {
  for comb in self.left_combs {
    comb.reset()
  }
  for comb in self.right_combs {
    comb.reset()
  }
  for allpass in self.left_allpasses {
    allpass.reset()
  }
  for allpass in self.right_allpasses {
    allpass.reset()
  }
}

///|
fn reverb_channel_tick(
  combs : Array[ReverbComb],
  allpasses : Array[ReverbAllpass],
  input : Double,
) -> Double {
  let mut output = 0.0
  for comb in combs {
    output += comb.tick(input)
  }
  for allpass in allpasses {
    output = allpass.tick(output)
  }
  reverb_flush(output * REVERB_OUTPUT_GAIN)
}

///|
/// Render wet stereo only, the first `frames` samples. Inputs and outputs may be reused across calls; no
/// allocation occurs in this audio-rate path. A sample that makes an output
/// or the state non-finite comes out as computed and clears the state.
pub fn StereoReverb::process(
  self : StereoReverb,
  input~ : StereoView,
  output~ : MutStereoView,
  frames~ : Int32 = output.length(),
) -> Unit {
  let left_input = input.left
  let right_input = input.right
  let left_output = output.left
  let right_output = output.right
  let frames = frames.min(output.length())
  let count = frames.min(input.length())
  for i in 0..<count {
    let input = reverb_flush(
      (left_input[i].to_double() + right_input[i].to_double()) *
      REVERB_INPUT_GAIN,
    )
    let left = reverb_channel_tick(self.left_combs, self.left_allpasses, input)
    let right = reverb_channel_tick(
      self.right_combs,
      self.right_allpasses,
      input,
    )
    if !is_finite(left) || !is_finite(right) {
      self.reset()
    }
    left_output[i] = Float::from_double(left)
    right_output[i] = Float::from_double(right)
  }
  for i in count..<frames {
    left_output[i] = 0.0
    right_output[i] = 0.0
  }
}
