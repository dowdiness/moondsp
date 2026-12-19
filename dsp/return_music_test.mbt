///|
test "Joinery keeps eighths fixed while the room moves the sixteenths" {
  let score = joinery_score()
  let p = joinery_return()
  let take = render_return(score, p, 96017)
  verify_return_clock(p, take.log)
  let plain = render_return(score, { ..p, gain: 0, }, 96017)
  let offbeat : Array[Int32] = []
  for n, cell in take.log.cell {
    if cell < 0 {
      continue
    }
    let fixed = cell * 6000
    assert_eq(plain.log.cell[fixed], cell)
    if cell % 2 == 0 {
      assert_eq(n, fixed)
    } else {
      offbeat.push(n - fixed)
    }
  }
  assert_eq(offbeat, [29, 1386, 1253, 1652, 1283, 1724, 1487, 1711])
  check_return_pair(take, render_return(score, p, 96017, sizes=[1]), "pairs")
}

///|
test "Cistern responds to the delayed bar before playing it again" {
  let score = cistern_score()
  let p = cistern_return()
  let take = render_return(score, p, 60001)
  let fixed = render_return(score, { ..p, gain: 0, }, 60001)
  assert_eq(score.bars[0], score.bars[2])
  assert_eq([score.b[0], score.b[1], score.b[2]], [0.92F, 0, 0.33])
  assert_eq(take.log.echo.left()[9000], 0)
  assert_not_eq(take.log.echo.left()[9001], 0)
  for i in 0..<9072 {
    assert_eq(take.log.rate[i], 8000)
  }
  assert_true(take.log.pulse[188])
  assert_eq(take.log.at[188], 9071)
  assert_true(take.log.rate[9072] > 8000)
  assert_eq(fixed.log.cell[12000], 2)
  assert_eq(take.log.cell[10496], 2)
  assert_eq(take.log.cell[24000], 4)
  // Earlier echoes have already bent the beat when the next reflection arrives.
  assert_eq(take.log.cell[48000 + 9000], 10)
  assert_eq(fixed.log.cell[48000 + 12000], 10)
  // Re-striking the same bar silences its old tail immediately.
  assert_eq(take.log.dry.left()[10496], 0)
  assert_not_eq(fixed.log.dry.left()[10496], 0)
  assert_eq(first_stereo_change(take.log.dry, fixed.log.dry), 10496)
}

///|
/// Also used in the CSV export. The third listener hears the longer send
/// while playing the timing of the shorter gesture.
fn hinge_readings() -> (ReturnLog, ReturnLog, ReturnLog) raise {
  let score = hinge_score()
  let short = render_return(score, hinge_return(19), 600000).log
  let longer = hinge_return(20)
  let played = render_return(score, longer, 600000).log
  let shadow = fixed_return_timing(score, longer, short)
  (short, played, shadow)
}

///|
fn hinge_pulses(t : ReturnLog) -> Array[Int32] {
  let events = []
  for k in 8000..<t.ticks {
    if t.pulse[k] {
      events.push(k)
    }
  }
  events
}

///|
test "one more send sample moves alternating responses only with the clock connected" {
  let (a, b, shadow) = hinge_readings()
  assert_eq(first_stereo_change(a.echo, b.echo), 393019)
  assert_true(a.rms[8191] - 1.5 * a.rms[8186] < 0.051)
  assert_true(b.rms[8191] - 1.5 * b.rms[8186] > 0.051)
  assert_eq(hinge_pulses(a), [8691, 9691, 10691, 11691])
  assert_eq(hinge_pulses(b), [8191, 9191, 10191, 11191, 12191])
  assert_eq(hinge_pulses(shadow), [8191, 8691, 9691, 10691, 11691])
  assert_eq(a.rate[393215], b.rate[393215])
  assert_not_eq(a.rate[393216], b.rate[393216])
  assert_eq(a.cell[396000], 66)
  assert_eq(b.cell[394540], 66)
  assert_eq(first_stereo_change(a.dry, b.dry), 394541)
  for n = 384000; n < 600000; n = n + 24000 {
    assert_eq(a.cell[n], n / 6000)
    assert_eq(a.cell[n], b.cell[n])
  }
}
