///|
/// What a signal was some time ago. The time is a signal too: it can move, which
/// bends the pitch as a tape does, or jump, which fades to the new time.
///
/// For each slice of a block, `set_times` says where every sample is read. Then `read`
/// and `write` take the slice, in this order where the output reaches the input
/// (`loops`). There a slice is taken in runs, each as long as `reach` says, so that
/// nothing is read before it is written. Elsewhere `write` comes first.
///
/// Allocates only when it is made.
struct Ago {
  line : FractionalDelayLine
  loops : Bool
  hz : Double
  longest : Double
  /// For each sample of the slice, how many samples ago it is read, the delay that
  /// fades out, and the share which that still has.
  delays : FixedArray[Double]
  old_delays : FixedArray[Double]
  old_shares : FixedArray[Double]
  /// Whether the slice is read with one delay, `now`, all along.
  mut is_steady : Bool
  /// The time that gave `now`, as it came.
  mut asked : Float
  /// The delay of the last sample. Below 0: nothing was read yet.
  mut now : Double
  mut old : Double
  /// How many samples of the fade are left, of `fade`.
  mut fading : Int32
  fade : Int32
  /// How many samples were written of the slice that is read.
  mut ahead : Int32
  loudness : LoopLoudness
  /// For how many samples more something audible is in the line.
  mut audible : Int32
}

///|
/// From one sample to the next, a time can move by so many samples. More is a jump.
const AGO_LONGEST_MOVE : Double = 2.0

///|
/// How far a time can move during a block, in seconds. If it goes farther it jumps, and
/// should do so at once.
pub fn Ago::longest_move(context : DspContext) -> Double {
  // Less than `set_times` follows, as a time in `Float` is a little beside the one meant.
  0.95 *
  AGO_LONGEST_MOVE *
  context.block_size.to_double() /
  context.sample_rate.hz
}

///|
const AGO_FADE_SECONDS : Double = 0.01

///|
/// The least that counts as sound, 100 dB below full scale.
const AUDIBLE : Float = 0.00001

///|
/// Whether this sample counts as sound.
pub fn is_audible(sample : Float) -> Bool {
  sample.abs() > AUDIBLE
}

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
  is_finite_positive(seconds) && seconds * sample_rate.hz <= AGO_LONGEST_LINE
}

///|
const AGO_LONGEST_LINE : Double = 16777216.0

///|
/// What becomes of a sound that comes back to the same `Ago`.
pub(all) enum AgoLoop {
  /// None does.
  NoLoop
  /// It gets weaker at every turn, and is left as it is.
  Weaker
  /// It could get louder and louder, and is kept at full scale.
  CanGrow
}

///|
/// Where the past of a signal in this range is. Before the signal began it is silent.
pub fn Ago::range(signal : Range) -> Range {
  Range(signal.least.min(0.0), signal.most.max(0.0))
}

