///|
fn gen_stereo() -> @cqc.Generator[Array[Double]] {
  let gen_sample = @cqc.frequency([
    (2, @cqc.pure(0.0)),
    (1, @cqc.elements([1.0 / 65536.0, -1.0 / 65536.0, 1.0, -1.0, 1.5, -2.0])),
    (4, @cqc.int_range(-1200, 1200).map(n => n.to_double() / 1000.0)),
  ])
  @cqc.int_range(0, 40).flat_map(frames => {
    gen_sample.array_with_size(frames * 2)
  })
}

///|
test "prop: stats are the peak, RMS, clipped samples and silent frames of the samples" {
  @qc.quick_check(
    @qc.forall(gen_stereo(), samples => {
      let stats = Stats::of(samples[:], onsets=0)
      let frames = samples.length() / 2
      let loud = (i : Int32) => {
        samples[i * 2].abs() > SILENCE || samples[i * 2 + 1].abs() > SILENCE
      }
      let mut silent = 0
      while silent < frames && !loud(silent) {
        silent += 1
      }
      let mean_square = samples.fold(init=0.0, (a, x) => a + x * x) /
        @cmp.maximum(1, samples.length()).to_double()
      stats.frames == frames &&
      stats.peak == samples.fold(init=0.0, (a, x) => a.max(x.abs())) &&
      (stats.rms - mean_square.sqrt()).abs() < 1.0e-12 &&
      stats.clipped == samples.filter(x => x.abs() > 1.0).length() &&
      stats.leading_silence == silent
    }),
    max_success=500,
  )
}

///|
test "prop: a level has a dBFS value exactly when it is audible, rising with the level" {
  @qc.quick_check(
    @qc.forall(@cqc.int_range(0, 2000000).zip(@cqc.int_range(1, 1000)), t => {
      let level = t.0.to_double() / 1000000.0
      let louder = level * (1.0 + t.1.to_double() / 100.0)
      match (dbfs(level), dbfs(louder)) {
        (None, _) => level <= SILENCE
        (Some(db), Some(louder_db)) =>
          level > SILENCE &&
          louder_db > db &&
          (@math.pow(10.0, db / 20.0) - level).abs() < 1.0e-9
        (Some(_), None) => false
      }
    }),
    max_success=500,
  )
}

///|
fn sine(hz : Double, frames : Int32, amplitude : Double) -> Array[Double] {
  let samples = []
  for i in 0..<frames {
    let x = amplitude *
      @math.sin(2.0 * @math.PI * hz * i.to_double() / RATE.to_double())
    samples.push(x)
    samples.push(x)
  }
  samples
}

///|
test "prop: a sine's brightness is its frequency, whatever its level" {
  let gen = @cqc.int_range(100, 12000).zip(
    @cqc.int_range(1, 4).zip(@cqc.int_range(1, 100)),
  )
  @qc.quick_check(
    @qc.forall(gen, t => {
      let (hz, (windows, percent)) = t
      let frames = windows * WINDOW
      let loud = Stats::of(sine(hz.to_double(), frames, 0.5)[:], onsets=0)
      let quiet = Stats::of(
        sine(hz.to_double(), frames, 0.5 * percent.to_double() / 100.0)[:],
        onsets=0,
      )
      match (loud.brightness, quiet.brightness) {
        (Some(a), Some(b)) =>
          (a / hz.to_double() - 1.0).abs() < 0.02 && (a - b).abs() < 1.0e-6 * a
        _ => false
      }
    }),
    max_success=200,
  )
}

///|
test "prop: silence has no brightness, and a higher sine is brighter" {
  let gen = @cqc.int_range(100, 6000).zip(@cqc.int_range(0, 3))
  @qc.quick_check(
    @qc.forall(gen, t => {
      let (hz, frames) = t
      let silent = Array::make(frames * 2 * WINDOW, 0.0)
      let low = Stats::of(sine(hz.to_double(), WINDOW, 0.5)[:], onsets=0)
      let high = Stats::of(sine(hz.to_double() * 1.5, WINDOW, 0.5)[:], onsets=0)
      Stats::of(silent[:], onsets=0).brightness is None &&
      (match (low.brightness, high.brightness) {
        (Some(l), Some(h)) => h > l
        _ => false
      })
    }),
    max_success=200,
  )
}

///|
test "prop: two tones' brightness is their frequencies weighted by their levels" {
  let gen = @cqc.int_range(200, 2000).zip(
    @cqc.int_range(3000, 10000).zip(@cqc.int_range(1, 9)),
  )
  @qc.quick_check(
    @qc.forall(gen, t => {
      let (low, (high, tenths)) = t
      let a = tenths.to_double() / 10.0
      let b = 1.0 - a
      let frames = 3 * WINDOW
      let x = sine(low.to_double(), frames, 0.5 * a)
      let y = sine(high.to_double(), frames, 0.5 * b)
      let mixed = x.mapi((i, v) => v + y[i])
      let expected = (a * low.to_double() + b * high.to_double()) / (a + b)
      match Stats::of(mixed[:], onsets=0).brightness {
        Some(hz) => (hz / expected - 1.0).abs() < 0.03
        None => false
      }
    }),
    max_success=200,
  )
}
