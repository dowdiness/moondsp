// #394. Two distinct input streams, fixed output ports, and an optional
// second reader of the left output. All operations address the left line.

///|
priv struct BranchProbe {
  x : FixedArray[Float]
  y : FixedArray[Float]
  ops : Array[(Int32, BranchOp)]
  blocks : Array[Int32]
  right_first : Bool
  left : FixedArray[Float]
  right : FixedArray[Float]
  recording : FixedArray[Float]
  consumed : FixedArray[Int32]
}

///|
fn BranchProbe::BranchProbe(
  x : FixedArray[Float],
  y : FixedArray[Float],
  ops : Array[(Int32, BranchOp)],
  blocks : Array[Int32],
  right_first~ : Bool = false,
  record~ : Bool = false,
) -> BranchProbe {
  let frames = x.length()
  let recorded = if record { frames } else { 0 }
  {
    x,
    y,
    ops,
    blocks,
    right_first,
    left: FixedArray::make(frames, @float.not_a_number),
    right: FixedArray::make(frames, @float.not_a_number),
    recording: FixedArray::make(recorded, @float.not_a_number),
    consumed: FixedArray::make(blocks.length(), -1),
  }
}

///|
fn render_branches(p : BranchProbe) -> Unit raise {
  let left = delay_line(1, 1, feedback=0.5)
  let right = delay_line(1, 1, feedback=0.5)
  render_pair(p, left, right)
}

///|
fn render_pair(
  p : BranchProbe,
  left : @dsp.DelayLine,
  right : @dsp.DelayLine,
) -> Unit {
  let mut mode = Play
  let mut n = 0
  let mut next = 0
  for block, size in p.blocks {
    let end = (n + size).min(p.x.length())
    while n < end {
      while next < p.ops.length() && p.ops[next].0 == n {
        match p.ops[next].1 {
          Set(m) => mode = m
          Reset => left.reset()
        }
        next += 1
      }
      if p.right_first {
        p.right[n] = right.tick(p.y[n])
      }
      let sample = match mode {
        Play => left.tick(p.x[n])
        Mute => {
          ignore(left.tick(p.x[n]))
          0.0F
        }
        Freeze => 0.0F
      }
      p.left[n] = sample
      if p.recording.length() != 0 {
        p.recording[n] = sample
      }
      if !p.right_first {
        p.right[n] = right.tick(p.y[n])
      }
      n += 1
    }
    p.consumed[block] = next
  }
}

///|
fn BranchProbe::context(self : BranchProbe) -> String {
  "left \{repr(self.x)} right \{repr(self.y)} ops \{repr(self.ops)} blocks \{repr(self.blocks)} right first \{self.right_first} record \{self.recording.length() != 0}"
}

///|
fn BranchProbe::check_sample(
  self : BranchProbe,
  n : Int32,
  port : String,
  expected : Float,
  actual : Float,
) -> Unit raise {
  guard expected.is_finite() &&
    expected.reinterpret_as_uint() == actual.reinterpret_as_uint() else {
    fail(
      "\{self.context()} frame \{n} \{port}: expected \{expected}, got \{actual}",
    )
  }
}

///|
/// #395 can supply a whole renderer. No candidate sees the oracle's
/// samples or has to expose its state representation.
fn BranchProbe::check(
  self : BranchProbe,
  render~ : (BranchProbe) -> Unit raise = render_branches,
) -> Unit raise {
  let { x, y, ops, blocks, .. } = self
  let frames = x.length()
  assert_eq(y.length(), frames)
  assert_true(blocks.all(size => size >= 0))
  let mut earliest = 0
  for (at, _) in ops {
    assert_true(at >= earliest)
    earliest = at
  }
  let expected_left = echo_trace(x, ops~)
  let expected_right = echo_trace(y)
  // A candidate must write every slot even when the probe is reused.
  self.left.fill(@float.not_a_number)
  self.right.fill(@float.not_a_number)
  self.recording.fill(@float.not_a_number)
  self.consumed.fill(-1)
  render(self)
  let mut start = 0
  for i, size in blocks {
    let end = (start + size).min(frames)
    for n in start..<end {
      self.check_sample(n, "left", expected_left[n], self.left[n])
      self.check_sample(n, "right", expected_right[n], self.right[n])
      if self.recording.length() != 0 {
        self.check_sample(n, "recording", expected_left[n], self.recording[n])
      }
    }
    let count = ops.filter(e => e.0 < end).length()
    guard self.consumed[i] == count else {
      fail(
        "\{self.context()} block \{i} ending at \{end}: expected \{count} operations, got \{self.consumed[i]}",
      )
    }
    start = end
  }
  assert_eq(start, frames)
}

///|
test "a reused probe rejects renderers that leave any trace unwritten" {
  let p = BranchProbe([1.0, 0.0], [0.0, 1.0], [], [1, 1], record=true)
  // Redirect one destination at a time so all other writes still reach p.
  let incomplete : Array[(String, (BranchProbe) -> Unit raise)] = [
    ("all traces", _ => ()),
    ("left", q => render_branches({ ..q, left: [0.0, 0.0], })),
    ("right", q => render_branches({ ..q, right: [0.0, 0.0], })),
    ("recording", q => render_branches({ ..q, recording: [], })),
    ("operation counts", q => render_branches({ ..q, consumed: [0, 0], })),
  ]
  for (missing, render) in incomplete {
    p.check()
    p.check(render~) catch {
      _ => continue
    }
    fail("reused probe accepted a renderer missing \{missing}")
  }
}

