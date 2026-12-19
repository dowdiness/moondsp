///|
/// Both lanes cross every sixteenth, including silent cells. Check the
/// quarter at the *read* frame, as well as the preceding phase integral.
fn check_quarters(t : ReplyTrace) -> Unit raise {
  for track in [t.a.audio, t.b.audio] {
    for beat in 0..<32 {
      let n = 24000 * beat
      assert_eq(track.cell[n], 4 * beat)
      assert_eq(track.phase[n + 23999], 48000.0)
    }
  }
}

///|
test "Lanterns keeps the beat while a stronger kick delays two offbeats" {
  let s = lanterns_score()
  for edit in [false, true] {
    let t = play_reply(Reply(s, Hybrid, edit~, anchor=true), GROOVE_FRAMES)
    check_quarters(t.log)
    let a = t.log.a.audio
    let b = t.log.b.audio
    assert_eq(a.hits().length(), 55)
    assert_eq(b.hits().length(), 59)
    assert_eq(a.cell[96000], 16)
    let bell = if edit { 103420 } else { 102036 }
    let drum = if edit { 108882 } else { 108285 }
    assert_eq(b.cell[bell], 17)
    assert_eq(a.cell[drum], 18)
    assert_true(b.velocity[bell] > 0 && a.velocity[drum] > 0)
  }
}

///|
test "the space between attacks carries a phrase across bars until a rest" {
  for pause in [false, true] {
    let s = if pause { break_score() } else { stones_score() }
    let x = play_reply(Reply(s, Interval, edit=false), GROOVE_FRAMES).log
    let y = play_reply(Reply(s, Interval, edit=true), GROOVE_FRAMES).log
    let (ma, _, _) = hit_shifts(x.a.audio, y.a.audio)
    let (mb, lo, _) = hit_shifts(x.b.audio, y.b.audio)
    assert_eq(lo, -3036)
    if pause {
      assert_eq((ma, mb), (2, 3))
      for (p, q) in [(x.a, y.a), (x.b, y.b)] {
        assert_eq(p.interval[3999], 0)
        assert_eq(q.interval[3999], 0)
        check_clock_audio(
          p.audio.dry[192000:],
          q.audio.dry[192000:],
          "bar 3 after the rest",
        )
      }
    } else {
      assert_eq((ma, mb), (8, 6))
      assert_eq(x.a.audio.cell[193452], 32)
      assert_eq(y.a.audio.cell[193320], 32)
    }
  }
}

///|
test "Signals keeps soft strokes audible while only accents call for a reply" {
  let score = signals_score()
  let x = play_reply(
      Reply(score, Pulse, edit=false, anchor=true, accents=true),
      GROOVE_FRAMES,
    ).log
  let y = play_reply(
      Reply(score, Pulse, edit=true, anchor=true, accents=true),
      GROOVE_FRAMES,
    ).log
  for t in [x, y] {
    check_quarters(t)
    for lane in [t.a, t.b] {
      let strikes = lane.audio.hits()
      let loud = [ for (_, n) in strikes if lane.audio.velocity[n] > 0.7F => n ]
      let heard = [ for k, fire in lane.pulse if fire => lane.audio.at[k] ]
      assert_eq(heard.length(), loud.length())
      assert_true(strikes.length() > 2 * loud.length())
      for i, n in heard {
        assert_true(n >= loud[i] && n < loud[i] + 240)
      }
    }
  }
  assert_true(x.a.audio.dry[96001] != 0.0F)
  assert_eq(x.b.audio.cell[102000], 17)
  assert_eq(y.b.audio.cell[104304], 17)
  assert_eq(x.a.audio.cell[108864], 18)
  assert_eq(y.a.audio.cell[109852], 18)
}

///|
test "Signals changes spacing without dropping the ghost notes" {
  let s = signals_score()
  for
    (accents, expected) in [
      (true, [9696, 12000, 12000, 14304]),
      (false, [11527, 12473, 11527, 12473]),
    ] {
    let d = Reply(s, Pulse, edit=true, anchor=true, accents~)
    let t = play_reply(d, 60000).log
    let hits = t.b.audio.hits()
    assert_eq(hits.map(hit => hit.0), [1, 3, 5, 7, 9])
    assert_eq([ for i in 1..<5 => hits[i].1 - hits[i - 1].1 ], expected)
    assert_eq(t.a.audio.hits().length(), 5)
  }
}

