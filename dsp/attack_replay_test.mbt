///|
priv struct ReplyTake {
  player : Reply
  out : FixedArray[Float]
  log : ReplyTrace
}

///|
fn play_reply(
  player : Reply,
  frames : Int32,
  sizes~ : Array[Int32] = [31, 0, 512, 79, 1, 131],
  reset_at~ : Int32 = -1,
) -> ReplyTake raise {
  guard sizes.all(n => n >= 0) && sizes.any(n => n > 0) else {
    fail("invalid reply blocks")
  }
  let log = ReplyTrace(frames)
  let trace = Some(log)
  let out = FixedArray::make(frames, @float.not_a_number)
  let mut start = 0
  for i = 0; start < frames; i = (i + 1) % sizes.length() {
    let end = (start + sizes[i]).min(frames)
    player.block(out, start, end, trace, reset_at~)
    start = end
  }
  { player, out, log, }
}

///|
fn check_reply_lane(
  x : ReplyTrack,
  y : ReplyTrack,
  n : Int32,
  offset : Int32,
  context : String,
  voice : String,
) -> Unit raise {
  check_duet_frame(x.audio, y.audio, n, offset, context, voice)
  if n % 48 == 47 {
    let j = n / 48
    let k = offset / 48 + j
    guard x.pulse[j] == y.pulse[k] && x.interval[j] == y.interval[k] else {
      fail(
        "\{context} \{voice} frame \{n+offset} pulse/interval: expected \{x.pulse[j]}/\{x.interval[j]}, got \{y.pulse[k]}/\{y.interval[k]}",
      )
    }
  }
}

///|
fn check_reply(
  expected : ReplyTrace,
  take : ReplyTake,
  context : String,
  offset~ : Int32 = 0,
  gain~ : Float = 1.0,
) -> Unit raise {
  let frames = expected.a.audio.dry.length()
  assert_eq(take.out.length(), frames + offset)
  for n in 0..<frames {
    check_reply_lane(expected.a, take.log.a, n, offset, context, "A")
    check_reply_lane(expected.b, take.log.b, n, offset, context, "B")
    let y = 0.62F * (gain * expected.a.audio.dry[n] + expected.b.audio.dry[n])
    let actual = take.out[n + offset]
    guard y.is_finite() &&
      actual.reinterpret_as_uint() == y.reinterpret_as_uint() else {
      fail("\{context} monitor frame \{n+offset}: expected \{y}, got \{actual}")
    }
  }
  for t in [take.log.a, take.log.b] {
    assert_eq(t.audio.ticks, offset / 48 + frames / 48)
  }
}

///|
priv struct ReplyChange {
  hz : Int32
  rms : Int32
  rate : Int32
  phase : Int32
  cell : Int32
  hit : Int32
  dry : Int32
  pulse : Int32
  interval : Int32
}

///|
/// A velocity edit is a different input at the same hit. Compare the
/// presence of a strike separately from the nonzero velocity value.
fn reply_changes(x : ReplyTrack, y : ReplyTrack) -> ReplyChange {
  let changes = duet_differences(x.audio, y.audio)
  let mut hit = -1
  let mut pulse = -1
  let mut interval = -1
  for n, v in x.audio.velocity {
    if (v > 0) != (y.audio.velocity[n] > 0) {
      hit = n
      break
    }
  }
  for k in 0..<x.audio.ticks {
    if pulse < 0 && x.pulse[k] != y.pulse[k] {
      pulse = x.audio.at[k]
    }
    if interval < 0 && x.interval[k] != y.interval[k] {
      interval = x.audio.at[k]
    }
  }
  {
    hz: changes[0],
    rms: changes[1],
    rate: changes[2],
    phase: changes[3],
    cell: changes[4],
    hit,
    dry: changes[6],
    pulse,
    interval,
  }
}

