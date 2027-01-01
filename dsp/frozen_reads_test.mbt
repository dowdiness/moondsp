// A capture that is held still while read heads move over it, as Sapling's STRIKE keeps the
// last 120 ms of its percussion (#578): `write` while it listens, and only `read` while it
// holds.

///|
/// 120 ms at 48 kHz.
const CAPTURE : Int32 = 5760

///|
fn capture_line() -> @dsp.FractionalDelayLine raise {
  @dsp.FractionalDelayLine(
    FractionalDelaySamples(samples=1.0, capacity=CAPTURE),
  )
}

///|
/// The delay of a position in the capture: 0 is its oldest sample, and `CAPTURE - 1` its
/// newest. Nothing is written while it is held, so a position keeps its delay.
fn delay_of(position : Double) -> Double {
  CAPTURE.to_double() - position
}

///|
/// Sample `n` of a sequence in which neighbours differ, and so do samples that lie one or two
/// captures apart. Both it and the mean of two are exact in `Float`.
fn label(n : Int32) -> Float {
  Float::from_int(n * 37 % 4099) / 8192.0
}

///|
fn write_labels(
  line : @dsp.FractionalDelayLine,
  from : Int32,
  to : Int32,
) -> Unit {
  for n in from..<to {
    line.write(label(n))
  }
}

///|
test "a position in a full capture is the sample that was written there, however often it wrapped" {
  // Just full, one more, and after two turns and a part.
  for count in [CAPTURE, CAPTURE + 1, 2 * CAPTURE + 1234] {
    let line = capture_line()
    write_labels(line, 0, count)
    let oldest = count - CAPTURE
    for position in 0..<CAPTURE {
      assert_eq(
        line.read(delay_of(position.to_double())),
        label(oldest + position),
      )
    }
    // Between two samples it is their mean.
    for position in 0..<(CAPTURE - 1) {
      let (one, next) = (label(oldest + position), label(oldest + position + 1))
      assert_eq(
        line.read(delay_of(position.to_double() + 0.5)),
        (one + next) / 2.0,
      )
    }
  }
}

///|
test "an impulse in the capture is heard where it lies, and nowhere else" {
  let line = capture_line()
  for n in 0..<CAPTURE {
    line.write(if n == 1000 { 1.0 } else { 0.0 })
  }
  let heard = [
    for half in 0..<(2 * CAPTURE) => {
      let position = half.to_double() / 2.0
      (position, line.read(delay_of(position)))
    }
  ]
  assert_eq(heard.filter(each => each.1 != 0.0), [
    (999.5, 0.5),
    (1000.0, 1.0),
    (1000.5, 0.5),
  ])
}

///|
test "before it is full, a capture is silent where nothing was written" {
  let line = capture_line()
  write_labels(line, 1, 101)
  // The last 100 positions are written.
  let first = CAPTURE - 100
  assert_eq(line.read(delay_of(first.to_double())), label(1))
  assert_eq(line.read(delay_of((CAPTURE - 1).to_double())), label(100))
  assert_eq(line.read(delay_of(first.to_double() - 0.5)), label(1) / 2.0)
  for position in 0..<first {
    assert_true(line.read(delay_of(position.to_double())) == 0.0)
  }
}

///|
test "past its newest sample a held capture stands still, and a loop joins its ends itself" {
  let line = capture_line()
  write_labels(line, 0, CAPTURE + 77)
  let (oldest, newest) = (label(77), label(CAPTURE + 76))
  // The next sample is not written yet: a delay is at least 1, so the newest stays. A reader
  // that wraps its position, as the mimium prototype does, hears the oldest there. That one
  // also reads whole samples only, and holds by writing back what it read, not by not writing.
  for position in [5759.0, 5759.25, 5759.5, 5760.0, 9000.0] {
    assert_eq(line.read(delay_of(position)), newest)
  }
  // Before the oldest, it stays at that.
  assert_eq(line.read(delay_of(-0.5)), oldest)
  // Two heads make the step from the end to the start of a loop.
  let joined = (line.read(delay_of(5759.0)) + line.read(delay_of(0.0))) / 2.0
  assert_eq(joined, (newest + oldest) / 2.0)
}