///|
/// Start both scores after a short silence, leaving the 1 kHz reads fixed.
fn touch_bar(
  route : ReplyRoute,
  level : Float,
  lead~ : Int32 = 0,
  frames~ : Int32 = 96000,
  sizes~ : Array[Int32] = [128],
) -> ReplyTake raise {
  let s = signals_score()
  s.a[0] = level
  let p = Reply(s, route, edit=false, anchor=true, accents=true)
  p.a.part.phase -= p.a.part.rate * lead.to_double()
  p.b.part.phase -= p.b.part.rate * lead.to_double()
  let t = play_reply(p, lead + frames, sizes~)
  let expected = reply_reference(
    s,
    route,
    lead + frames,
    lead~,
    edit=false,
    anchor=true,
    accents=true,
  )
  check_reply(expected, t, "opening velocity \{level} after \{lead} frames")
  t
}

///|
test "a small touch changes the pulse rhythm more than the level rhythm" {
  for
    (route, bell, drum) in [
      (FollowRms, 4, 0),
      (Pulse, 2304, 988),
      (Hybrid, 1109, 473),
    ] {
    let x = touch_bar(route, 0.60).log
    let y = touch_bar(route, 0.65).log
    let a = reply_changes(x.a, y.a)
    assert_eq(a.pulse, 239)
    assert_true(!x.a.pulse[4] && y.a.pulse[4])
    assert_eq(y.b.audio.hits()[0].1 - x.b.audio.hits()[0].1, bell)
    assert_eq(y.a.audio.hits()[1].1 - x.a.audio.hits()[1].1, drum)
  }
}

///|
test "longer metal tails move the level-driven strikes but only bend the pulse clock between hits" {
  let s = signals_score()
  for route in [Pulse, FollowRms] {
    let perform = (ring : Bool) => {
      let d = Reply(s, route, edit=true, anchor=true, accents=true, ring~)
      play_reply(d, GROOVE_FRAMES).log
    }
    let x = perform(false)
    let y = perform(true)
    let a = reply_changes(x.a, y.a)
    let b = reply_changes(x.b, y.b)
    assert_true(b.dry > 0 && b.rms >= b.dry)
    if route is Pulse {
      assert_eq(b.pulse, 258191)
      assert_eq(a.rate, b.pulse + 1)
      assert_eq(a.phase, a.rate)
      assert_eq(a.dry, -1)
      assert_eq(x.a.audio.hits(), y.a.audio.hits())
      assert_eq(x.b.audio.hits(), y.b.audio.hits())
    } else {
      assert_true(a.rate > b.rms && a.rate < b.pulse)
      assert_eq(hit_shifts(x.a.audio, y.a.audio), (30, 0, 416))
      assert_eq(hit_shifts(x.b.audio, y.b.audio), (28, 0, 6))
    }
  }
}

///|
/// Relative to the drum's first hit. Stop before the earliest possible bell.
fn opening_pulse(a : ReplyTrack, lead : Int32) -> Int32 {
  for k, n in a.audio.at {
    if n >= lead + 6000 {
      break
    }
    if a.pulse[k] {
      return n - lead
    }
  }
  -1
}

///|
/// All 48 placements of the very same stroke in a 1 kHz window. Compare
/// from the first strike, so the leading silence never counts as a reply.
test "the same near-threshold stroke can land between control reads" {
  for (level, count) in [(0.60F, 0), (0.65F, 40), (0.70F, 48)] {
    let mut heard = 0
    let base = touch_bar(Pulse, level, frames=14400).log
    for lead in 0..<48 {
      let take = touch_bar(Pulse, level, lead~, frames=14400)
      let t = take.log
      assert_eq(t.a.audio.hits()[0], (0, lead))
      check_clock_audio(
        base.a.audio.dry[:6000],
        t.a.audio.dry[lead:lead + 6000],
        "same drum after \{lead} frames",
      )
      let at = opening_pulse(t.a, lead)
      let bell = t.b.audio.hits()[0].1 - lead
      if at >= 0 {
        heard += 1
        assert_eq((at + lead) % 48, 47)
        assert_eq(bell, 8304)
      } else {
        assert_eq(bell, 6000)
      }
      if level == 0.65F {
        assert_eq(at == -1, lead >= 35 && lead <= 42)
        if lead == 34 || lead == 35 {
          assert_eq(t.a.audio.at[2], 143)
          assert_eq(t.a.audio.rms[2] > 0.19, lead == 34)
          assert_eq(at, if lead == 34 { 109 } else { -1 })
          assert_eq(
            t.a.audio.hits()[1].1 - lead,
            if lead == 34 {
              13858
            } else {
              12870
            },
          )
          let other = touch_bar(Pulse, level, lead~, frames=14400, sizes=[
            47, 0, 1, 73, 512,
          ])
          check_reply(t, other, "lead \{lead} with uneven blocks")
          assert_eq(reply_state(other.player), reply_state(take.player))
        }
      }
    }
    assert_eq(heard, count)
  }
}
