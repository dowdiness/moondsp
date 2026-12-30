///|
/// Play `signal + level * self.ago(seconds)` in slices of `slice` samples. As in a
/// graph, a slice is taken in runs, and all of a run is read before it is written.
priv struct SelfEcho {
  ago : @dsp.Ago
  level : Float
  block : Int32
}

///|
fn SelfEcho::SelfEcho(
  hz~ : Double,
  longest_s~ : Double,
  level~ : Float,
  block~ : Int32 = 128,
  turns~ : @dsp.AgoLoop = CanGrow,
) -> SelfEcho raise {
  {
    ago: @dsp.Ago(
      longest_s~,
      turns~,
      block_size=block,
      sample_rate=SampleRate(hz),
    ),
    level,
    block,
  }
}

///|
fn SelfEcho::play(
  self : SelfEcho,
  frames : Int32,
  signal : (Int32) -> Float,
  seconds : (Int32) -> Float,
  slices~ : Array[Int32] = [self.block],
) -> Array[Float] {
  let heard = []
  let time = @dsp.AudioBuffer::filled(self.block)
  let past = @dsp.AudioBuffer::filled(self.block)
  let sum = @dsp.AudioBuffer::filled(self.block)
  let mut at = 0
  let mut turn = 0
  while at < frames {
    let n = slices[turn % slices.length()].min(frames - at)
    turn += 1
    for i in 0..<n {
      time.set(i, seconds(at + i))
    }
    self.ago.set_times(time, 0, n)
    let mut from = 0
    while from < n {
      let until = from + self.ago.reach(from, n)
      self.ago.read(past, from, until)
      for i in from..<until {
        sum.set(i, signal(at + i) + self.level * past.get(i))
      }
      self.ago.write(sum, from, until)
      from = until
    }
    for i in 0..<n {
      heard.push(sum.get(i))
    }
    at += n
  }
  heard
}

///|
fn click(at : Int32) -> Float {
  if at == 0 {
    1.0
  } else {
    0.0
  }
}

///|
/// The samples that are not 0.
fn sounding(heard : Array[Float]) -> Array[(Int32, Float)] {
  [
    for i, sample in heard if sample != 0.0 => (i, sample)
  ]
}

///|
/// What a sound gives that reads another one `seconds` ago.
fn read_past(
  hz~ : Double,
  longest_s~ : Double,
  frames~ : Int32,
  signal : (Int32) -> Float,
  seconds : (Int32) -> Float,
) -> Array[Float] raise {
  let block = 128
  let ago = @dsp.Ago(
    longest_s~,
    turns=NoLoop,
    block_size=block,
    sample_rate=SampleRate(hz),
  )
  let input = @dsp.AudioBuffer::filled(block)
  let time = @dsp.AudioBuffer::filled(block)
  let output = @dsp.AudioBuffer::filled(block)
  let heard = []
  for start = 0; start < frames; start = start + block {
    let n = block.min(frames - start)
    for i in 0..<n {
      input.set(i, signal(start + i))
      time.set(i, seconds(start + i))
    }
    ago.write(input, 0, n)
    ago.set_times(time, 0, n)
    ago.read(output, 0, n)
    for i in 0..<n {
      heard.push(output.get(i))
    }
  }
  heard
}

///|
test "an echo comes back at exact samples" {
  let echo = SelfEcho(hz=1000.0, longest_s=0.01, level=0.5)
  debug_inspect(
    sounding(echo.play(35, click, _ => 0.01)),
    content="[(0, 1), (10, 0.5), (20, 0.25), (30, 0.125)]",
  )
}

///|
test "every hundredth of a second that is a whole sample is that sample" {
  for hz in [48000.0, 44100.0] {
    for hundredth in 1..<=200 {
      let seconds = Float::from_double(hundredth.to_double() / 100.0)
      let samples = hundredth * hz.to_int() / 100
      let ago = @dsp.Ago(
        longest_s=2.0,
        turns=NoLoop,
        block_size=4,
        sample_rate=SampleRate(hz),
      )
      ago.set_times(@dsp.AudioBuffer::filled(4, init=seconds), 0, 1)
      assert_eq(ago.samples(), samples.to_double())
    }
  }
}

