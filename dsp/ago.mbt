///|
/// What a signal was some time ago. The time is a signal too: it can move, which
/// bends the pitch as a tape does, or jump, which fades to the new place.
///
/// For each slice of a block, `aim` says where every sample is read. Then `read`
/// and `write` take the slice, in this order where the output reaches the input
/// (`loops`). There a slice is taken in runs, each as long as `reach` says, so that
/// nothing is read before it is written. Elsewhere `write` comes first.
///
/// Allocates only when it is made.
pub struct Ago {
  priv line : FractionalDelayLine
  priv loops : Bool
  priv hz : Double
  priv longest : Double
  /// For each sample of the slice, how many samples ago it is read, the place that
  /// fades out, and the share which that still has.
  priv places : FixedArray[Double]
  priv old_places : FixedArray[Double]
  priv old_shares : FixedArray[Double]
  /// Whether the slice is read at one place, `now`, all along.
  priv mut is_steady : Bool
  /// The time that gave `now`, as it came.
  priv mut asked : Float
  /// The place of the last sample. Below 0: nothing was read yet.
  priv mut now : Double
  priv mut old : Double
  /// How many samples of the fade are left, of `fade`.
  priv mut fading : Int32
  priv fade : Int32
  /// How many samples were written of the slice that is read.
  priv mut ahead : Int32
  priv loudness : LoopLoudness
  /// For how many samples more something audible is in the line.
  priv mut audible : Int32
}

///|
/// From one sample to the next, a time can move by so many samples. More is a jump.
const AGO_LONGEST_MOVE : Double = 2.0

///|
const AGO_FADE_SECONDS : Double = 0.01

///|
/// 100 dB below full scale.
const AGO_AUDIBLE : Float = 0.00001

///|
/// Computing goes on with 0 below this. Far smaller numbers are slow on many
/// machines, and nobody hears them.
const AGO_NOTHING : Float = 1.0e-20

///|
/// How much a `Float` can be beside the number that it stands for, as a share of
/// it, after one calculation.
const AGO_ROUNDING : Double = 1.1920928955078125e-7

///|
/// Whether an `Ago` can remember so many seconds.
pub fn Ago::is_valid_longest(
  seconds : Double,
  sample_rate : SampleRate,
) -> Bool {
  is_finite_positive(seconds) && seconds * sample_rate.hz() <= AGO_LONGEST_LINE
}

///|
const AGO_LONGEST_LINE : Double = 16777216.0

///|
/// `longest_s` is the longest time that can be asked for, in seconds. Longer ones
/// count as that. Aborts unless `Ago::is_valid_longest(longest_s, sample_rate)`.
pub fn Ago::Ago(
  longest_s~ : Double,
  loops~ : Bool,
  block_size~ : Int32,
  sample_rate~ : SampleRate,
) -> Ago {
  guard Ago::is_valid_longest(longest_s, sample_rate) else {
    abort("not a longest time")
  }
  let hz = sample_rate.hz()
  let longest = whole_if_near(longest_s * hz).max(1.0)
  // One block, as it can be written before it is read, and one sample to read
  // between samples.
  let capacity = longest.ceil().to_int() + block_size + 1
  {
    line: FractionalDelayLine(
      FractionalDelaySamples::assume_valid(samples=0.0, capacity~),
    ),
    loops,
    hz,
    longest,
    places: FixedArray::make(block_size, 0.0),
    old_places: FixedArray::make(block_size, 0.0),
    old_shares: FixedArray::make(block_size, 0.0),
    is_steady: false,
    asked: 0.0,
    now: -1.0,
    old: 0.0,
    fading: 0,
    fade: (AGO_FADE_SECONDS * hz).round().to_int().max(1),
    ahead: 0,
    loudness: LoopLoudness(capacity.max(hz.to_int()), hz),
    audible: 0,
  }
}

///|
/// Seconds come as `Float`, which puts them a little beside the sample they mean.
fn whole_if_near(samples : Double) -> Double {
  let whole = samples.round()
  if (samples - whole).abs() <= samples * AGO_ROUNDING {
    whole
  } else {
    samples
  }
}

///|
/// How many samples ago the last sample was read.
pub fn Ago::samples(self : Ago) -> Double {
  self.now
}

