///|
const SILENCE : Double = 1.0 / 32768.0

///|
const WINDOW : Int32 = 2048

///|
let hann_window : FixedArray[Double] = FixedArray::makei(WINDOW, i => {
  0.5 - 0.5 * @math.cos(2.0 * @math.PI * i.to_double() / WINDOW.to_double())
})

///|
let fft_cos : FixedArray[Double] = FixedArray::makei(WINDOW / 2, k => {
  @math.cos(-2.0 * @math.PI * k.to_double() / WINDOW.to_double())
})

///|
let fft_sin : FixedArray[Double] = FixedArray::makei(WINDOW / 2, k => {
  @math.sin(-2.0 * @math.PI * k.to_double() / WINDOW.to_double())
})

///|
/// What a stretch of a signal measures.
#derive(Eq, @debug.Debug)
pub(all) struct Level {
  frames : Int32
  peak : Double
  rms : Double
  leading_silence : Int32
  onsets : Int32
}

///|
/// What a stretch of the mix measures.
#derive(Eq, @debug.Debug)
pub(all) struct Stats {
  level : Level
  clipped : Int32
  brightness : Double?
}

///|
/// Samples added up. `+` joins stretches.
#valtype
priv struct Tally {
  peak : Double
  squares : Double
  /// The first audible frame, `@int.MAX_VALUE` when there is none.
  first : Int32
}

///|
let no_sound : Tally = { peak: 0.0, squares: 0.0, first: @int.MAX_VALUE, }

///|
impl Add for Tally with fn add(self, other) {
  {
    peak: self.peak.max(other.peak),
    squares: self.squares + other.squares,
    first: self.first.min(other.first),
  }
}

///|
/// The same sound, `frames` later.
fn Tally::later(self : Tally, frames : Int32) -> Tally {
  if self.first == @int.MAX_VALUE {
    self
  } else {
    { ..self, first: self.first + frames, }
  }
}

///|
/// One channel's sample at `frame`.
fn Tally::sample(frame : Int32, value : Double) -> Tally {
  let peak = value.abs()
  {
    peak,
    squares: value * value,
    first: if peak > SILENCE {
      frame
    } else {
      @int.MAX_VALUE
    },
  }
}

///|
/// The level from frame `start` to `end`, which this adds up.
fn Tally::level(
  self : Tally,
  start : Int32,
  end : Int32,
  onsets~ : Int32,
) -> Level {
  let frames = end - start
  {
    frames,
    peak: self.peak,
    rms: if frames == 0 {
      0.0
    } else {
      (self.squares / (frames * 2).to_double()).sqrt()
    },
    leading_silence: self.first.min(end) - start,
    onsets,
  }
}

///|
fn Level::is_audible(self : Level) -> Bool {
  self.peak > SILENCE
}

///|
/// `cuts` are frames where the spectrum starts anew, so that what follows one measures the
/// same wherever it is.
pub fn Stats::analyze(
  stereo : ArrayView[Float],
  onsets~ : Int32,
  cuts~ : FixedArray[Int32] = [],
) -> Stats {
  let mut tally = no_sound
  let mut clipped = 0
  for i, sample in stereo {
    let x = sample.to_double()
    tally += Tally::sample(i / 2, x)
    if x.abs() > 1.0 {
      clipped += 1
    }
  }
  let level = tally.level(0, stereo.length() / 2, onsets~)
  {
    level,
    clipped,
    brightness: if level.is_audible() {
      centroid(stereo, cuts)
    } else {
      None
    },
  }
}

///|
fn notes_per_second(
  onsets : Int32,
  frames : Int32,
  sample_rate : Int32,
) -> Double {
  if frames == 0 {
    0.0
  } else {
    onsets.to_double() * sample_rate.to_double() / frames.to_double()
  }
}

///|
pub fn Level::notes_per_second(self : Level, sample_rate : Int32) -> Double {
  notes_per_second(self.onsets, self.frames, sample_rate)
}