///|
test "one accent reaches B and then A through dry sound alone" {
  let score = reply_pattern()
  let frames = 126017
  // Cell 16, B advance, B hit, A advance, A hit. Different observable
  // times even when the first change in the two RMS tracks is identical.
  for
    (name, route, times) in [
      ("off", NoReply, [96000, -1, -1, -1, -1]),
      ("level", FollowRms, [96114, 96480, 102083, 102096, 108222]),
      ("pulse", Pulse, [96823, 96864, 102000, 102048, 108823]),
      ("interval", Interval, [96000, 96048, 101856, 104448, 108000]),
      ("hybrid", Hybrid, [96223, 96240, 102038, 102048, 108285]),
      ("colour", Colour, [96114, 96144, 102244, 102288, 108240]),
    ] {
    let x = play_reply(Reply(score, route, edit=false), frames)
    let y = play_reply(Reply(score, route, edit=true), frames)
    check_reply(
      reply_reference(score, route, frames, edit=false),
      x,
      name + " plain",
    )
    check_reply(
      reply_reference(score, route, frames, edit=true),
      y,
      name + " edit",
    )
    let a = reply_changes(x.log.a, y.log.a)
    let b = reply_changes(x.log.b, y.log.b)
    let cue = times[0]
    let observed = [a.dry - 1, b.rate, b.hit, a.rate, a.hit]
    guard observed == times else {
      fail("\{name} expected \{repr(times)}, got \{repr(observed)}")
    }
    assert_eq(x.log.a.audio.cell[cue], 16)
    assert_eq(x.log.a.audio.velocity[cue], 0.10F)
    assert_eq(y.log.a.audio.velocity[cue], 1.0F)
    assert_eq(a.phase, a.rate)
    assert_eq(b.phase, b.rate)
    if route is Pulse {
      assert_eq(a.pulse + 1, b.rate)
      assert_eq(b.pulse + 1, a.rate)
      assert_eq(b.dry, b.hit + 1)
      assert_eq(x.log.b.audio.hits()[8], (17, 102000))
      assert_eq(y.log.b.audio.hits()[8], (17, 104304))
      assert_eq(y.log.a.audio.hits()[9], (18, 109811))
    }
    if route is Interval {
      assert_eq(a.interval + 1, b.rate)
      assert_eq(b.interval + 1, a.rate)
      assert_true(b.pulse < b.interval)
    }
    if route is NoReply {
      assert_eq([b.hz, b.rms, b.cell, b.dry, b.pulse, b.interval], [
        -1, -1, -1, -1, -1, -1,
      ])
    }
  }
}

///|
test "cutting only the return keeps the attack response on B" {
  for route in [Pulse, Interval, Hybrid] {
    let score = reply_pattern()
    let x = play_reply(Reply(score, route, edit=false, back=false), 124017)
    let y = play_reply(Reply(score, route, edit=true, back=false), 124017)
    let a = reply_changes(x.log.a, y.log.a)
    let b = reply_changes(x.log.b, y.log.b)
    assert_eq(a.rate, -1)
    assert_eq(a.hit, -1)
    assert_true(b.rate > a.pulse && b.hit > b.rate)
    assert_true(b.pulse >= b.hit)
  }
}

///|
test "a ringing head can delay the bell even when the entire A score rests" {
  let s = reply_pattern()
  let rests = { ..s, a: FixedArray::make(s.a.length(), 0.0F), }
  let player = () => Reply(rests, Pulse, edit=false, monitor=0, back=false)
  let ringing = player()
  // Excite the head before frame zero. Neither score emits an A trigger.
  ringing.skin.start(s.bass[0], 1.0F, false)
  let x = play_reply(player(), 9000)
  let y = play_reply(ringing, 9000)
  for t in [x, y] {
    assert_eq(t.log.a.audio.hits().length(), 0)
  }
  assert_false(x.log.a.pulse[0])
  assert_true(y.log.a.pulse[0])
  assert_eq(y.log.b.audio.rate[47], 8.0)
  assert_eq(y.log.b.audio.rate[48], 2.0)
  assert_eq(x.log.b.audio.hits(), [(1, 6000)])
  assert_eq(y.log.b.audio.hits(), [(1, 8304)])
  check_clock_audio(
    x.out[:],
    y.out[:],
    "only B reaches the monitor",
    first=6001,
  )
}