///|
/// `longest_s` is the longest time that can be asked for, in seconds. Longer ones
/// count as that. Aborts unless
/// `Ago::is_valid_longest(longest_s, sample_rate)`.
pub fn Ago::Ago(
  longest_s~ : Double,
  turns~ : AgoLoop,
  block_size~ : Int32,
  sample_rate~ : SampleRate,
) -> Ago {
  guard Ago::is_valid_longest(longest_s, sample_rate) else {
    abort("not a longest time")
  }
  let hz = sample_rate.hz
  let longest = whole_if_near(longest_s * hz).max(1.0)
  // One block, as it can be written before it is read, and one sample to read
  // between samples.
  let capacity = longest.ceil().to_int() + block_size + 1
  {
    line: FractionalDelayLine(
      FractionalDelaySamples::assume_valid(samples=0.0, capacity~),
    ),
    loops: !(turns is NoLoop),
    hz,
    longest,
    delays: FixedArray::make(block_size, 0.0),
    old_delays: FixedArray::make(block_size, 0.0),
    old_shares: FixedArray::make(block_size, 0.0),
    is_steady: false,
    asked: 0.0,
    now: -1.0,
    old: 0.0,
    fading: 0,
    fade: (AGO_FADE_SECONDS * hz).round().to_int().max(1),
    ahead: 0,
    loudness: LoopLoudness(hz, can_grow=turns is CanGrow),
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
pub fn Ago::set_times(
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
    self.delays[i] = self.now
    self.old_delays[i] = self.old
    self.old_shares[i] = self.fading.to_double() / self.fade.to_double()
    if self.fading > 0 {
      self.fading -= 1
    }
  }
}

///|
/// How many samples from `from` on, at least one and at most up to `until`, read only
/// what is written before `from`. `set_times` has to come first.
pub fn Ago::reach(self : Ago, from : Int32, until : Int32) -> Int32 {
  if self.is_steady {
    return self.now.to_int().min(until - from)
  }
  for i in (from + 1)..<until {
    let needed = (i - from + 1).to_double()
    if self.delays[i] < needed ||
      (self.old_shares[i] > 0.0 && self.old_delays[i] < needed) {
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
    let delay = self.now + self.ahead.to_double()
    self.ahead = 0
    if delay == delay.floor() {
      line.copy_past(output, from, until, delay.to_int())
    } else {
      for i in from..<until {
        let sample = line.read_clamped(delay - (i - from).to_double())
        output.set(i, Float::from_double(sample))
      }
    }
    return
  }
  for i in from..<until {
    let ahead = (self.ahead - (i - from)).to_double()
    let sample = line.read_clamped(self.delays[i] + ahead)
    let share = self.old_shares[i]
    let sample = if share > 0.0 {
      let old = line.read_clamped(self.old_delays[i] + ahead)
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
      if is_audible(sample) {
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
    let sample = if self.loops {
      let turn = if self.is_steady { self.now } else { self.delays[i] }
      self.loudness.limit(sample, turn)
    } else {
      sample
    }
    let level = sample.abs()
    if is_audible(sample) {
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
/// What played into it is over. From now on a loop fades out, unless it does so
/// fast enough by itself.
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
/// How fast a released loop falls at least, in decibels a second. One that can grow has
/// no end of its own. The other would come to one, but maybe after hours.
const GROWING_FALL : Double = 10.0

///|
const WEAKER_FALL : Double = 1.0

///|
/// Keeps a loop from growing for ever. It is turned down by its loudest sample of
/// the last turn, so that all of a turn is turned down alike: a level that fell
/// between two loud moments would lift what is between them, turn by turn, until
/// the wave is flat. One that stayed much longer than a turn would turn it down again
/// and again, until nothing is left.
///
/// Once released, it is held below a level that falls. Every sample is compared with
/// the level at its own moment. So a loop falls evenly, however long a turn is, and
/// one that falls faster by itself never touches it.
priv struct LoopLoudness {
  /// How many samples are left of this window, which is a turn of the loop or more.
  mut left : Int32
  shortest : Int32
  /// The loudest sample of this window, and of the one before, over `scale`.
  mut loudest : Double
  mut before : Double
  /// What they may be.
  mut most : Double
  usual_most : Double
  mut gain : Double
  /// How much louder it can get from one sample to the next.
  rise : Double
  /// 1 until it falls.
  mut scale : Double
  fall : Double
  /// Samples from the release until it falls. Below 0: it is held.
  wait : Int32
  mut waiting : Int32
}

///|
/// Half a period of the lowest note that is heard as one. In a shorter window, the
/// wave itself would be loud and quiet.
const LOOP_WINDOW_SECONDS : Double = 0.01

///|
/// What was struck just before the release can still sound for so long.
const RELEASE_WAIT_SECONDS : Double = 1.0

///|
fn LoopLoudness::LoopLoudness(hz : Double, can_grow~ : Bool) -> LoopLoudness {
  let per_sample = (decibels : Double) => @math.pow(10.0, decibels / 20.0 / hz)
  let (most, fall) = if can_grow {
    (LOOP_LOUDEST, GROWING_FALL)
  } else {
    (@double.infinity, WEAKER_FALL)
  }
  let shortest = (LOOP_WINDOW_SECONDS * hz).to_int().max(1)
  {
    left: shortest,
    shortest,
    wait: (RELEASE_WAIT_SECONDS * hz).to_int().max(1),
    loudest: 0.0,
    before: 0.0,
    most,
    usual_most: most,
    gain: 1.0,
    rise: per_sample(3.0),
    scale: 1.0,
    fall: per_sample(-fall),
    waiting: -1,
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
    self.waiting < 0 &&
    level.max(self.before) <= self.most &&
    count < self.left else {
    return false
  }
  self.loudest = level
  self.left -= count
  true
}

///|
/// `sample`, turned down if need be. `turn` is how many samples ago it was heard last.
fn LoopLoudness::limit(
  self : LoopLoudness,
  sample : Float,
  turn : Double,
) -> Float {
  let input = sample.to_double()
  if self.waiting > 0 {
    self.waiting -= 1
    if self.waiting == 0 {
      self.most = self.loudest.max(self.before).min(self.most)
    }
  } else if self.waiting == 0 {
    self.scale = (self.scale * self.fall).max(LOOP_NOTHING)
  }
  self.loudest = self.loudest.max(input.abs() / self.scale)
  let level = self.loudest.max(self.before)
  let goal = if level > self.most { self.most / level } else { 1.0 }
  self.gain = goal.min(self.gain * self.rise)
  self.left -= 1
  if self.left == 0 {
    self.before = self.loudest
    self.loudest = 0.0
    self.left = turn.ceil().to_int().max(self.shortest)
  }
  if self.gain == 1.0 {
    sample
  } else {
    Float::from_double(input * self.gain)
  }
}

///|
/// Far below what can be heard, and far from 0, by which nothing can be divided.
const LOOP_NOTHING : Double = 1.0e-12

///|
fn LoopLoudness::release(self : LoopLoudness) -> Unit {
  if self.waiting < 0 {
    self.waiting = self.wait
  }
}

///|
fn LoopLoudness::hold(self : LoopLoudness) -> Unit {
  self.waiting = -1
  self.most = self.usual_most
  self.loudest *= self.scale
  self.before *= self.scale
  self.scale = 1.0
}

///|
fn LoopLoudness::reset(self : LoopLoudness) -> Unit {
  self.left = self.shortest
  self.loudest = 0.0
  self.before = 0.0
  self.gain = 1.0
  self.hold()
}
