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
) -> SelfEcho raise {
  {
    ago: @dsp.Ago(
      longest_s~,
      loops=true,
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
    self.ago.aim(time, 0, n)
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
    loops=false,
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
    ago.aim(time, 0, n)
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
        loops=false,
        block_size=4,
        sample_rate=SampleRate(hz),
      )
      ago.aim(@dsp.AudioBuffer::filled(4, init=seconds), 0, 1)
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
/// How long, in seconds, an echo is audible that was played a note in every second,
/// `note_at` in it, and is released `release_at` in the fifth.
fn rings_for(
  level : Float,
  seconds : Float,
  release~ : Bool,
  note_at~ : Int32 = 0,
  release_at~ : Int32 = 600,
) -> Double raise {
  let hz = 1000
  let echo = SelfEcho(hz=hz.to_double(), longest_s=seconds.to_double(), level~)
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
  let heard = echo.play(90 * hz, _ => 0.0, _ => seconds)
  let last = for i = heard.length() - 1; i > 0; i = i - 1 {
    if heard[i].abs() > 0.00001 {
      break i
    }
  } nobreak {
    0
  }
  last.to_double() / hz.to_double()
}

///|
test "a released loop ends, and one that ends by itself is left alone" {
  // These would go on for ever, or for minutes.
  for
    each in (
      [(1.2, 0.3), (1.2, 0.005), (1.0, 0.3), (0.98, 0.5)] :
      Array[(Float, Float)]) {
    let (level, seconds) = each
    assert_true(rings_for(level, seconds, release=false) > 40.0)
    assert_true(rings_for(level, seconds, release=true) < 10.0)
  }
  // The last note stands early in a window of the loop, and right at its end.
  for each in [(0, 600), (900, 950)] {
    let (note_at, release_at) = each
    for each in ([(0.6, 0.3), (0.9, 0.5)] : Array[(Float, Float)]) {
      let (level, seconds) = each
      assert_eq(
        rings_for(level, seconds, release=true, note_at~, release_at~),
        rings_for(level, seconds, release=false, note_at~, release_at~),
      )
    }
  }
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