///|
test "a time between samples is read between them" {
  // A time that a `Float` holds exactly: 10.5 samples.
  let echo = SelfEcho(hz=1024.0, longest_s=0.02, level=0.5)
  debug_inspect(
    sounding(echo.play(15, click, _ => 0.01025390625)),
    content="[(0, 1), (10, 0.25), (11, 0.25)]",
  )
}

///|
test "the shortest time of a loop is one sample, and time 0 is the input elsewhere" {
  for seconds in ([0.0, -1.0, 0.0003, @float.not_a_number] : Array[Float]) {
    let echo = SelfEcho(hz=1000.0, longest_s=0.01, level=0.5)
    debug_inspect(
      sounding(echo.play(4, click, _ => seconds)),
      content="[(0, 1), (1, 0.5), (2, 0.25), (3, 0.125)]",
    )
  }
  let ramp = (at : Int32) => Float::from_int(at + 1)
  let heard = read_past(hz=1000.0, longest_s=0.01, frames=300, ramp, _ => 0.0)
  assert_eq(heard, Array::makei(300, ramp))
}

///|
test "the longest time reads what is that old, with whole blocks" {
  let ramp = (at : Int32) => Float::from_int(at + 1)
  let heard = read_past(hz=1000.0, longest_s=1.0, frames=4096, ramp, _ => 1.0)
  assert_eq(
    heard,
    Array::makei(4096, at => if at < 1000 { 0.0 } else { ramp(at - 1000) }),
  )
  // A longer one is the longest.
  let longer = read_past(hz=1000.0, longest_s=1.0, frames=4096, ramp, _ => 3.0)
  assert_eq(longer, heard)
}

///|
test "slices do not change what is heard" {
  let noise = @dsp.Noise(7)
  let input = Array::makei(3000, _ => noise.tick())
  let times : Array[(Int32) -> Float] = [
    _ => 0.01,
    _ => 0.0105,
    _ => 0.0003,
    // moves
    at => Float::from_double(0.02 + 0.01 * @math.sin(at.to_double() / 200.0)),
    // jumps to and fro, also while it still fades
    at => if at / 137 % 2 == 0 { 0.03 } else { 0.002 },
    at => if at / 7 % 2 == 0 { 0.03 } else { 0.002 },
  ]
  for seconds in times {
    let play = (slices : Array[Int32]) => {
      SelfEcho(hz=8000.0, longest_s=0.05, level=0.7).play(
        3000,
        at => input[at],
        seconds,
        slices~,
      )
    }
    let one_by_one = play([1])
    for slices in [[3], [7], [10], [11], [128], [128, 1, 5, 64]] {
      assert_eq(play(slices), one_by_one)
    }
  }
}

///|
test "a time that moves is followed, and one that jumps fades in 10 ms" {
  // Each sample says when it was.
  let clock = (at : Int32) => Float::from_int(at)
  let slow = read_past(hz=1000.0, longest_s=1.0, frames=600, clock, at => {
    if at < 300 {
      0.1
    } else {
      Float::from_double(0.1 + 0.0001 * (at - 300).to_double())
    }
  })
  assert_eq(slow[299], 199.0)
  // 200 samples later the time is 0.12 s.
  assert_true((slow[500] - 380.0).abs() < 0.001)
  // At 1 kHz the fade has 10 samples. It starts with the old place.
  let jump = read_past(hz=1000.0, longest_s=1.0, frames=600, clock, at => {
    if at < 400 {
      0.1
    } else {
      0.3
    }
  })
  assert_eq(jump[400], 300.0)
  assert_eq(jump[405], (305.0 + 105.0) / 2.0)
  assert_eq(jump[410], 110.0)
  // A second jump, 3 samples after the first, waits for the end of the fade.
  let two = read_past(hz=1000.0, longest_s=1.0, frames=600, clock, at => {
    if at < 400 {
      0.1
    } else if at < 403 {
      0.3
    } else {
      0.2
    }
  })
  assert_eq(two[:410].to_owned(), jump[:410].to_owned())
  assert_eq(two[410], 110.0)
  assert_eq(two[415], (115.0 + 215.0) / 2.0)
  assert_eq(two[420], 220.0)
}