///|
pub fn dbfs(level : Double) -> Double? {
  if level > SILENCE {
    Some(20.0 * @math.log10(level))
  } else {
    None
  }
}

///|
/// The spectral centroid, added up. `+` joins stretches.
#valtype
priv struct Centroid {
  weighted : Double
  total : Double
}

///|
let no_centroid : Centroid = { weighted: 0.0, total: 0.0, }

///|
impl Add for Centroid with fn add(self, other) {
  { weighted: self.weighted + other.weighted, total: self.total + other.total, }
}

///|
fn Centroid::hz(self : Centroid) -> Double? {
  if self.total > 0.0 {
    Some(self.weighted / self.total * RATE.to_double() / WINDOW.to_double())
  } else {
    None
  }
}

///|
/// The spectrum of a mono signal, over windows of `WINDOW` frames.
priv struct Spectrum {
  re : FixedArray[Double]
  im : FixedArray[Double]
  mut sounding : Bool
}

///|
fn Spectrum::Spectrum() -> Spectrum {
  {
    re: FixedArray::make(WINDOW, 0.0),
    im: FixedArray::make(WINDOW, 0.0),
    sounding: false,
  }
}

///|
/// Set the frame at `phase` in the current window. An unset frame is silent.
fn Spectrum::set(
  self : Spectrum,
  phase : Int32,
  left : Double,
  right : Double,
) -> Unit {
  let sample = (left + right) * 0.5 * hann_window[phase]
  self.re[phase] = sample
  self.sounding = self.sounding || sample != 0.0
}

///|
fn Spectrum::end_window(self : Spectrum) -> Centroid {
  guard self.sounding else { return no_centroid }
  let { re, im, .. } = self
  fft(re, im, fft_cos, fft_sin)
  let centroid = for bin in 1..<=(WINDOW / 2); sum = no_centroid {
    let magnitude = (re[bin] * re[bin] + im[bin] * im[bin]).sqrt()
    continue sum + { weighted: magnitude * bin.to_double(), total: magnitude, }
  } nobreak {
    sum
  }
  re.fill(0.0)
  im.fill(0.0)
  self.sounding = false
  centroid
}

///|
fn centroid(stereo : ArrayView[Float], cuts : FixedArray[Int32]) -> Double? {
  let frames = stereo.length() / 2
  let spectrum = Spectrum()
  for start = 0, sum = no_centroid; start < frames; {
    let end = cuts
      .iter()
      .filter(cut => cut > start)
      .fold(init=(start + WINDOW).min(frames), @cmp.minimum)
    for frame in start..<end {
      spectrum.set(
        frame - start,
        stereo[frame * 2].to_double(),
        stereo[frame * 2 + 1].to_double(),
      )
    }
    continue end, sum + spectrum.end_window()
  } nobreak {
    sum.hz()
  }
}

///|
fn fft(
  re : FixedArray[Double],
  im : FixedArray[Double],
  cos : FixedArray[Double],
  sin : FixedArray[Double],
) -> Unit {
  let n = re.length()
  let mut j = 0
  for i in 1..<n {
    let mut bit = n >> 1
    while (j & bit) != 0 {
      j = j ^ bit
      bit = bit >> 1
    }
    j = j | bit
    if i < j {
      let (r, m) = (re[i], im[i])
      re[i] = re[j]
      im[i] = im[j]
      re[j] = r
      im[j] = m
    }
  }
  for size = 2; size <= n; size = size * 2 {
    let stride = n / size
    for start = 0; start < n; start = start + size {
      for k in 0..<(size / 2) {
        let (c, s) = (cos[k * stride], sin[k * stride])
        let a = start + k
        let b = a + size / 2
        let tr = re[b] * c - im[b] * s
        let ti = re[b] * s + im[b] * c
        re[b] = re[a] - tr
        im[b] = im[a] - ti
        re[a] = re[a] + tr
        im[a] = im[a] + ti
      }
    }
  }
}