///|
/// Take the times of samples `[from, until)`, in seconds.
pub fn Ago::aim(
  self : Ago,
  seconds : AudioBuffer,
  from : Int32,
  until : Int32,
) -> Unit {
  self.is_steady = self.fading == 0 && self.now >= 0.0
  for i in from..<until {
    if seconds.get(i) != self.asked {
      self.is_steady = false
      break
    }
  }
  guard !self.is_steady else { return }
  let least = if self.loops { 1.0 } else { 0.0 }
  for i in from..<until {
    let time = seconds.get(i)
    let asked = time.to_double() * self.hz
    // Not a number is none of them.
    let goal = if asked >= self.longest {
      self.longest
    } else if asked > least {
      whole_if_near(asked).max(least)
    } else {
      least
    }
    if self.now < 0.0 || (goal - self.now).abs() <= AGO_LONGEST_MOVE {
      self.now = goal
      self.asked = time
    } else if self.fading == 0 {
      self.old = self.now
      self.now = goal
      self.asked = time
      self.fading = self.fade
    }
    self.places[i] = self.now
    self.old_places[i] = self.old
    self.old_shares[i] = self.fading.to_double() / self.fade.to_double()
    if self.fading > 0 {
      self.fading -= 1
    }
  }
}

///|
/// How many samples from `from` on, at least one and at most up to `until`, read only
/// what is written before `from`. They have to be aimed.
pub fn Ago::reach(self : Ago, from : Int32, until : Int32) -> Int32 {
  if self.is_steady {
    return self.now.to_int().min(until - from)
  }
  for i in (from + 1)..<until {
    let needed = (i - from + 1).to_double()
    if self.places[i] < needed ||
      (self.old_shares[i] > 0.0 && self.old_places[i] < needed) {
      return i - from
    }
  }
  until - from
}

///|
pub fn Ago::read(
  self : Ago,
  output : AudioBuffer,
  from : Int32,
  until : Int32,
) -> Unit {
  let line = self.line
  if self.is_steady {
    let place = self.now + self.ahead.to_double()
    self.ahead = 0
    if place == place.floor() {
      line.copy_past(output, from, until, place.to_int())
    } else {
      for i in from..<until {
        let sample = line.read_clamped(place - (i - from).to_double())
        output.set(i, Float::from_double(sample))
      }
    }
    return
  }
  for i in from..<until {
    let ahead = (self.ahead - (i - from)).to_double()
    let sample = line.read_clamped(self.places[i] + ahead)
    let share = self.old_shares[i]
    let sample = if share > 0.0 {
      let old = line.read_clamped(self.old_places[i] + ahead)
      sample + (old - sample) * share
    } else {
      sample
    }
    output.set(i, Float::from_double(sample))
  }
  self.ahead = 0
}

///|
pub fn Ago::write(
  self : Ago,
  input : AudioBuffer,
  from : Int32,
  until : Int32,
) -> Unit {
  if !self.loops {
    self.ahead = until - from
  }
  let mut loudest : Float = 0.0
  for i in from..<until {
    let level = input.get(i).abs()
    // What is not a number is kept, as nothing is louder.
    if level > loudest || level.is_nan() {
      loudest = level
    }
  }
  if loudest.is_finite() &&
    (!self.loops || self.loudness.passes(loudest, until - from)) {
    for i in from..<until {
      let sample = input.get(i)
      let level = sample.abs()
      if level > AGO_AUDIBLE {
        self.audible = self.line.max_delay_samples()
      } else if self.audible > 0 {
        self.audible -= 1
      }
      self.line.push(if level < AGO_NOTHING { 0.0 } else { sample })
    }
    return
  }
  for i in from..<until {
    let sample = input.get(i)
    let sample : Float = if sample.is_finite() { sample } else { 0.0 }
    let sample = if self.loops { self.loudness.limit(sample) } else { sample }
    let level = sample.abs()
    if level > AGO_AUDIBLE {
      self.audible = self.line.max_delay_samples()
    } else if self.audible > 0 {
      self.audible -= 1
    }
    self.line.push(if level < AGO_NOTHING { 0.0 } else { sample })
  }
}

