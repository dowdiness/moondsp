///|
/// How loud a sound is to a listener, by ITU-R BS.1770-4 and EBU Tech 3342. The first two are
/// `None` where there is too little sound to say.
priv struct Loudness {
  /// Over all of it but what is much quieter than the rest, in LUFS.
  integrated : Double?
  /// From its quiet to its loud passages, in LU.
  range : Double?
  /// The greatest amplitude of the wave that the samples stand for: it can lie between two.
  true_peak : Double
}

///|
/// All is measured over stretches that start 0.1 s after each other.
const HOP : Int32 = RATE / 10

///|
/// What is quieter than this, in LUFS, never counts.
const LOUDNESS_GATE : Double = -70.0

///|
fn Loudness::Loudness(stereo : ArrayView[Float]) -> Loudness {
  let hops = hop_powers(stereo)
  {
    integrated: integrated(hops),
    range: loudness_range(hops),
    true_peak: true_peak(stereo),
  }
}

///|
/// Of stretches of 0.4 s, what is at most 10 LU below their mean.
fn integrated(hops : Array[Double]) -> Double? {
  match gated(stretch_powers(hops, 4), below=10.0) {
    [] => None
    counted => Some(lufs(mean(counted)))
  }
}

///|
/// Of stretches of 3 s, without the quietest tenth and the loudest twentieth.
fn loudness_range(hops : Array[Double]) -> Double? {
  let passages = gated(stretch_powers(hops, 30), below=20.0)
  guard passages.length() >= 2 else { return None }
  passages.sort()
  let at = (share : Double) => {
    let last = (passages.length() - 1).to_double()
    lufs(passages[(last * share).round().to_int()])
  }
  Some(at(0.95) - at(0.1))
}

///|
fn lufs(power : Double) -> Double {
  -0.691 + 10.0 * @math.log10(power)
}

///|
fn mean(values : ArrayView[Double]) -> Double {
  values.iter().fold(init=0.0, (sum, x) => sum + x) /
  values.length().to_double()
}

///|
/// Those of `powers` above the gate, and not further than `below` LU under the mean of them.
fn gated(powers : Array[Double], below~ : Double) -> Array[Double] {
  let heard = powers.filter(power => lufs(power) > LOUDNESS_GATE)
  guard !heard.is_empty() else { return heard }
  let least = lufs(mean(heard)) - below
  heard.filter(power => lufs(power) > least)
}

///|
/// The mean power of each stretch of `length` hops. An unfinished one does not count.
fn stretch_powers(hops : Array[Double], length : Int32) -> Array[Double] {
  Array::makei((hops.length() - length + 1).max(0), start => {
    mean(hops[start:start + length])
  })
}

///|
/// The mean power of each whole hop, of both channels together, as the ear weighs it.
fn hop_powers(stereo : ArrayView[Float]) -> Array[Double] {
  let left = Weighting()
  let right = Weighting()
  Array::makei(stereo.length() / 2 / HOP, hop => {
    let mut squares = 0.0
    for frame in (hop * HOP)..<((hop + 1) * HOP) {
      let l = left.weigh(stereo[frame * 2].to_double())
      let r = right.weigh(stereo[frame * 2 + 1].to_double())
      squares += l * l + r * r
    }
    squares / HOP.to_double()
  })
}

///|
/// The weighting of BS.1770 for one channel: a shelf that lifts the high by 4 dB, as a head
/// does, and then a highpass. Its numbers are for 48 kHz, which is `RATE`.
priv struct Weighting {
  shelf : Biquad
  highpass : Biquad
}

///|
fn Weighting::Weighting() -> Weighting {
  {
    shelf: Biquad(
      (1.53512485958697, -2.69169618940638, 1.19839281085285),
      (-1.69065929318241, 0.73248077421585),
    ),
    highpass: Biquad((1.0, -2.0, 1.0), (-1.99004745483398, 0.99007225036621)),
  }
}

///|
fn Weighting::weigh(self : Weighting, sample : Double) -> Double {
  self.highpass.tick(self.shelf.tick(sample))
}

///|
priv struct Biquad {
  b : (Double, Double, Double)
  a : (Double, Double)
  mut first : Double
  mut second : Double
}

///|
fn Biquad::Biquad(b : (Double, Double, Double), a : (Double, Double)) -> Biquad {
  { b, a, first: 0.0, second: 0.0, }
}

///|
fn Biquad::tick(self : Biquad, x : Double) -> Double {
  let { b, a, .. } = self
  let y = b.0 * x + self.first
  self.first = b.1 * x - a.0 * y + self.second
  self.second = b.2 * x - a.1 * y
  y
}

///|
/// How many times as many points the wave is looked at as there are samples.
const POINTS : Int32 = 4

///|
/// How many samples on each side a point between two of them is made of.
const REACH : Int32 = 12

///|
/// For each point between two samples, what of each sample around it: a sinc under a Hann
/// window.
let between_samples : FixedArray[FixedArray[Double]] = FixedArray::makei(
  POINTS - 1,
  point => {
    let past = (point + 1).to_double() / POINTS.to_double()
    FixedArray::makei(2 * REACH, i => {
      let x = @math.PI * ((i - REACH + 1).to_double() - past)
      let window = 0.5 + 0.5 * @math.cos(x / REACH.to_double())
      @math.sin(x) / x * window
    })
  },
)

///|
/// The greatest amplitude at the samples and at the points between them. There is silence
/// before and after them.
fn true_peak(stereo : ArrayView[Float]) -> Double {
  let frames = stereo.length() / 2
  let mut peak = stereo
    .iter()
    .fold(init=0.0, (peak, sample) => peak.max(sample.to_double().abs()))
  for channel in 0..<2 {
    for weights in between_samples {
      // Between `frame - 1` and `frame`.
      for frame in 0..<=frames {
        let first = frame - REACH
        let mut sum = 0.0
        for i in (-first).max(0)..<(frames - first).min(2 * REACH) {
          sum += weights[i] * stereo[(first + i) * 2 + channel].to_double()
        }
        peak = peak.max(sum.abs())
      }
    }
  }
  peak
}
