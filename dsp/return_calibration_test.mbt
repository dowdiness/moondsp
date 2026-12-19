///|
/// Two independent one-channel filters, combining their results at readout.
/// Supply the previous sample by index, including across host boundaries.
priv struct ChannelReference {
  feed : Double
  mut p : Double
  mut d : Double
}

///|
fn ChannelReference::ChannelReference(fs : Int32) -> ChannelReference {
  { feed: 1000.0 / (14.0 * fs.to_double()), p: 0, d: 0, }
}

///|
fn ChannelReference::add(
  s : ChannelReference,
  y : Float,
  prior : Float,
) -> Unit {
  let x = y.to_double()
  let diff = x - prior.to_double()
  s.p = (1.0 - s.feed) * s.p + s.feed * (x * x)
  s.d = (1.0 - s.feed) * s.d + s.feed * (diff * diff)
}

///|
fn reference_brightness(fs : Int32, p : Double, d : Double) -> Double {
  if p <= 1.0e-12 {
    0.0
  } else {
    fs.to_double() *
    @math.asin((d / (4.0 * p + 1.0e-18)).max(0.0).min(1.0).sqrt()) /
    @math.PI
  }
}

///|
priv struct ReturnReadings {
  rms : FixedArray[Double]
  hz : FixedArray[Double]
  mut rms_error : Double
  mut hz_error : Double
}

///|
fn stereo_probe(
  fs : Int32,
  left : FixedArray[Float],
  right : FixedArray[Float],
) -> ReturnReadings raise {
  let a = ChannelReference(fs)
  let b = ChannelReference(fs)
  let count = (left.length().to_int64() * 1000 / fs.to_int64()).to_int()
  let log : ReturnReadings = {
    rms: FixedArray::make(count, @double.not_a_number),
    hz: FixedArray::make(count, @double.not_a_number),
    rms_error: 0,
    hz_error: 0,
  }
  let m = StereoMeter(fs)
  let mut k = 0
  let mut last = -1
  let mut short = 0
  let mut long = 0
  let blocks = [31, 512, 79, 0, 1, 131]
  let mut start = 0
  for i = 0; start < left.length(); i = (i + 1) % blocks.length() {
    let end = (start + blocks[i]).min(left.length())
    for n in start..<end {
      a.add(left[n], if n == 0 { 0.0F } else { left[n - 1] })
      b.add(right[n], if n == 0 { 0.0F } else { right[n - 1] })
      if m.observe(left[n], right[n]) {
        let at = ((k + 1).to_int64() * fs.to_int64() - 1) / 1000
        assert_eq(n.to_int64(), at)
        if n - last == 44 {
          short += 1
        }
        if n - last == 45 {
          long += 1
        }
        last = n
        let p = (a.p + b.p) / 2.0
        let expected = p.sqrt()
        let colour = reference_brightness(fs, p, (a.d + b.d) / 2.0)
        log.rms[k] = m.rms()
        log.hz[k] = m.brightness_hz()
        log.rms_error = log.rms_error.max((expected - log.rms[k]).abs())
        log.hz_error = log.hz_error.max((colour - log.hz[k]).abs())
        guard log.rms[k].is_finite() &&
          log.hz[k].is_finite() &&
          log.rms_error < 1.0e-13 &&
          log.hz_error < 1.0e-8 else {
          fail(
            "\{fs} frame \{n} wanted \{expected}, \{colour} Hz, got \{log.rms[k]}, \{log.hz[k]} Hz, errors \{log.rms_error}, \{log.hz_error}",
          )
        }
        k += 1
      }
    }
    start = end
  }
  assert_eq(k, count)
  if fs == 44100 && k == 1000 {
    assert_eq((short, long), (900, 100))
  }
  log
}

