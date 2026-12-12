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

///|
/// A double from `bits`, often NaN, an infinity, a signed zero or a value
/// near a domain edge, otherwise from -2 to 2 in thousandths or huge. The
/// bits are mixed first: quickcheck draws mostly small numbers, which would
/// pick the first few cases.
fn edgy_double(bits : UInt32) -> Double {
  let bits = mix(bits, 16)
  match bits % 16 {
    0 => @double.not_a_number
    1 => @double.infinity
    2 => @double.neg_infinity
    3 => 0.0
    4 => -0.0
    5 => 1.0
    6 => -1.0e-300
    7 => 1.0e300
    8 => -1.0e300
    _ => ((bits / 16 % 4001).reinterpret_as_int() - 2000).to_double() / 1000.0
  }
}

///|
/// A stage or ramp length in ticks from `bits`: none, 1 to 8, up to 300 or
/// up to 5000, short enough for a line to stay between its ends.
fn short_length(bits : UInt32) -> Int32 {
  match bits % 4 {
    0 => 0
    1 => (bits / 4 % 8 + 1).reinterpret_as_int()
    2 => (bits / 4 % 300 + 1).reinterpret_as_int()
    _ => (bits / 4 % 5000 + 1).reinterpret_as_int()
  }
}

///|
/// A length from `bits` that is a quarter of the time from 2²⁴ to 2³⁰
/// ticks, where a line's first values can round past its start.
fn any_length(bits : UInt32) -> Int32 {
  if bits % 4 == 3 {
    (16777216U + bits / 4 % 1056964609U).reinterpret_as_int()
  } else {
    short_length(bits / 4)
  }
}

///|
/// A level in [0, 1] from `bits`, often an edge: 0, 1, 1 − 2⁻²⁴ or 2⁻²⁴.
fn unit_level(bits : UInt32) -> Double {
  match bits % 8 {
    0 => 0.0
    1 => 1.0
    2 => 1.0 - 5.9604644775390625e-8
    3 => 5.9604644775390625e-8
    _ => (bits / 8 % 1001).reinterpret_as_int().to_double() / 1000.0
  }
}
