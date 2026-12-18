///|
const CLOCK_FRAMES : Int32 = 768000 // 16 s at 48 kHz

///|
const PUSH_A : Int32 = 290993

///|
const PUSH_B : Int32 = 290994

///|
/// #395 candidates supply a complete take. The callback runs once per
/// partition schedule, outside the sample loop.
fn check_clock_partitions(
  frames : Int32,
  events : Array[(Int32, ClockOp)],
  render~ : (Int32, Array[(Int32, ClockOp)], Array[Int32]) -> ClockTake raise = partitioned_take,
) -> ClockTake raise {
  let expected = reference_take(frames, events)
  assert_eq(expected.applied(), events.filter(e => e.0 < frames))
  for sizes in [[1], [64], [128], [480], [31, 512, 79, 1, 131]] {
    let actual = render(frames, events, sizes)
    check_clock_take(expected, actual, sizes)
  }
  expected
}

///|
fn check_first_change(
  a : ClockTake,
  b : ClockTake,
  frame : Int32,
) -> Unit raise {
  check_clock_audio(
    a.samples[:],
    b.samples[:],
    "\{repr(a.applied())} vs \{repr(b.applied())}",
    first=frame,
  )
}

///|
test "an invalid first difference fails without indexing the trace" {
  let audio : ArrayView[Float] = [0.0]
  for first in [-2, 1, 2] {
    let rejected = try {
      check_clock_audio(audio, audio, "identical", first~)
      false
    } catch {
      _ => true
    }
    assert_true(rejected)
  }
}

///|
test "partitioned replay rejects negative and decreasing event frames before rendering" {
  let scores : Array[Array[(Int32, ClockOp)]] = [
    [(-1, Push)],
    [(3, Push), (2, Reset)],
  ]
  for events in scores {
    let rejected = try {
      ignore(partitioned_take(3, events, [2]))
      false
    } catch {
      _ => true
    }
    assert_true(rejected)
  }
}

///|
test "the clock starts at silence and reads the cell before advancing" {
  let take = reference_take(6126, [])
  assert_eq(take.samples[0], 0.0)
  // At n = 125, p is 1/48 in real arithmetic, so the sine is sqrt(3)/2.
  let expected = 0.25 * 3.0.sqrt() * @math.exp(-1.0 / 6.0)
  for n in [125, 6125] {
    let error = (take.samples[n].to_double() - expected).abs()
    guard error <= 0x1.0p-24 else {
      fail(
        "no push, frame \{n}: expected \{expected}, got \{take.samples[n]}, abs error \{error}",
      )
    }
  }
}

///|
test "one push changes the next sample and survives every block partition" {
  let plain = check_clock_partitions(CLOCK_FRAMES, [])
  let a = check_clock_partitions(CLOCK_FRAMES, [(PUSH_A, Push)])
  let b = check_clock_partitions(CLOCK_FRAMES, [(PUSH_B, Push)])
  check_first_change(plain, a, 290994)
  check_first_change(a, b, 290994)
  check_first_change(plain, b, 290995)
  // Count the first read of a changed cell. Accumulated q at 6000 is < 1.
  assert_eq(plain.hits[0], 6001)
  assert_eq(plain.hit_count, 127)
  assert_eq(a.hit_count, 129)
  assert_eq(b.hit_count, 129)
  assert_eq(plain.hits[49], 300001)
  assert_eq(a.hits[49], 296038)
  assert_eq(b.hits[49], 296039)
}

///|
test "negative control: rounding both pushes to the next block erases the difference" {
  let late = (at : Int32) => {
    let boundary = (at + 127) / 128 * 128
    partitioned_take(CLOCK_FRAMES, [(boundary, Push)], [128])
  }
  assert_eq(PUSH_A % 128, 49)
  assert_eq(PUSH_B % 128, 50)
  let late_a = late(PUSH_A)
  let late_b = late(PUSH_B)
  assert_eq(late_a.applied(), [(291072, Push)])
  check_clock_take(late_a, late_b, [128])
  check_first_change(reference_take(CLOCK_FRAMES, []), late_a, 291073)
  assert_eq(late_a.hits[49], 296068)
  for (at, rounded) in [(PUSH_A, late_a), (PUSH_B, late_b)] {
    let exact = reference_take(CLOCK_FRAMES, [(at, Push)])
    check_first_change(exact, rounded, at + 1)
  }
}

///|
test "half-open blocks consume the first and last triggers once and leave the next one pending" {
  let events : Array[(Int32, ClockOp)] = [
    (0, Push),
    (127, Push),
    (128, Push),
    (128, Push),
    (129, Reset),
    (130, Push),
  ]
  let take = ClockTake::new(130, events.length())
  take.block(events, 0)
  assert_eq(take.applied_count, 0)
  take.block(events, 128)
  assert_eq(take.applied(), [(0, Push), (127, Push)])
  take.block(events, 128)
  assert_eq(take.applied_count, 2)
  take.block(events, 130)
  assert_eq(take.applied()[:], events[:5])
  check_clock_take(check_clock_partitions(130, events), take, [128, 2])
}

///|
test "every push offset in a 128-frame block replays through empty and single-frame calls" {
  for at in 0..<=128 {
    let events : Array[(Int32, ClockOp)] = [(at, Push), (at + 1, Push)]
    let expected = reference_take(131, events)
    assert_eq(expected.applied(), events)
    for sizes in [[128], [0, 1, 0, 7, 32]] {
      check_clock_take(expected, partitioned_take(131, events, sizes), sizes)
    }
  }
}

