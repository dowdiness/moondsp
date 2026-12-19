///|
priv struct ReturnTake {
  player : Return64
  out : @dsp.StereoBuffer
  log : ReturnLog
}

///|
fn render_return(
  score : ReplyScore,
  plan : ReturnPlan,
  frames : Int32,
  sizes~ : Array[Int32] = [31, 512, 79, 0, 1, 131],
  reset_at~ : Int32 = -1,
  monitor~ : Float = 1,
) -> ReturnTake raise {
  guard sizes.all(x => x >= 0) && sizes.any(x => x > 0) else {
    fail("invalid block sizes")
  }
  let player = Return64(score, plan)
  let out = @dsp.StereoBuffer::filled(frames, init=@float.not_a_number)
  let log = ReturnLog(frames)
  let record = Some(log)
  let mut start = 0
  for i = 0; start < frames; i = (i + 1) % sizes.length() {
    let end = frames.min(start + sizes[i])
    player.block(out, start, end, record, monitor~, reset_at~)
    start = end
  }
  { player, out, log, }
}

///|
fn check_return_pair(
  expected : ReturnTake,
  take : ReturnTake,
  label : String,
  offset~ : Int32 = 0,
  monitor~ : Float = 1,
) -> Unit raise {
  let a = expected.log
  let b = take.log
  assert_eq(take.out.length(), expected.out.length() + offset)
  for i in 0..<a.cell.length() {
    let j = i + offset
    guard a.rate[i] == b.rate[j] &&
      a.cell[i] == b.cell[j] &&
      a.phase[i] == b.phase[j] else {
      fail(
        "\{label} frame \{j} expected rate/cell/phase \{a.rate[i]} \{a.cell[i]} \{a.phase[i]}, got \{b.rate[j]} \{b.cell[j]} \{b.phase[j]}",
      )
    }
  }
  for
    (name, x, y, gain) in [
      ("mix", expected.out, take.out, monitor),
      ("dry", a.dry, b.dry, 1.0F),
      ("echo", a.echo, b.echo, 1.0F),
      ("room", a.room, b.room, 1.0F),
    ] {
    for i in 0..<x.length() {
      let j = i + offset
      let l = x.left()[i] * gain
      let r = x.right()[i] * gain
      guard exact_return(l, y.left()[j]) && exact_return(r, y.right()[j]) else {
        fail(
          "\{label} \{name} frame \{j} expected \{l},\{r} got \{y.left()[j]},\{y.right()[j]}",
        )
      }
    }
  }
  assert_eq(b.ticks, offset / 48 + a.ticks)
  for k in 0..<a.ticks {
    let j = k + offset / 48
    guard a.at[k] + offset == b.at[j] &&
      a.rms[k] == b.rms[j] &&
      a.hz[k] == b.hz[j] &&
      a.gap[k] == b.gap[j] &&
      a.pulse[k] == b.pulse[j] &&
      a.next[k] == b.next[j] &&
      a.drive[k] == b.drive[j] else {
      fail(
        "\{label} read \{k} expected frame \{a.at[k]+offset} next rate \{a.next[k]} got \{b.at[j]} next rate \{b.next[j]}",
      )
    }
  }
  let x = expected.player.clock
  let y = take.player.clock
  assert_eq(x.history, y.history)
  assert_eq(x.detector.levels, y.detector.levels)
  assert_eq(x.meter.power, y.meter.power)
  assert_eq(x.meter.difference, y.meter.difference)
  assert_eq(x.meter.remainder, y.meter.remainder)
  assert_eq((x.ms, x.offset, x.drive), (y.ms, y.offset, y.drive))
  assert_eq((x.level, x.colour, x.centre), (y.level, y.colour, y.centre))
  assert_eq((x.meter.left, x.meter.right), (y.meter.left, y.meter.right))
  assert_eq(
    (
      x.detector.age_ms,
      x.detector.interval_ms,
      x.detector.armed,
      x.detector.write,
    ),
    (
      y.detector.age_ms,
      y.detector.interval_ms,
      y.detector.armed,
      y.detector.write,
    ),
  )
  assert_eq(x.smoothed, y.smoothed)
  assert_eq(x.rate, y.rate)
  assert_eq(expected.player.phase, take.player.phase)
}

///|
test "one-frame reference and separate whole-buffer effects agree through every return tap" {
  let score = reply_pattern()
  for
    plan in [
      ReturnPlan(tap=Dry, feature=Loudness, lag=0),
      ReturnPlan(tap=Echo, feature=Attack, motion=Anchored),
      ReturnPlan(tap=Room, feature=Brightness, motion=Legacy),
      ReturnPlan(tap=Wet, feature=Spacing, motion=Corrected),
      ReturnPlan(tap=Mix, feature=Blend, lag=0),
      ReturnPlan(),
    ] {
    let p = { ..plan, change_at: 12047, }
    let t = render_return(score, p, 48019, sizes=[1])
    verify_return_clock(p, t.log)
    verify_return_audio(score, p, t.log, t.out)
    let b = render_return(score, p, 48019)
    check_return_pair(t, b, "uneven")
  }
}

///|
test "lag adds exact control ticks and no implicit audio frame or host block" {
  let score = reply_pattern()
  for lag in [0, 1, 63] {
    let p = ReturnPlan(lag~, feature=Loudness)
    let t = render_return(score, p, 30121, sizes=[1])
    let first = 48 * (lag + 1)
    for i in 0..<first {
      assert_eq(t.log.rate[i], 8000)
      assert_eq(t.log.phase[i], 8000.0 * (i + 1).to_double())
    }
    guard t.log.rate[first] > 8000 else {
      fail(
        "lag \{lag} frame \{first} expected first increase, got \{t.log.rate[first]}",
      )
    }
    assert_eq(t.log.rate[first], t.log.next[lag])
    for sizes in [[64], [128], [480], [0, 47, 0, 1, 0, 1, 512, 79, 131]] {
      let b = render_return(score, p, 30121, sizes~)
      check_return_pair(t, b, "lag \{lag}, sizes \{repr(sizes)}")
    }
  }
}

///|
test "ringing room, partial control window and delay memory reset together" {
  let p = { ..ReturnPlan(motion=Anchored), change_at: 17021, }
  let score = reply_pattern()
  let fresh = render_return(score, p, 27145)
  for offset in [24000, 24017] {
    let take = render_return(
      score,
      p,
      offset + 27145,
      sizes=[480],
      reset_at=offset,
    )
    assert_not_eq(take.log.room.left()[offset - 1], 0)
    assert_not_eq(take.log.echo.right()[offset - 1], 0)
    check_return_pair(fresh, take, "reset at \{offset}", offset~)
  }
}

///|
test "the stereo monitor and the recorder cannot conduct the band" {
  let score = reply_pattern()
  let p = ReturnPlan(lag=0)
  let plain = render_return(score, p, 27137)
  let muted = render_return(score, p, 27137, monitor=0)
  check_return_pair(plain, muted, "mute", monitor=0)
  assert_true(plain.out.left().any(y => y != 0))
  let player = Return64(score, p)
  let out = @dsp.StereoBuffer::filled(27137, init=@float.not_a_number)
  player.block(out, 0, 27137, None)
  for i in 0..<27137 {
    assert_true(exact_return(out.left()[i], plain.out.left()[i]))
    assert_true(exact_return(out.right()[i], plain.out.right()[i]))
  }
  assert_eq(plain.player.phase, player.phase)
  assert_eq(plain.player.clock.history, player.clock.history)
}