///|
/// Peak over RMS.
fn crest(heard : ArrayView[Float]) -> Double {
  let mut peak = 0.0
  let mut sum = 0.0
  for sample in heard {
    let sample = sample.to_double()
    peak = peak.max(sample.abs())
    sum += sample * sample
  }
  peak / (sum / heard.length().to_double()).sqrt()
}

///|
test "a loop that grows stays at one level and keeps its shape" {
  // 4 kHz, so that 50 seconds are quick to compute.
  let hz = 4000.0
  let struck = (at : Int32) => {
    let seconds = at.to_double() / hz
    if seconds < 0.15 {
      Float::from_double(
        0.9 * @math.exp(-40.0 * seconds) * @math.sin(2764.6 * seconds),
      )
    } else {
      0.0
    }
  }
  let period = (at : Int32) => {
    if at < 10 {
      Float::from_double(0.6 * @math.sin(at.to_double() * 0.62831853))
    } else {
      0.0
    }
  }
  let cases : Array[((Int32) -> Float, Float)] = [
    (struck, 0.3),
    (period, 0.0025),
  ]
  for each in cases {
    let (signal, seconds) = each
    let heard = SelfEcho(hz~, longest_s=0.3, level=1.2).play(200000, signal, _ =>
      seconds)
    // What is remembered is at most 2, and 1.2 times that is heard.
    assert_true(heard.all(sample => sample.abs() <= 2.401))
    let early = crest(heard[24000:28000])
    let late = crest(heard[192000:196000])
    assert_true((late / early - 1.0).abs() < 0.002)
    assert_true(heard[192000:196000].any(sample => sample.abs() > 2.0))
  }
}

///|
test "a sample that is not finite does not silence a loop" {
  let echo = SelfEcho(hz=1000.0, longest_s=0.01, level=1.0)
  let heard = echo.play(
    64,
    at => {
      match at {
        0 => 1.0
        3 => @float.infinity
        4 => @float.not_a_number
        _ => 0.0
      }
    },
    _ => 0.01,
  )
  assert_eq(heard[50], 1.0)
  assert_eq(heard[53], 0.0)
  assert_eq(heard[54], 0.0)
}

///|
test "a line is silent once nothing audible is in it" {
  let echo = SelfEcho(hz=1000.0, longest_s=0.5, level=0.0)
  assert_true(echo.ago.is_silent())
  ignore(echo.play(1, click, _ => 0.5))
  assert_false(echo.ago.is_silent())
  ignore(echo.play(498, _ => 0.0, _ => 0.5))
  assert_false(echo.ago.is_silent())
  // The line is as long as the time, a block and one sample.
  ignore(echo.play(131, _ => 0.0, _ => 0.5))
  assert_true(echo.ago.is_silent())
}

///|
test "a reset forgets the past, the place and the level" {
  let echo = SelfEcho(hz=1000.0, longest_s=0.5, level=1.5)
  let fresh = echo.play(900, click, at => if at < 300 { 0.1 } else { 0.2 })
  echo.ago.reset()
  assert_true(echo.ago.is_silent())
  let again = echo.play(900, click, at => if at < 300 { 0.1 } else { 0.2 })
  assert_eq(again, fresh)
}

///|
test "a loop that gets weaker is not turned down, however loud it is" {
  let hz = 1000.0
  let loud = (at : Int32) => {
    Float::from_double(
      if at < 600 {
        3.0 * @math.sin(at.to_double() * 0.7)
      } else {
        0.0
      },
    )
  }
  let echo = SelfEcho(hz~, longest_s=0.3, level=0.5, turns=Weaker)
  let heard = echo.play(3000, loud, _ => 0.3)
  // The same, calculated from what was heard.
  for at, sample in heard {
    let past : Float = if at < 300 { 0.0 } else { heard[at - 300] }
    assert_eq(sample, loud(at) + 0.5 * past)
  }
  // As loud as this, a loop that can grow is.
  let other = SelfEcho(hz~, longest_s=0.3, level=0.5)
  assert_true(other.play(3000, loud, _ => 0.3) != heard)
}