///|
test "mute at frame zero survives reset and admits the reset frame's input" {
  let p = BranchProbe(
    [1.0, -1.0, 0.0, 0.0],
    [0.0, 0.0, 0.0, 0.0],
    [(0, Set(Mute)), (1, Reset), (3, Set(Play))],
    [0, 1, 1, 0, 2],
  )..check()
  check_clock_audio([0.0, 0.0, 0.0, -0.5], p.left[:], p.context())
}

///|
test "one impulse distinguishes output mute, frozen history and reset before frame one" {
  let x : FixedArray[Float] = [1.0, 0.0, 0.0, 0.0, 0.0, 0.0]
  let silence : FixedArray[Float] = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
  let mute : Array[(Int32, BranchOp)] = [(1, Set(Mute)), (3, Set(Play))]
  let freeze : Array[(Int32, BranchOp)] = [(1, Set(Freeze)), (3, Set(Play))]
  let reset : Array[(Int32, BranchOp)] = [
    (1, Reset),
    (1, Set(Mute)),
    (3, Set(Play)),
  ]
  let decayed : FixedArray[Float] = [0.0, 0.0, 0.0, 0.25, 0.125, 0.0625]
  let held : FixedArray[Float] = [0.0, 0.0, 0.0, 1.0, 0.5, 0.25]
  let cases : Array[(Array[(Int32, BranchOp)], FixedArray[Float])] = [
    (mute, decayed),
    (freeze, held),
    (reset, silence),
    // All commands precede the read. The last mode at frame 1 wins.
    ([(1, Set(Freeze)), (1, Set(Mute)), (3, Set(Play))], decayed),
    ([(1, Set(Mute)), (1, Set(Freeze)), (3, Set(Play))], held),
  ]
  for (ops, expected) in cases {
    let p = BranchProbe(x, silence, ops, [1, 0, 2, 0, 4])..check()
    check_clock_audio(expected[:], p.left[:], p.context())
  }
  // Replacing the muted input by zero would reproduce the first row.
  let struck : FixedArray[Float] = [1.0, 0.0, -1.0, 0.0, 0.0, 0.0]
  let p = BranchProbe(struck, silence, mute, [6])..check()
  check_clock_audio(
    [0.0, 0.0, 0.0, -0.75, -0.375, -0.1875],
    p.left[:],
    p.context(),
  )
  // Reset clears the pending 1 but does not unfreeze the line to admit -1.
  let stopped = BranchProbe(
    struck,
    silence,
    [(1, Set(Freeze)), (2, Reset), (3, Set(Play))],
    [1, 1, 0, 1, 4],
  )..check()
  check_clock_audio(silence[:], stopped.left[:], stopped.context())
}

///|
test "parallel evaluation order preserves both ports and a left reset leaves the right ringing" {
  let streams = composition_inputs()
  let ops : Array[(Int32, BranchOp)] = [(2, Reset)]
  for x in streams {
    for y in streams {
      let lr = BranchProbe(x, y, ops, [7])..check()
      let rl = BranchProbe(x, y, ops, [7], right_first=true)..check()
      check_clock_audio(lr.left[:], rl.left[:], "\{rl.context()} left")
      check_clock_audio(lr.right[:], rl.right[:], "\{rl.context()} right")
    }
  }
}

///|
test "fanout records one result while ticking an alias consumes the next sample" {
  let pulse : FixedArray[Float] = [1.0, 0.0]
  let shared = BranchProbe(pulse, [0.0, 0.0], [], [2], record=true)..check()
  check_clock_audio([0.0, 1.0], shared.left[:], shared.context())
  check_clock_audio([0.0, 1.0], shared.recording[:], shared.context())
  // Using the same line twice makes the evaluation order observable.
  for right_first in [false, true] {
    let line = delay_line(1, 1, feedback=0.5)
    let p = BranchProbe([1.0], [1.0], [], [1], right_first~)
    render_pair(p, line, line)
    p.check_sample(0, "left", if right_first { 1.0 } else { 0.0 }, p.left[0])
    p.check_sample(0, "right", if right_first { 0.0 } else { 1.0 }, p.right[0])
    p.check_sample(1, "continuation tick(0)", 1.5, line.tick(0.0))
  }
  for x in composition_inputs() {
    let bare = BranchProbe(x, x, [], [7])..check()
    let tapped = BranchProbe(x, x, [], [7], record=true)..check()
    check_clock_audio(bare.left[:], tapped.left[:], tapped.context())
    check_clock_audio(bare.left[:], tapped.recording[:], tapped.context())
  }
}

///|
test "mode changes and reset survive empty blocks, uneven partitions and a short final block" {
  let modes = [Play, Mute, Freeze]
  let schedules = [
    [1, 1, 1, 1, 1, 1, 1],
    [7],
    [0, 1, 0, 1, 0, 1, 0, 2, 4],
    [2, 3, 0, 5],
  ]
  let streams = composition_inputs()
  for i, x in streams {
    let y = streams[streams.length() - 1 - i]
    for a in modes {
      for b in modes {
        for reset in [false, true] {
          let ops : Array[(Int32, BranchOp)] = [(1, Set(a)), (2, Set(b))]
          if reset {
            ops.push((2, Reset))
          }
          ops.push((3, Set(Play)))
          ops.push((7, Reset)) // just outside the half-open take
          for blocks in schedules {
            BranchProbe(x, y, ops, blocks, record=true).check()
          }
        }
      }
    }
  }
}
