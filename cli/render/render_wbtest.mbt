///|
fn gen_stereo() -> @cqc.Generator[Array[Double]] {
  let gen_sample = @cqc.frequency([
    (2, @cqc.pure(0.0)),
    (1, @cqc.elements([1.0 / 65536.0, -1.0 / 65536.0, 1.0, -1.0, 1.5, -2.0])),
    (
      4,
      @cqc.int_range(-1200, 1200, inclusive=false).map(n => {
        n.to_double() / 1000.0
      }),
    ),
  ])
  @cqc.int_range(0, 40, inclusive=false).flat_map(frames => {
    gen_sample.array_with_size(frames * 2)
  })
}

///|
test "prop: stats are the peak, RMS, clipped samples and silent frames of the samples" {
  @qc.quick_check(
    @qc.forall(gen_stereo(), samples => {
      let pcm = samples.map(Float::from_double)
      let samples = pcm.map(Float::to_double)
      let stats = Stats::analyze(pcm[:], onsets=0)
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
      stats.level.frames == frames &&
      stats.level.peak == samples.fold(init=0.0, (a, x) => a.max(x.abs())) &&
      (stats.level.rms - mean_square.sqrt()).abs() < 1.0e-12 &&
      stats.clipped == samples.filter(x => x.abs() > 1.0).length() &&
      stats.level.leading_silence == silent
    }),
    max_success=500,
  )
}

///|
test "prop: a level has a dBFS value exactly when it is audible, rising with the level" {
  @qc.quick_check(
    @qc.forall(
      @cqc.int_range(0, 2000000, inclusive=false).zip(
        @cqc.int_range(1, 1000, inclusive=false),
      ),
      t => {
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
      },
    ),
    max_success=500,
  )
}

///|
fn sine(hz : Double, frames : Int32, amplitude : Double) -> Array[Float] {
  let samples = []
  for i in 0..<frames {
    let x = amplitude *
      @math.sin(2.0 * @math.PI * hz * i.to_double() / RATE.to_double())
    samples.push(Float::from_double(x))
    samples.push(Float::from_double(x))
  }
  samples
}

///|
test "prop: a sine's brightness is its frequency, whatever its level" {
  let gen = @cqc.int_range(100, 12000, inclusive=false).zip(
    @cqc.int_range(1, 4, inclusive=false).zip(
      @cqc.int_range(1, 100, inclusive=false),
    ),
  )
  @qc.quick_check(
    @qc.forall(gen, t => {
      let (hz, (windows, percent)) = t
      let frames = windows * WINDOW
      let pcm = sine(hz.to_double(), frames, percent.to_double() / 100.0)
      let loud = Stats::analyze(pcm[:], onsets=0)
      let quiet = Stats::analyze(pcm.map(x => x * 0.125)[:], onsets=0)
      match (loud.brightness, quiet.brightness) {
        (Some(a), Some(b)) =>
          (a / hz.to_double() - 1.0).abs() < 0.02 && (a - b).abs() < 1.0e-6 * a
        _ => false
      }
    }),
    max_success=100,
  )
}

///|
test "prop: silence has no brightness, and a higher sine is brighter" {
  let gen = @cqc.int_range(100, 6000, inclusive=false).zip(
    @cqc.int_range(0, 3, inclusive=false),
  )
  @qc.quick_check(
    @qc.forall(gen, t => {
      let (hz, frames) = t
      let silent : Array[Float] = Array::make(frames * 2 * WINDOW, 0.0)
      let low = Stats::analyze(sine(hz.to_double(), WINDOW, 0.5)[:], onsets=0)
      let high = Stats::analyze(
        sine(hz.to_double() * 1.5, WINDOW, 0.5)[:],
        onsets=0,
      )
      Stats::analyze(silent[:], onsets=0).brightness is None &&
      (match (low.brightness, high.brightness) {
        (Some(l), Some(h)) => h > l
        _ => false
      })
    }),
    max_success=100,
  )
}

///|
test "prop: two tones' brightness is their frequencies weighted by their levels" {
  let gen = @cqc.int_range(200, 2000, inclusive=false).zip(
    @cqc.int_range(3000, 10000, inclusive=false).zip(
      @cqc.int_range(1, 9, inclusive=false),
    ),
  )
  @qc.quick_check(
    @qc.forall(gen, t => {
      let (low, (high, tenths)) = t
      let a = tenths.to_double() / 10.0
      let b = 1.0 - a
      let frames = 2 * WINDOW
      let x = sine(low.to_double(), frames, 0.5 * a)
      let y = sine(high.to_double(), frames, 0.5 * b)
      let mixed = x.mapi((i, v) => v + y[i])
      let expected = (a * low.to_double() + b * high.to_double()) / (a + b)
      match Stats::analyze(mixed[:], onsets=0).brightness {
        Some(hz) => (hz / expected - 1.0).abs() < 0.03
        None => false
      }
    }),
    max_success=100,
  )
}

///|
test "layer_notes_per_second covers only the sections where the layer plays" {
  let level = (seconds : Int32, onsets : Int32) => {
    let level : Level = {
      frames: seconds * RATE,
      peak: 0.5,
      rms: 0.1,
      leading_silence: 0,
      onsets,
    }
    level
  }
  let layer = (whole : Level, sections : Array[Level]) => {
    let layer : Layer = {
      definition: None,
      level: whole,
      brightness: None,
      room: None,
      delay: None,
      sections: sections[:],
      silent: [],
    }
    layer
  }
  // 12 notes in the 4 seconds where it plays, of 9.
  let sparse = layer(level(9, 12), [
    level(2, 0),
    level(2, 8),
    level(2, 0),
    level(2, 4),
  ])
  assert_eq(layer_notes_per_second(sparse), 3.0)
  assert_eq(
    layer_notes_per_second(layer(level(4, 0), [level(2, 0), level(2, 0)])),
    0.0,
  )
  assert_eq(layer_notes_per_second(layer(level(2, 8), [])), 4.0)
}

///|
test "prop: levels of stretches cut anywhere add up to the level of the whole" {
  @qc.quick_check(
    @qc.forall(gen_stereo().zip(@cqc.int_range(0, 40, inclusive=false)), t => {
      let (samples, cut) = t
      let pcm = samples.map(Float::from_double)
      let tally = (from : Int32, to : Int32) => {
        for i in from..<to; tally = no_sound {
          continue tally + Tally::sample(i / 2, pcm[i].to_double())
        } nobreak {
          tally
        }
      }
      let cut = (cut * 2).min(pcm.length())
      let joined = (tally(cut, pcm.length()) + tally(0, cut)).level(
        0,
        pcm.length() / 2,
        onsets=0,
      )
      let whole = Stats::analyze(pcm[:], onsets=0).level
      (joined.rms - whole.rms).abs() < 1.0e-12 &&
      joined == { ..whole, rms: joined.rms, }
    }),
    max_success=500,
  )
}

///|
test "player_with rejects a catalog with host-defined instruments as IncompatibleCatalog" {
  let store = sample_store(@bank.files())
  let custom = @sound.Catalog::standard().add_instrument("stone")
  let mut incompatible = false
  try {
    let _ = player_with(store, catalog=custom)
  } catch {
    IncompatibleCatalog => incompatible = true
    _ => ()
  }
  assert_true(incompatible)
}
