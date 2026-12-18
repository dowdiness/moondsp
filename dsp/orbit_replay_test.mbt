// These comparisons run after rendering. Keep the first differing voice,
// absolute frame and block schedule visible even on long takes.

///|
const ORBIT_FRAMES : Int32 = 48017 // one second plus a partial window

///|
fn OrbitTake::operations(self : OrbitTake) -> Array[(Int32, ClockOp)] {
  [
    for i in 0..<self.applied => (self.applied_frames[i], self.applied_ops[i])
  ]
}

///|
fn check_orbit_trace(
  expected : OrbitTake,
  actual : OrbitTake,
  context : String,
  offset~ : Int32 = 0,
) -> Unit raise {
  guard actual.frame == expected.frame + offset else {
    fail(
      "\{context} expected end \{expected.frame + offset}, got \{actual.frame}",
    )
  }
  // A fresh take compared with a reset suffix has a different score.
  if offset == 0 {
    let wanted = expected.operations()
    let applied = actual.operations()
    for k in 0..<wanted.length().max(applied.length()) {
      guard wanted.get(k) == applied.get(k) else {
        fail(
          "\{context} operation \{k} (frame, op): expected \{repr(wanted.get(k))}, got \{repr(applied.get(k))}",
        )
      }
    }
  }
  for n in 0..<expected.frame {
    let at = offset + n
    for i in 0..<3 {
      let a = expected.voices[i]
      let b = actual.voices[i]
      guard a.rates[n].is_finite() && a.rates[n] == b.rates[at] else {
        fail(
          "\{context} frame \{at} voice \{i} rate: expected \{a.rates[n]}, got \{b.rates[at]}",
        )
      }
      guard a.bumps[n].is_finite() && a.bumps[n] == b.bumps[at] else {
        fail(
          "\{context} frame \{at} voice \{i} bump: expected \{a.bumps[n]}, got \{b.bumps[at]}",
        )
      }
      guard a.dry[n].is_finite() &&
        a.dry[n].reinterpret_as_uint() == b.dry[at].reinterpret_as_uint() else {
        fail(
          "\{context} frame \{at} voice \{i} dry: expected \{a.dry[n]}, got \{b.dry[at]}",
        )
      }
      guard a.phases[n].is_finite() && a.phases[n] == b.phases[at] else {
        fail(
          "\{context} frame \{at} voice \{i} q after tick: expected \{a.phases[n]}, got \{b.phases[at]}",
        )
      }
      guard a.hits[n] == b.hits[at] else {
        fail(
          "\{context} frame \{at} voice \{i} hit: expected \{a.hits[n]}, got \{b.hits[at]}",
        )
      }
    }
  }
  let end = actual.frame
  guard expected.filled == actual.filled else {
    fail(
      "\{context} end \{end} window: expected \{expected.filled}, got \{actual.filled}",
    )
  }
  for i in 0..<3 {
    let a = expected.voices[i]
    let b = actual.voices[i]
    guard a.rate.is_finite() &&
      a.rate == b.rate &&
      a.sum.is_finite() &&
      a.sum == b.sum else {
      fail(
        "\{context} end \{end} voice \{i} rate/sum: expected \{a.rate}/\{a.sum}, got \{b.rate}/\{b.sum}",
      )
    }
    let clock = a.clock
    guard clock.q.is_finite() &&
      clock.cell.is_finite() &&
      clock.bump.is_finite() &&
      clock == b.clock else {
      fail(
        "\{context} end \{end} voice \{i}: expected \{repr(clock)}, got \{repr(b.clock)}",
      )
    }
  }
}

///|
/// #395 supplies a renderer once per schedule. The candidate gets a fresh
/// take with all buffers allocated, never the reference trace.
fn check_orbit_partitions(
  frames : Int32,
  events : Array[(Int32, ClockOp)],
  wiring~ : OrbitWiring = Ring,
  render~ : (OrbitTake, Array[Int32]) -> Unit raise = render_orbit,
) -> OrbitTake raise {
  let expected = reference_orbit(frames, events, wiring)
  assert_eq(expected.operations(), events.filter(e => e.0 < frames))
  let schedules = [
    [1],
    [64],
    [128],
    [480],
    [31, 512, 79, 1, 131],
    [47, 0, 1, 0, 1, 79],
  ]
  for sizes in schedules {
    let actual = OrbitTake(frames, events, wiring~)
    render(actual, sizes)
    let context = "\{repr(wiring)} blocks \{repr(sizes)} events \{repr(events)}"
    check_orbit_trace(expected, actual, context)
    check_clock_audio(
      expected.monitor[:],
      actual.monitor[:],
      "\{context} voice 1 monitor",
    )
  }
  expected
}

