// #670. Probe the two outputs before any clock mapping or history tap.

///|
#derive(Debug)
priv enum DrySignal {
  Silence
  Impulse
  Sine(Double, Double)
  Mixture
}

///|
fn dry_signals() -> Array[DrySignal] {
  [
    Silence,
    Impulse,
    Sine(440, 0.1),
    Sine(440, 0.5),
    Sine(1760, 0.1),
    Sine(1760, 0.5),
    Mixture,
  ]
}

///|
fn dry_stimulus(rate : Int32, signal : DrySignal) -> FixedArray[Float] {
  let fs = rate.to_double()
  let input = FixedArray::make(rate, 0.0F)
  for i in 0..<rate {
    let t = 2.0 * @math.PI * i.to_double() / fs
    input[i] = Float::from_double(
      match signal {
        Silence => 0.0
        Impulse => if i == 0 { 1.0 } else { 0.0 }
        Sine(hz, gain) => gain * @math.sin(t * hz)
        Mixture => 0.25 * @math.sin(t * 440.0) + 0.125 * @math.sin(t * 1760.0)
      },
    )
  }
  input
}

///|
fn dry_probe(
  rate : Int32,
  signal : DrySignal,
) -> (FixedArray[Double], FixedArray[Double], Double, Double) raise {
  let fs = rate.to_double()
  let input = dry_stimulus(rate, signal)
  let meter = ControlMeter(rate, 0)
  let rms = FixedArray::make(1000, 0.0)
  let hz = FixedArray::make(1000, 0.0)
  // Alternative recurrence and read times. The previous input comes from
  // the stimulus, including both edges of the single-frame impulse.
  let feed = 1.0 / (0.008 * fs)
  let mut p = 0.0
  let mut d = 0.0
  let mut max_rms = 0.0
  let mut max_hz = 0.0
  let mut k = 0
  for i, x in input {
    let y = x.to_double()
    let diff = y - (if i == 0 { 0.0 } else { input[i - 1].to_double() })
    p = (1.0 - feed) * p + feed * (y * y)
    d = (1.0 - feed) * d + feed * (diff * diff)
    let ready = meter.observe(x)
    guard ready == ((i + 1) * 1000 / rate > k) else {
      fail("\{rate} \{repr(signal)} frame \{i}, tick \{k + 1}, ready \{ready}")
    }
    if ready {
      let expected = if p <= 1.0e-12 {
        0.0
      } else {
        let ratio = (d / (4.0 * p + 1.0e-18)).min(1.0).max(0.0)
        fs * @math.asin(ratio.sqrt()) / @math.PI
      }
      rms[k] = meter.rms()
      hz[k] = meter.brightness_hz()
      max_rms = max_rms.max((rms[k] - p.sqrt()).abs())
      max_hz = max_hz.max((hz[k] - expected).abs())
      guard rms[k].is_finite() &&
        hz[k].is_finite() &&
        max_rms < 1.0e-13 &&
        max_hz < 1.0e-8 else {
        fail(
          "\{rate} \{repr(signal)} frame \{i}: expected \{p.sqrt()}, \{expected} Hz, got \{rms[k]}, \{hz[k]} Hz, errors \{max_rms}, \{max_hz}",
        )
      }
      k += 1
    }
  }
  assert_eq(k, 1000)
  (rms, hz, max_rms, max_hz)
}

///|
test "dry meter separates RMS and brightness at 44.1 and 48 kHz" {
  for rate in [44100, 48000] {
    for signal in dry_signals() {
      let (rms, hz, _, _) = dry_probe(rate, signal)
      match signal {
        Silence => {
          assert_eq(rms[0], 0.0)
          assert_eq(hz[0], 0.0)
        }
        Impulse => {
          assert_true(hz[0] > 10000.0)
          assert_eq(hz[999], 0.0)
        }
        Sine(freq, gain) => {
          let mut total = 0.0
          let mut level = 0.0
          for k in 100..<1000 {
            total += hz[k]
            level += rms[k]
          }
          assert_true((total / 900.0 - freq).abs() < 1.0)
          assert_true((level / 900.0 - gain / 2.0.sqrt()).abs() < 0.0001)
        }
        Mixture => assert_true(hz[999] > 440.0 && hz[999] < 1760.0)
      }
    }
  }
}