///|
/// An echo that was played a note in every second, from `release_at` in the fifth on,
/// and is released there.
fn ring_out(
  level : Float,
  seconds : Float,
  release~ : Bool,
  turns~ : @dsp.AgoLoop,
  note_at~ : Int32 = 0,
  release_at~ : Int32 = 600,
  lasts~ : Int32 = 20,
) -> Array[Float] raise {
  let hz = 1000
  let echo = SelfEcho(
    hz=hz.to_double(),
    longest_s=seconds.to_double(),
    level~,
    turns~,
  )
  let note = (at : Int32) => {
    let at = at % hz - note_at
    if at >= 0 && at < 40 {
      Float::from_double(0.2 * @math.sin(at.to_double() * 0.5))
    } else {
      0.0
    }
  }
  ignore(echo.play(4 * hz + release_at, note, _ => seconds))
  if release {
    echo.ago.release()
  }
  echo.play(lasts * hz, _ => 0.0, _ => seconds)
}

///|
/// The loudest sample of second `second` in decibels.
fn decibels(heard : Array[Float], second : Int32) -> Double {
  let loudest = heard[second * 1000:(second + 1) * 1000]
    .iter()
    .fold(init=0.0, (most, sample) => most.max(sample.to_double().abs()))
  20.0 * @math.log10(loudest.max(1.0e-12))
}

///|
test "a released loop fades out evenly" {
  // One that can grow stays at one level until then, and falls by at least 10 dB a second, however short a turn is.
  for
    each in (
      [(1.2, 0.3), (1.2, 0.005), (1.0, 0.3), (0.98, 0.5), (1.2, 1.9)] :
      Array[(Float, Float)]) {
    let (level, seconds) = each
    let held = ring_out(level, seconds, release=false, turns=CanGrow)
    assert_true(decibels(held, 19) > -25.0)
    let heard = ring_out(level, seconds, release=true, turns=CanGrow)
    assert_true(decibels(heard, 0) > -20.0)
    assert_true(decibels(heard, 16) < -100.0)
    for second in 4..<10 {
      let fall = decibels(heard, second) - decibels(heard, second + 4)
      assert_true(fall > 35.0 && fall < 48.0)
    }
  }
  // One that gets weaker by itself falls by at least 1 dB a second.
  for
    each in ([(0.99, 0.3), (0.999, 0.01), (0.97, 0.4)] : Array[(Float, Float)]) {
    let (level, seconds) = each
    let heard = ring_out(level, seconds, release=true, turns=Weaker, lasts=60)
    for second in [5, 20, 45] {
      let fall = decibels(heard, second) - decibels(heard, second + 10)
      assert_true(fall > 9.0 && fall < 11.0)
    }
  }
}

///|
test "a loop that falls fast enough by itself is left alone" {
  // The last note stands early in a window of the loop, and right at its end.
  for each in [(0, 600), (900, 950)] {
    let (note_at, release_at) = each
    for
      each in (
        [(0.6, 0.3, CanGrow), (0.6, 0.3, Weaker), (0.9, 0.5, Weaker)] :
        Array[(Float, Float, @dsp.AgoLoop)]) {
      let (level, seconds, turns) = each
      let play = (release : Bool) => {
        ring_out(level, seconds, release~, turns~, note_at~, release_at~)
      }
      assert_eq(play(true), play(false))
    }
  }
}

///|
test "what sounds on after a short gate keeps its echoes" {
  let play = (release : Bool) => {
    let echo = SelfEcho(hz=1000.0, longest_s=0.3, level=0.6)
    let note = (at : Int32) => {
      Float::from_double(
        @math.exp(-at.to_double() / 100.0) * @math.sin(at.to_double() * 0.5),
      )
    }
    let start = echo.play(5, note, _ => 0.3)
    if release {
      echo.ago.release()
    }
    start + echo.play(3000, at => note(at + 5), _ => 0.3)
  }
  assert_eq(play(true), play(false))
}

///|
test "what is played again after its release goes on" {
  let echo = SelfEcho(hz=1000.0, longest_s=0.3, level=1.0)
  ignore(echo.play(1000, click, _ => 0.3))
  echo.ago.release()
  ignore(echo.play(500, _ => 0.0, _ => 0.3))
  echo.ago.hold()
  let heard = echo.play(60000, _ => 0.0, _ => 0.3)
  assert_true(heard[59000:].any(sample => sample == 1.0))
}