///|
/// Whether nothing audible can come out any more, whatever the time is.
pub fn Ago::is_silent(self : Ago) -> Bool {
  self.audible == 0
}

///|
/// Nothing more is played into it. From now on a loop that would not end by itself
/// is brought to an end.
pub fn Ago::release(self : Ago) -> Unit {
  self.loudness.release()
}

///|
/// It is played again.
pub fn Ago::hold(self : Ago) -> Unit {
  self.loudness.hold()
}

///|
pub fn Ago::reset(self : Ago) -> Unit {
  self.line.reset()
  self.is_steady = false
  self.now = -1.0
  self.old = 0.0
  self.fading = 0
  self.ahead = 0
  self.audible = 0
  self.loudness.reset()
}

///|
/// Full scale at the usual gain of the master.
const LOOP_LOUDEST : Double = 2.0

///|
/// Keeps a loop from growing for ever. It is turned down by its loudest sample of
/// the last turn, so that all of a turn is turned down alike: a level that fell
/// between two loud moments would lift what is between them, turn by turn, until
/// the wave is flat.
priv struct LoopLoudness {
  /// A turn of the loop or more, and at least a second.
  window : Int32
  mut left : Int32
  /// The loudest sample of this window, and of the one before.
  mut loudest : Double
  mut before : Double
  mut gain : Double
  /// How much louder it can get from one sample to the next.
  rise : Double
  /// Whole windows since the release. Below 0: it is not released.
  mut released : Int32
  /// How much a window has to be softer than the one before to end by itself.
  fall : Double
  /// What closes a loop. It stays 1 until then.
  mut closing : Double
  mut is_closing : Bool
  halving : Double
}

///|
fn LoopLoudness::LoopLoudness(window : Int32, hz : Double) -> LoopLoudness {
  let seconds = window.to_double() / hz
  {
    window,
    left: window,
    loudest: 0.0,
    before: 0.0,
    gain: 1.0,
    rise: @math.pow(10.0, 3.0 / 20.0 / hz),
    released: -1,
    fall: @math.pow(10.0, -seconds / 20.0),
    closing: 1.0,
    is_closing: false,
    halving: @math.pow(0.5, 1.0 / hz),
  }
}

///|
/// Whether `count` samples, the loudest of them as given, go through as they are. If
/// so they are counted.
fn LoopLoudness::passes(
  self : LoopLoudness,
  loudest : Float,
  count : Int32,
) -> Bool {
  let level = self.loudest.max(loudest.to_double())
  guard self.gain == 1.0 &&
    !self.is_closing &&
    level.max(self.before) <= LOOP_LOUDEST &&
    count < self.left else {
    return false
  }
  self.loudest = level
  self.left -= count
  true
}

///|
fn LoopLoudness::limit(self : LoopLoudness, sample : Float) -> Float {
  let input = sample.to_double()
  self.loudest = self.loudest.max(input.abs())
  let level = self.loudest.max(self.before)
  let goal = if level > LOOP_LOUDEST { LOOP_LOUDEST / level } else { 1.0 }
  self.gain = goal.min(self.gain * self.rise)
  self.left -= 1
  if self.left == 0 {
    self.end_window()
  }
  if self.is_closing {
    self.closing *= self.halving
  }
  if self.gain == 1.0 && !self.is_closing {
    sample
  } else {
    Float::from_double(input * self.gain * self.closing)
  }
}

///|
fn LoopLoudness::end_window(self : LoopLoudness) -> Unit {
  if self.released >= 0 {
    self.released += 1
    // The first is not whole, and two whole ones are compared.
    if self.released > 2 && self.loudest > self.before * self.fall {
      self.is_closing = true
    }
  }
  self.before = self.loudest
  self.loudest = 0.0
  self.left = self.window
}

///|
fn LoopLoudness::release(self : LoopLoudness) -> Unit {
  if self.released < 0 {
    self.released = 0
  }
}

///|
fn LoopLoudness::hold(self : LoopLoudness) -> Unit {
  self.released = -1
  self.is_closing = false
  self.closing = 1.0
}

///|
fn LoopLoudness::reset(self : LoopLoudness) -> Unit {
  self.left = self.window
  self.loudest = 0.0
  self.before = 0.0
  self.gain = 1.0
  self.hold()
}
