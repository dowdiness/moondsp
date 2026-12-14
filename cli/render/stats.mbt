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
#derive(Eq, @debug.Debug)
pub(all) struct Stats {
  frames : Int32
  peak : Double
  rms : Double
  clipped : Int32
  leading_silence : Int32
  brightness : Double?
  onsets : Int32
}

///|
pub fn Stats::analyze(stereo : ArrayView[Float], onsets~ : Int32) -> Stats {
  let mut peak = 0.0
  let mut squares = 0.0
  let mut clipped = 0
  let mut first_sound : Int32? = None
  for i, sample in stereo {
    let x = sample.to_double()
    let level = x.abs()
    peak = peak.max(level)
    squares += x * x
    if level > 1.0 {
      clipped += 1
    }
    if first_sound is None && level > SILENCE {
      first_sound = Some(i / 2)
    }
  }
  let frames = stereo.length() / 2
  let rms = if frames == 0 {
    0.0
  } else {
    (squares / stereo.length().to_double()).sqrt()
  }
  {
    frames,
    peak,
    rms,
    clipped,
    leading_silence: first_sound.unwrap_or(frames),
    brightness: if peak > SILENCE {
      centroid(stereo)
    } else {
      None
    },
    onsets,
  }
}

///|
pub fn Stats::notes_per_second(self : Stats, sample_rate : Int32) -> Double {
  if self.frames == 0 {
    0.0
  } else {
    self.onsets.to_double() * sample_rate.to_double() / self.frames.to_double()
  }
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
fn centroid(stereo : ArrayView[Float]) -> Double? {
  let frames = stereo.length() / 2
  let re = FixedArray::make(WINDOW, 0.0)
  let im = FixedArray::make(WINDOW, 0.0)
  let mut weighted = 0.0
  let mut total = 0.0
  for start = 0; start < frames; start = start + WINDOW {
    let mut nonzero = false
    for i in 0..<WINDOW {
      let frame = start + i
      let sample = if frame < frames {
        (stereo[frame * 2].to_double() + stereo[frame * 2 + 1].to_double()) *
        0.5 *
        hann_window[i]
      } else {
        0.0
      }
      if sample != 0.0 {
        nonzero = true
      }
      re[i] = sample
      im[i] = 0.0
    }
    if !nonzero {
      continue
    }
    fft(re, im, fft_cos, fft_sin)
    for bin in 1..<=(WINDOW / 2) {
      let magnitude = (re[bin] * re[bin] + im[bin] * im[bin]).sqrt()
      weighted += magnitude * bin.to_double()
      total += magnitude
    }
  }
  if total > 0.0 {
    Some(weighted / total * RATE.to_double() / WINDOW.to_double())
  } else {
    None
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