///|
test "reset inside a take plays the fresh sequence, including hits and a partial last block" {
  let start = 6144
  let length = 6019
  let fresh = reference_take(length, [(11, Push)])
  let replay = check_clock_partitions(start + length, [
    (0, Push),
    (start, Reset),
    (start + 11, Push),
  ])
  check_clock_audio(
    fresh.samples[:],
    replay.samples[start:],
    "reset 6144, push at relative frame 11",
  )
  assert_eq(replay.clock, fresh.clock)
  // The prefix has crossed one cell. Reset itself must not count as a hit.
  assert_eq(replay.hit_count, fresh.hit_count + 1)
  for i in 0..<fresh.hit_count {
    assert_eq(replay.hits[i + 1] - start, fresh.hits[i])
  }
}

///|
test "same-frame reset and push are ordered before the read, then affect the next sample" {
  let n = 128
  let push_last : Array[(Int32, ClockOp)] = [(0, Push), (n, Reset), (n, Push)]
  let reset_last : Array[(Int32, ClockOp)] = [(0, Push), (n, Push), (n, Reset)]
  let fast = check_clock_partitions(n + 1, push_last)
  let slow = check_clock_partitions(n + 1, reset_last)
  assert_eq(fast.samples[n], 0.0)
  assert_eq(slow.samples[n], 0.0)
  assert_eq(fast.clock.q, 16.0 / 48000.0)
  assert_eq(slow.clock.q, 8.0 / 48000.0)
  assert_eq(fast.clock.bump, 0.9999)
  assert_eq(slow.clock.bump, 0.0)
  let a = check_clock_partitions(n + 2, push_last)
  let b = check_clock_partitions(n + 2, reset_last)
  check_first_change(a, b, n + 1)
  assert_eq(a.samples[n + 1], a.samples[1])
  assert_eq(b.samples[n + 1], reference_take(2, []).samples[1])
}

///|
test "a unit ramp is one counter for two readers, a fresh counter stays put" {
  let counter = () => {
    let ramp = @dsp.Ramp(0.0, duration=samples_long(8))
    ramp.set_target(8.0)
    ramp
  }
  let shared = counter()
  let probe = shared
  let left = counter()
  let right = counter()
  let main = FixedArray::make(8, 0.0F)
  let observed = FixedArray::make(8, 0.0F)
  let independent = FixedArray::make(8, 0.0F)
  for i in 0..<8 {
    main[i] = shared.current()
    observed[i] = probe.current()
    independent[i] = left.current()
    ignore(shared.tick())
    ignore(left.tick())
  }
  assert_eq(main, [0.0, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0])
  assert_eq(observed, main)
  assert_eq(independent, main)
  assert_eq(left.current(), 8.0)
  assert_eq(right.current(), 0.0)
  assert_eq(right.tick(), 1.0)
}

///|
test "recording hits and operations never advances the clock a second time" {
  let traced = partitioned_take(CLOCK_FRAMES, [(PUSH_A, Push)], [
    31, 512, 79, 1, 131,
  ])
  let bare = CellClock::new()
  let audio = FixedArray::make(CLOCK_FRAMES, 0.0F)
  for n in 0..<CLOCK_FRAMES {
    if n == PUSH_A {
      bare.apply(Push)
    }
    audio[n] = bare.tick(8.0)
  }
  assert_true(traced.hit_count > 0)
  check_clock_audio(
    audio[:],
    traced.samples[:],
    "push \{PUSH_A} without vs with tracing",
  )
  assert_eq(traced.clock, bare)
}

///|
test "one sample of history reads zero first, including after reset with a pending impulse" {
  let delay = delay_line(1, 1)
  let input : FixedArray[Float] = [1.0, 0.0, 0.0]
  let output = FixedArray::make(3, 0.0F)
  for _ in 0..<2 {
    for i in 0..<input.length() {
      output[i] = delay.tick(input[i])
    }
    assert_eq(output, [0.0, 1.0, 0.0])
    ignore(delay.tick(1.0))
    delay.reset()
  }
}

///|
test "the first 48 dry samples set the rate used at 48 and first change the sound at 49" {
  let frames = 98
  let fixed = reference_take(frames, [(48, Push)])
  let clock = CellClock::new()
  let audio = FixedArray::make(frames, 0.0F)
  let rate = FixedArray::make(frames, 0.0)
  let phase = FixedArray::make(frames + 1, 0.0)
  let mut target = 8.0
  let mut sum = 0.0
  for n in 0..<frames {
    if n == 48 {
      clock.apply(Push)
    }
    rate[n] = target
    audio[n] = clock.tick(target)
    phase[n + 1] = clock.q
    sum += audio[n].to_double().abs()
    if (n + 1) % 48 == 0 {
      target = 8.0 + sum / 48.0
      sum = 0.0
    }
  }
  // Reconstruct each held target from the completed window alone.
  for n in 0..<48 {
    assert_eq(rate[n], 8.0)
  }
  for start in [48, 96] {
    let mut level = 0.0
    for i in (start - 48)..<start {
      level += audio[i].to_double().abs()
    }
    for n in start..<(start + 48).min(frames) {
      assert_eq(rate[n], 8.0 + level / 48.0)
    }
  }
  assert_true(rate[48] > 8.0)
  // Verify what tick consumed, including non-tick frames and the final advance.
  let mut bump = 1.0
  for n in 48..<frames {
    let expected = phase[n] + rate[n] * (1.0 + bump) / 48000.0
    guard phase[n + 1] == expected else {
      fail("push 48, advance \{n}: expected q \{expected}, got \{phase[n + 1]}")
    }
    bump *= 0.9999
  }
  check_clock_audio(
    fixed.samples[:],
    audio[:],
    "push 48, fixed vs measured rate",
    first=49,
  )
}