///|
test "two heads on a held capture do not change it, and it goes on as if it had listened" {
  let held = capture_line()
  let through = capture_line()
  write_labels(held, 0, 7000)
  write_labels(through, 0, 7000)
  for step in 0..<20000 {
    let (slow, fast) = (step % CAPTURE, step * 3 % CAPTURE)
    assert_eq(
      held.read(delay_of(slow.to_double())),
      label(7000 - CAPTURE + slow),
    )
    assert_eq(
      held.read(delay_of(fast.to_double())),
      label(7000 - CAPTURE + fast),
    )
  }
  // What comes after the hold takes the place of the oldest, and the rest moves back.
  write_labels(held, 7000, 7400)
  write_labels(through, 7000, 7400)
  for position in 0..<CAPTURE {
    let delay = delay_of(position.to_double())
    assert_eq(held.read(delay), label(7400 - CAPTURE + position))
    assert_eq(held.read(delay), through.read(delay))
  }
}

///|
test "a delay counts from the last write, so a head that reads after it is a sample late" {
  let line = capture_line()
  write_labels(line, 0, 300)
  // Sample 300 comes now. Read first, and a delay of 100 is sample 200,
  let before = line.read(100.0)
  line.write(label(300))
  let after = line.read(100.0)
  assert_eq(before, label(200))
  // write first, and it is the next one: the reference host had it the wrong way round.
  assert_eq(after, label(201))
}

///|
/// Two drum hits, 50 ms apart.
fn percussion(n : Int32) -> Float {
  let hit = (at : Int32, hz : Double) => {
    if n < at {
      0.0
    } else {
      let seconds = (n - at).to_double() / 48000.0
      @math.exp(-seconds * 40.0) * @math.sin(2.0 * @math.PI * hz * seconds)
    }
  }
  Float::from_double(0.6 * hit(600, 180.0) + 0.4 * hit(3000, 2100.0))
}

///|
/// Two grains that move over the capture at their own speeds, under windows half a grain
/// apart. Each block asks for its samples on its own.
fn swept(
  line : @dsp.FractionalDelayLine,
  block_sizes : Array[Int32],
) -> Array[Double] {
  let out = []
  for block = 0; out.length() < 9600; block = block + 1 {
    let size = block_sizes[block % block_sizes.length()]
    for _ in 0..<size.min(9600 - out.length()) {
      let n = out.length().to_double()
      let grain = (center : Double, speed : Double, turn : Double) => {
        let phase = (n / 1920.0 + turn) % 1.0
        let position = center + speed * n + (phase - 0.5) * 700.0
        let window = 0.5 - 0.5 * @math.cos(2.0 * @math.PI * phase)
        window * line.read(delay_of(position)).to_double()
      }
      out.push(grain(900.0, 0.31, 0.0) + grain(1400.0, 0.17, 0.5))
    }
  }
  out
}

///|
test "a swept percussion capture is the same in every block size, and beside another capture" {
  let line = capture_line()
  let other = capture_line()
  for n in 0..<CAPTURE {
    line.write(percussion(n))
    other.write(label(n))
  }
  let whole = swept(line, [9600])
  for sizes in [[1], [128], [7, 480, 64]] {
    // The other listens on meanwhile.
    write_labels(other, 0, 1000)
    assert_eq(swept(line, sizes), whole)
  }
  // The same by straight lines through the captured samples.
  let expected = Array::makei(9600, n => {
    let n = n.to_double()
    let grain = (center : Double, speed : Double, turn : Double) => {
      let phase = (n / 1920.0 + turn) % 1.0
      let position = center + speed * n + (phase - 0.5) * 700.0
      let below = position.floor()
      let (one, next) = (
        percussion(below.to_int()).to_double(),
        percussion(below.to_int() + 1).to_double(),
      )
      (0.5 - 0.5 * @math.cos(2.0 * @math.PI * phase)) *
      (one + (position - below) * (next - one))
    }
    grain(900.0, 0.31, 0.0) + grain(1400.0, 0.17, 0.5)
  })
  let mut farthest = 0.0
  let mut loudest = 0.0
  for n, sample in whole {
    farthest = farthest.max((sample - expected[n]).abs())
    loudest = loudest.max(sample.abs())
  }
  // Each of the two reads rounds once to `Float`, by at most 2^-25 below 1.
  assert_true(farthest < 1.0e-7)
  assert_true(loudest > 0.1)
}