///|
test "stereo return sees opposite polarity, tones, mixtures and independent noise" {
  for fs in [44100, 48000] {
    for signal in dry_signals() {
      let x = dry_stimulus(fs, signal)
      let same = stereo_probe(fs, x, x)
      let opposite = stereo_probe(fs, x, x.map(y => -y))
      assert_eq(same.rms, opposite.rms)
      assert_eq(same.hz, opposite.hz)
      match signal {
        Silence => assert_eq((same.rms[0], same.hz[999]), (0.0, 0.0))
        Impulse => {
          assert_true(same.hz[0] > 10000)
          assert_eq(same.hz[999], 0)
        }
        Sine(hz, gain) => {
          let mut sum = 0.0
          let mut level = 0.0
          for k in 200..<1000 {
            sum += same.hz[k]
            level += same.rms[k]
          }
          assert_true((sum / 800.0 - hz).abs() < 1.0)
          assert_true((level / 800.0 - gain / 2.0.sqrt()).abs() < 0.0001)
        }
        Mixture => assert_true(same.hz[999] > 440 && same.hz[999] < 1760)
      }
    }
    let noise = @dsp.Noise(670)
    let l = FixedArray::makei(fs, _ => noise.tick())
    let r = FixedArray::makei(fs, _ => noise.tick() * 0.125F)
    let wide = stereo_probe(fs, l, r)
    assert_true(wide.rms[999] > 0.1 && wide.hz[999] > 5000)
    let dark = stereo_probe(
      fs,
      l.map(x => 1.0e-7F * x),
      r.map(x => 1.0e-7F * x),
    )
    assert_true(dark.rms[999] > 0)
    assert_eq(dark.hz[999], 0)
  }
}

///|
test "right-only attacks, sustained sound and ringing decay at 1 kHz" {
  for fs in [44100, 48000] {
    let silence = FixedArray::make(fs, 0.0F)
    let x = FixedArray::make(fs, 0.0F)
    x[0] = 1
    x[fs / 4] = -1
    let single = stereo_probe(fs, silence, x)
    let both = stereo_probe(fs, x, x)
    assert_true((single.rms[0] * 2.0.sqrt() - both.rms[0]).abs() < 1.0e-14)
    let onset = AttackDetector(relative_rise())
    for k, rms in single.rms {
      assert_eq(onset.read(rms), k == 0 || k == 250)
    }
    assert_eq(onset.interval_ms, 250)
    let tone = dry_stimulus(fs, Sine(440, 0.5))
    let tail = tone.mapi((n, y) => {
      y * Float::from_double(@math.exp(-3.0 * n.to_double() / fs.to_double()))
    })
    for input in [tone, tail] {
      onset.reset()
      let t = stereo_probe(fs, silence, input)
      for k, rms in t.rms {
        assert_eq(onset.read(rms), k == 0)
      }
      assert_true(t.rms[999] > 0.001)
    }
  }
}

///|
test "a room cancels anti-phase input before its wet output reaches the meter" {
  let x = dry_stimulus(48000, Sine(440, 0.5))
  let l = FixedArray::make(48000, 0.0F)
  let r = FixedArray::make(48000, 0.0F)
  let output = @dsp.MutStereoView(left=l.mut_view(), right=r.mut_view())
  let room = @dsp.StereoReverb(@dsp.SampleRate(48000))
  for right in [x.map(y => -y), x] {
    let input = @dsp.StereoView(left=x[:], right=right[:])
    room.process(input~, output~)
    let wet = stereo_probe(48000, l, r)
    assert_eq(wet.rms[500] > 0, right[1] == x[1])
    room.reset()
  }
}

///|
test "return meter retains fractional reads and end impulses past the Int32 product limit" {
  for (fs, seconds) in [(48000, 45), (44100, 50)] {
    let n = seconds * fs
    let l = FixedArray::make(n + 1, 0.0F)
    let r = FixedArray::make(n + 1, 0.0F)
    r[n - 1] = 1.0
    l[n] = 0.5
    let t = stereo_probe(fs, l, r)
    assert_eq(t.rms.length(), seconds * 1000)
    assert_eq(t.rms[t.rms.length() - 2], 0)
    assert_true(t.rms[t.rms.length() - 1] > 0.02)
  }
}

///|
test "reset clears both channel samples, powers and a partial control window" {
  for fs in [44100, 48000] {
    let m = StereoMeter(fs)
    let fresh = StereoMeter(fs)
    for _ in 0..<73 {
      ignore(m.observe(-0.5, 0.75))
    }
    m.reset()
    let noise = @dsp.Noise(64)
    for _ in 0..<1000 {
      let l = noise.tick()
      let r = noise.tick()
      assert_eq(m.observe(l, r), fresh.observe(l, r))
      assert_eq(m.power, fresh.power)
      assert_eq(m.difference, fresh.difference)
      assert_eq(m.remainder, fresh.remainder)
    }
  }
}
