///|
/// Its lines at the reference rate, in samples: some of those of `StereoReverb`.
let mono_comb_tunings : ReadOnlyArray[Int32] = [1116, 1277, 1422, 1617]

///|
let mono_allpass_tunings : ReadOnlyArray[Int32] = [556, 225]

///|
const MONO_DEFAULT_DECAY_SECONDS : Double = 1.2

///|
/// What an allpass line sends back.
const MONO_ALLPASS_GAIN : Float = 0.5

///|
/// A line of the past that is written where it is read.
priv struct ReverbLine {
  buffer : FixedArray[Float]
  mut position : Int32
}

///|
fn ReverbLine::ReverbLine(size : Int32) -> ReverbLine {
  { buffer: FixedArray::make(size, 0.0), position: 0, }
}

///|
fn ReverbLine::oldest(self : ReverbLine) -> Float {
  self.buffer[self.position]
}

///|
/// Put `sample` in the place of the oldest.
fn ReverbLine::push(self : ReverbLine, sample : Float) -> Unit {
  self.buffer[self.position] = flush_denormal(sample)
  self.position += 1
  if self.position == self.buffer.length() {
    self.position = 0
  }
}

///|
fn ReverbLine::reset(self : ReverbLine) -> Unit {
  self.buffer.fill(0.0)
  self.position = 0
}

///|
priv struct MonoComb {
  line : ReverbLine
  feedback : Float
  mut smoothed : Float
}

///|
/// A small mono room for an embedded target: four damped combs side by side, and two allpasses
/// after them. It works in `Float` and remembers 6,213 samples at 44,100 Hz, which are 12.4 KB
/// at 22,050 Hz. Only the reverb comes out.
///
/// Noise comes out about as loud as it goes in, whatever the decay, and quieter with damping.
/// A steady low tone can come out much louder: 17 dB with a decay of 1.2 s, 29 dB with 20 s. It
/// sounds alike at each sample rate. `StereoReverb` is denser and has two ears.
struct MonoReverb {
  combs : FixedArray[MonoComb]
  allpasses : FixedArray[ReverbLine]
  /// How much the lowpass in each comb keeps of its last value.
  damping : Float
  gain : Float
}

///|
/// `decay_seconds`, from 0.2 to 20, is how long low tones take to fall by 60 dB. `damping`,
/// from 0 to 0.95, makes high tones fall sooner. Each line has at most 1,048,576 samples; a
/// sample rate that needs more raises `InvalidSampleRate`.
pub fn MonoReverb::MonoReverb(
  sample_rate : SampleRate,
  decay_seconds~ : Double = MONO_DEFAULT_DECAY_SECONDS,
  damping~ : Double = REVERB_DEFAULT_DAMPING,
) -> MonoReverb raise DspValueError {
  check_room(decay_seconds, damping)
  let rate = sample_rate.hz
  let longest = mono_comb_tunings[mono_comb_tunings.length() - 1]
  guard reverb_scaled_delay_i64(longest, rate) <= REVERB_MAX_DELAY_SAMPLES else {
    raise InvalidSampleRate(rate)
  }
  let mut energy = 0.0
  let combs = [
    for tuning in mono_comb_tunings => {
      let size = reverb_scaled_delay(tuning, rate)
      let feedback = reverb_feedback(size, rate, decay_seconds)
      // Of all that comes back of one sample.
      energy += 1.0 / (1.0 - feedback * feedback)
      MonoComb::{
        line: ReverbLine(size),
        feedback: Float::from_double(feedback),
        smoothed: 0.0,
      }
    }
  ]
  {
    combs: FixedArray::from_array(combs),
    allpasses: FixedArray::from_iter(
      mono_allpass_tunings
      .iter()
      .map(tuning => ReverbLine(reverb_scaled_delay(tuning, rate))),
    ),
    // As much in a second at every rate.
    damping: Float::from_double(
      @math.pow(damping, REVERB_REFERENCE_SAMPLE_RATE / rate),
    ),
    gain: Float::from_double(1.0 / energy.sqrt()),
  }
}

///|
/// Silence all that is left in it. To let the sound ring out, go on with silence instead.
pub fn MonoReverb::reset(self : MonoReverb) -> Unit {
  for comb in self.combs {
    comb.line.reset()
    comb.smoothed = 0.0
  }
  for line in self.allpasses {
    line.reset()
  }
}

///|
/// One sample of the reverb alone. A sample that is not finite counts as 0. If a sample is so
/// loud that the sum is not finite, this gives 0 and starts again from silence.
pub fn MonoReverb::tick(self : MonoReverb, sample : Float) -> Float {
  let { combs, allpasses, damping, gain, } = self
  let input = if sample.is_finite() { sample * gain } else { 0.0 }
  let mut wet : Float = 0.0
  for comb in combs {
    let heard = comb.line.oldest()
    comb.smoothed = flush_denormal(heard + damping * (comb.smoothed - heard))
    comb.line.push(input + comb.feedback * comb.smoothed)
    wet += heard
  }
  for line in allpasses {
    let heard = line.oldest()
    let kept = wet + MONO_ALLPASS_GAIN * heard
    line.push(kept)
    wet = heard - MONO_ALLPASS_GAIN * kept
  }
  guard wet.is_finite() else {
    self.reset()
    return 0.0
  }
  wet
}

///|
/// Put the reverb of `buffer` in its place.
pub fn MonoReverb::process_in_place(
  self : MonoReverb,
  buffer : MutArrayView[Float],
) -> Unit {
  for i in 0..<buffer.length() {
    buffer[i] = self.tick(buffer[i])
  }
}