///|
/// Reconstruct the advances independently of the trace writer. A push
/// changes the multiplier, never the inbound rate. No resets in this check.
fn check_orbit_advances(take : OrbitTake, push? : Int32) -> Unit raise {
  for i in 0..<3 {
    let voice = take.voices[i]
    let clock = CellClock()
    let mut q = 0.0
    let mut bump = 0.0
    let mut cell = 0.0
    for n in 0..<take.frame {
      if i == 0 && push is Some(at) && at == n {
        bump = 1.0
        clock.apply(Push)
      }
      // Both renderers use OrbitVoice::advance. Check the signed sample
      // directly because rectifying it would leave the feedback unchanged.
      let dry = clock.tick(voice.rates[n])
      guard dry.is_finite() &&
        dry.reinterpret_as_uint() == voice.dry[n].reinterpret_as_uint() else {
        fail(
          "push \{repr(push)} frame \{n} voice \{i} dry: expected \{dry}, got \{voice.dry[n]}",
        )
      }
      let current = @math.floor(q)
      let hit = current != cell
      q += voice.rates[n] * (1.0 + bump) / 48000.0
      guard voice.bumps[n] == bump &&
        voice.phases[n] == q &&
        voice.hits[n] == hit else {
        fail(
          "push \{repr(push)} frame \{n} voice \{i} expected bump/q/hit \{bump}/\{q}/\{hit}, got \{voice.bumps[n]}/\{voice.phases[n]}/\{voice.hits[n]}",
        )
      }
      bump *= 0.9999
      cell = current
    }
  }
}

///|
fn[T : Eq + Debug] check_orbit_change(
  a : FixedArray[T],
  b : FixedArray[T],
  context : String,
  first? : Int32,
) -> Unit raise {
  for n in 0..<a.length() {
    if a[n] != b[n] {
      guard first == Some(n) else {
        fail(
          "\{context} expected first change \{repr(first)}, got frame \{n}: \{repr(a[n])} vs \{repr(b[n])}",
        )
      }
      return
    }
  }
  if first is Some(n) {
    fail("\{context} expected change at frame \{n}, both traces stayed equal")
  }
}

///|
test "a push crosses the three dry observations before the held rate returns" {
  let plain = check_orbit_partitions(ORBIT_FRAMES, [])
  check_orbit_advances(plain)
  assert_eq(plain.filled, 17)
  for i in 0..<3 {
    let hits = [ for n in 0..<plain.frame if plain.voices[i].hits[n] => n ]
    assert_true(hits.length() >= 2)
    assert_eq(hits[0], [5967, 5308, 6802][i])
  }
  let p46 = check_orbit_partitions(ORBIT_FRAMES, [(46, Push)])
  let p47 = check_orbit_partitions(ORBIT_FRAMES, [(47, Push)])
  let p48 = check_orbit_partitions(ORBIT_FRAMES, [(48, Push)])
  check_orbit_advances(p46, push=46)
  check_orbit_advances(p47, push=47)
  check_orbit_advances(p48, push=48)
  // Frames are in bass, metal, drum order. The final two rows compare
  // consecutive pushes directly. None means no differing hit in this take.
  let early = [144, 48, 96]
  let late = [192, 96, 144]
  let hits46 = [Some(3219), Some(5305), Some(6801)]
  let hits47 = [Some(3220), Some(5305), Some(6801)]
  for
    (a, b, at, rates, dry, hits) in [
      (plain, p46, 46, early, [47, 49, 103], hits46),
      (plain, p47, 47, late, [48, 97, 145], hits47),
      (plain, p48, 48, late, [49, 97, 145], hits47),
      (p46, p47, 46, early, [47, 49, 103], [Some(3219), None, None]),
      (p47, p48, 47, late, [48, 97, 148], [None, None, None]),
    ] {
    for i in 0..<3 {
      let x = a.voices[i]
      let y = b.voices[i]
      let label = "\{repr(a.events)} vs \{repr(b.events)} voice \{i}"
      let phase = if i == 0 { at } else { rates[i] }
      check_orbit_change(x.rates, y.rates, "\{label} rate", first=rates[i])
      check_orbit_change(x.phases, y.phases, "\{label} phase", first=phase)
      check_clock_audio(x.dry[:], y.dry[:], "\{label} dry", first=dry[i])
      let first = hits[i]
      check_orbit_change(x.hits, y.hits, "\{label} hit", first?)
    }
  }
}

