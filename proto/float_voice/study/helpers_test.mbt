// Shared by this package's tests. Tolerances are fixed before the
// candidates are compared; see docs/performance/float-study/voice.md.

///|
const RATE : Double = 48000.0

///|
fn rate48() -> @dsp.SampleRate {
  @dsp.SampleRate(RATE) catch {
    _ => panic()
  }
}

///|
/// `sin(2π·turns)` in `Double`: the reference for every sine.
fn exact_sine(turns : Double) -> Double {
  @math.sin(2.0 * @math.PI * (turns - @math.floor(turns)))
}

///|
/// One decimal place, for recorded measurements.
fn one_decimal(value : Double) -> String {
  let tenths = @math.round(value * 10.0)
  let sign = if tenths < 0.0 { "-" } else { "" }
  let tenths = tenths.abs().to_int()
  "\{sign}\{tenths / 10}.\{tenths % 10}"
}

///|
/// Root-mean-square of `error` over that of `reference`, in dB.
fn ratio_db(error : Double, reference : Double) -> Double {
  10.0 * @math.log10(error / reference)
}

///|
/// How far `played` Hz is from `asked` Hz, in cents.
fn cents(played : Double, asked : Double) -> Double {
  (1200.0 * @math.log2(played / asked)).abs()
}

///|
/// 1/3-octave frequencies from 20 Hz to 18 kHz, 261.63 Hz, and their
/// negatives.
fn audio_frequencies() -> Array[Double] {
  let up = []
  for k in 0..<30 {
    let hz = 20.0 * @math.pow(2.0, k.to_double() / 3.0)
    if hz <= 18000.0 {
      up.push(hz)
    }
  }
  up.push(18000.0)
  up.push(261.63)
  [..up, ..up.map(hz => -hz)]
}

///|
/// The frequency a phase plays over `ticks` samples: whole turns counted at
/// each wrap, plus the fractional change.
fn played_hz(
  ticks : Int32,
  phase : () -> Double,
  tick : () -> Unit,
  direction : Double,
) -> Double {
  let start = phase()
  let mut turns = 0.0
  let mut previous = start
  for _ in 0..<ticks {
    tick()
    let now = phase()
    if direction > 0.0 && now < previous {
      turns += 1.0
    } else if direction < 0.0 && now > previous {
      turns -= 1.0
    }
    previous = now
  }
  (turns + previous - start) * RATE / ticks.to_double()
}

///|
/// The waveform error of `count` sine samples against `sin` of the phase
/// each was read at, as root-mean-square error over the sine's, in dB: the
/// distortion of the waveform alone, apart from any phase drift.
fn distortion_db(count : Int32, sample : () -> (Double, Double)) -> Double {
  let mut error = 0.0
  let mut power = 0.0
  for _ in 0..<count {
    let (phase, out) = sample()
    let reference = exact_sine(phase)
    error += (out - reference) * (out - reference)
    power += reference * reference
  }
  ratio_db(error, power)
}

///|
/// The setting `make` refuses, or `None` when it accepts it.
fn refusal(
  make : () -> Unit raise @float_voice.InvalidSetting,
) -> @float_voice.InvalidSetting? {
  try make() catch {
    refused => Some(refused)
  } noraise {
    _ => None
  }
}

///|
/// The tests' sample rate as the candidates take it.
fn rate() -> @float_voice.SampleRate raise @float_voice.InvalidSetting {
  @float_voice.SampleRate(RATE)
}

///|
/// Bits for the `salt`-th independent choice drawn from `seed`, so one
/// generated number can describe a whole setting (a 32-bit integer hash).
fn mix(seed : UInt32, salt : UInt32) -> UInt32 {
  let mut x = seed ^ (salt * 0x9E3779B9U)
  x = (x ^ (x >> 16)) * 0x85EBCA6BU
  x = (x ^ (x >> 13)) * 0xC2B2AE35U
  x ^ (x >> 16)
}