///|
/// Snapshot after processing, including live notes and partial control ticks.
fn reply_state(d : Reply) -> Array[Double] {
  let values = [d.elapsed.to_double()]
  for s in [d.a, d.b] {
    let p = s.part
    let m = p.meter
    let e = s.ear
    for
      value in [
        p.phase,
        p.rate,
        p.steps.to_double(),
        s.offset.to_double(),
        p.rms,
        p.hz,
        m.previous,
        m.power,
        m.difference,
        m.remainder.to_double(),
        e.write.to_double(),
        e.interval_ms.to_double(),
        e.age_ms.to_double(),
        if e.armed {
          1.0
        } else {
          0.0
        },
      ] {
      values.push(value)
    }
    for v in e.levels {
      values.push(v)
    }
  }
  let envelope = (b : Burst) => {
    values.push(b.left.to_double())
    values.push(b.level.to_double())
  }
  for head in [d.skin, d.tap] {
    values.push(head.base.to_double())
    values.push(head.tone.carrier.phase())
    values.push(head.tone.modulator.phase())
    envelope(head.body)
    envelope(head.depth)
    envelope(head.sweep)
  }
  for c in d.chimes {
    values.push(c.age.to_double())
    for mode in c.modes {
      values.push(mode.osc.phase())
      envelope(mode.amp)
    }
  }
  values
}

///|
test "attack feedback survives empty blocks, uneven tails and a reset during the reply" {
  let score = reply_pattern()
  let frames = 124017
  for route in [Pulse, Interval, Hybrid] {
    let player = () => Reply(score, route, edit=true)
    let single = play_reply(player(), frames, sizes=[1])
    let state = reply_state(single.player)
    assert_true(state.all(v => v.is_finite()))
    // An empty block cannot apply a reset waiting at its right edge.
    single.player.block(single.out, frames, frames, None, reset_at=frames)
    assert_eq(reply_state(single.player), state)
    for
      sizes in [
        [64],
        [128],
        [480],
        [31, 0, 512, 79, 1, 131],
        [47, 0, 1, 0, 1, 79],
      ] {
      let t = play_reply(player(), frames, sizes~)
      check_reply(single.log, t, "blocks \{repr(sizes)}")
      assert_eq(reply_state(t.player), state)
    }
    let at = 105317
    for sizes in [[at, 0, 31, 128], [128]] {
      let restarted = play_reply(player(), at + frames, sizes~, reset_at=at)
      check_reply(single.log, restarted, "reset \{repr(sizes)}", offset=at)
      assert_eq(reply_state(restarted.player), state)
    }
  }
}

///|
test "the dry clocks ignore monitor gain, order and passive recording" {
  let score = reply_pattern()
  let frames = 125017
  for route in [Pulse, Interval, Hybrid] {
    let x = play_reply(Reply(score, route, edit=true), frames)
    let state = reply_state(x.player)
    let reversed = play_reply(
      Reply(score, route, edit=true, reverse=true),
      frames,
    )
    assert_true(reversed.player.reverse && !x.player.reverse)
    check_reply(x.log, reversed, "reverse")
    assert_eq(reply_state(reversed.player), state)
    for gain in [0.0F, 0.37F] {
      let monitor = play_reply(
        Reply(score, route, edit=true, monitor=gain),
        frames,
      )
      check_reply(x.log, monitor, "monitor", gain~)
      assert_eq(reply_state(monitor.player), state)
      check_clock_audio(
        x.out[:],
        monitor.out[:],
        "audible monitor change",
        first=1,
      )
    }
    let live = Reply(score, route, edit=true)
    let out = FixedArray::make(frames, @float.not_a_number)
    for n in 0..<frames {
      let ra = live.a.part.rate
      let rb = live.b.part.rate
      live.block(out, n, n + 1, None)
      check_live_part(x.log.a.audio, live.a.part, n, ra, "A")
      check_live_part(x.log.b.audio, live.b.part, n, rb, "B")
      if n % 48 == 47 {
        let k = n / 48
        assert_eq(live.a.pulse, x.log.a.pulse[k])
        assert_eq(live.b.pulse, x.log.b.pulse[k])
        assert_eq(live.a.ear.interval_ms, x.log.a.interval[k])
        assert_eq(live.b.ear.interval_ms, x.log.b.interval[k])
      } else {
        assert_false(live.a.pulse || live.b.pulse)
      }
    }
    check_clock_audio(x.out[:], out[:], "no trace")
    assert_eq(reply_state(live), state)
  }
}