///|
test "zero gain isolates the push and cutting only drum to bass preserves both forward links" {
  for wiring in [Uncoupled, NoReturn] {
    let plain = check_orbit_partitions(14417, [], wiring~)
    for at in [46, 47, 48] {
      let pushed = check_orbit_partitions(14417, [(at, Push)], wiring~)
      let context = "\{repr(wiring)} push \{at}"
      let bass = pushed.voices[0]
      check_clock_audio(
        plain.voices[0].dry[:],
        bass.dry[:],
        context,
        first=at + 1,
      )
      check_orbit_change(
        plain.voices[0].rates,
        bass.rates,
        "\{context} bass rate",
      )
      for n in 0..<pushed.frame {
        assert_eq(bass.rates[n], 8.0)
      }
      for i in 1..<3 {
        let a = plain.voices[i]
        let b = pushed.voices[i]
        let label = "\{context} voice \{i}"
        if wiring is Uncoupled {
          check_orbit_change(a.rates, b.rates, "\{label} rate")
          check_orbit_change(a.phases, b.phases, "\{label} phase")
          check_orbit_change(a.hits, b.hits, "\{label} hit")
          check_clock_audio(a.dry[:], b.dry[:], label)
          assert_eq(a.clock, b.clock)
          for n in 0..<pushed.frame {
            assert_eq(b.rates[n], b.base)
          }
        } else {
          let rate = (if at == 46 { 48 } else { 96 }) + (i - 1) * 48
          let first = if at == 46 && i == 2 { 103 } else { rate + 1 }
          check_orbit_change(a.rates, b.rates, "\{label} rate", first=rate)
          check_clock_audio(a.dry[:], b.dry[:], label, first~)
        }
      }
    }
  }
}

///|
fn check_orbit_monitors(
  events : Array[(Int32, ClockOp)],
  render~ : (OrbitTake, Array[Int32]) -> Unit raise = render_orbit,
) -> Unit raise {
  let frames = ORBIT_FRAMES
  let sizes = [31, 512, 79, 1, 131]
  let plain = OrbitTake(frames, events)
  assert_eq(plain.order, [0, 1, 2])
  render(plain, sizes)
  assert_eq(plain.operations(), events.filter(e => e.0 < frames))
  let metal = plain.voices[1]
  check_clock_audio(metal.dry[:], plain.monitor[:], "metal monitor")
  assert_true(plain.monitor.any(sample => sample != 0.0F))
  for
    (reverse, muted, record) in [
      (true, false, false),
      (false, true, false),
      (false, false, true),
      (true, true, true),
    ] {
    let take = OrbitTake(frames, events, reverse~, muted~, record~)
    assert_eq(take.order, if reverse { plain.order.rev() } else { plain.order })
    render(take, sizes)
    let label = "events \{repr(events)} blocks \{repr(sizes)} reverse \{reverse} muted \{muted} record \{record}"
    check_orbit_trace(plain, take, label)
    if muted {
      for n in 0..<frames {
        guard take.monitor[n] == 0.0F else {
          fail(
            "\{label} frame \{n} voice 1 monitor: expected silence, got \{take.monitor[n]}",
          )
        }
      }
    } else {
      check_clock_audio(plain.monitor[:], take.monitor[:], label)
    }
    if record {
      check_clock_audio(metal.dry[:], take.recording[:], "\{label} recording")
    } else {
      assert_eq(take.recording.length(), 0)
    }
  }
}

///|
test "reverse observations, muted metal and passive recording preserve the dry ring" {
  check_orbit_monitors([])
  check_orbit_monitors([(1, Reset)])
  for at in [46, 47, 48] {
    check_orbit_monitors([(at, Push)])
  }
}

///|
test "empty blocks at 47 and 48 consume nothing and a completed window survives the boundary" {
  let events : Array[(Int32, ClockOp)] = [
    (47, Push),
    (48, Push),
    (48, Push),
    (51, Reset),
  ]
  let take = OrbitTake(51, events)
  for end in [47, 48, 49, 51] {
    take.block(end)
    let prefix = reference_orbit(end, events, Ring)
    check_orbit_trace(prefix, take, "block ending at \{end}")
    take.block(end)
    check_orbit_trace(prefix, take, "empty block at \{end}")
  }
  check_orbit_trace(check_orbit_partitions(51, events), take, "47/48 boundary")
  assert_eq(take.filled, 3)
}

///|
test "reset starts a fresh window at its own frame and respects same-frame push order" {
  let start = 7013 // five samples into the window, after all three have hit
  let length = 14417
  for ops in [[ClockOp::Reset], [Push, Reset], [Reset, Push]] {
    let events : Array[(Int32, ClockOp)] = [(46, Push)]
    for op in ops {
      events.push((start, op))
    }
    events.push((start + 96, Push))
    let replay = check_orbit_partitions(start + length, events)
    let pushed = ops is [Reset, Push]
    let relative : Array[(Int32, ClockOp)] = if pushed {
      [(0, Push), (96, Push)]
    } else {
      [(96, Push)]
    }
    let fresh = reference_orbit(length, relative, Ring)
    check_orbit_trace(fresh, replay, "reset \{repr(ops)}", offset=start)
    let bass = replay.voices[0]
    assert_eq(bass.dry[start], 0.0F)
    assert_eq(bass.phases[start], (if pushed { 16.0 } else { 8.0 }) / 48000.0)
    assert_eq(replay.voices[1].rates[start + 47], 9.0)
    assert_true(replay.voices[1].rates[start + 48] > 9.0)
    assert_eq(replay.filled, 17)
  }
}
