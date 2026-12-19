// #394. Classify paths at construction. The two recurrences below are
// ordinary sample code and never traverse the dependency relation.

///|
priv enum ReturnPath {
  Wire
  StatefulDry // e.g. a one-pole with nonzero gain on the current input
  Delay(Int32, Float) // fixed samples, value before the first write
}

///|
priv suberror ReturnError {
  InvalidPath
  InstantaneousCycle
}

///|
priv struct SampleHistory {
  cells : FixedArray[Float]
  initial : Float
  mut index : Int32
}

///|
/// A path is (producer, consumer, transfer). Remove strictly past reads,
/// then peel vertices with no outstanding current-frame inputs. Each
/// positive delay owns a separate history, in declaration order.
fn checked_histories(
  vertices : Int32,
  paths : Array[(Int32, Int32, ReturnPath)],
) -> Array[SampleHistory] raise ReturnError {
  guard vertices > 0 else { raise InvalidPath }
  let incoming = FixedArray::make(vertices, 0)
  let now = []
  let past = []
  for (src, dst, path) in paths {
    guard src >= 0 && src < vertices && dst >= 0 && dst < vertices else {
      raise InvalidPath
    }
    match path {
      Wire | StatefulDry => ()
      Delay(length, initial) => {
        guard length >= 0 && initial.is_finite() else { raise InvalidPath }
        if length > 0 {
          past.push((length, initial))
          continue
        }
      }
    }
    now.push((src, dst))
    incoming[dst] += 1
  }
  for _ in 0..<vertices {
    let mut ready = -1
    for i, degree in incoming {
      if degree == 0 {
        ready = i
        break
      }
    }
    guard ready >= 0 else { raise InstantaneousCycle }
    incoming[ready] = -1
    for (src, dst) in now {
      if src == ready {
        incoming[dst] -= 1
      }
    }
  }
  past.map(pair => {
    let (length, initial) = pair
    { cells: FixedArray::make(length, initial), initial, index: 0, }
  })
}

///|
test "a negative lag or a non-finite seed cannot provide initialized history" {
  for (lag, seed) in [(-1, 0.0F), (1, @float.not_a_number)] {
    ignore(checked_histories(1, [(0, 0, Delay(lag, seed))])) catch {
      InvalidPath => continue
      other => raise other
    }
    fail("accepted delay \{lag} initialized to \{seed}")
  }
}

///|
fn SampleHistory::read(self : SampleHistory) -> Float {
  self.cells[self.index]
}

///|
fn SampleHistory::write(self : SampleHistory, value : Float) -> Unit {
  self.cells[self.index] = value
  self.index = (self.index + 1) % self.cells.length()
}

///|
fn SampleHistory::reset(self : SampleHistory) -> Unit {
  self.cells.fill(self.initial)
  self.index = 0
}

///|
fn has_instantaneous_cycle(
  vertices : Int32,
  paths : Array[(Int32, Int32, ReturnPath)],
) -> Bool raise ReturnError {
  try {
    ignore(checked_histories(vertices, paths))
    false
  } catch {
    InstantaneousCycle => true
    other => raise other
  }
}

///|
test "every feedback cycle needs a past read, including dry bypasses in a delayed component" {
  let past = Delay(1, 0.0)
  let zero = Delay(0, 0.0)
  assert_false(has_instantaneous_cycle(3, [(2, 0, zero), (0, 1, StatefulDry)]))
  assert_false(has_instantaneous_cycle(2, [(0, 1, Wire), (1, 0, past)]))
  assert_true(has_instantaneous_cycle(1, [(0, 0, Wire)]))
  assert_true(has_instantaneous_cycle(1, [(0, 0, StatefulDry)]))
  assert_true(has_instantaneous_cycle(2, [(0, 1, Wire), (1, 0, Wire)]))
  assert_true(has_instantaneous_cycle(2, [(0, 1, zero), (1, 0, zero)]))
  // All three vertices are mutually reachable. The 1 <-> 2 loop is dry.
  assert_true(
    has_instantaneous_cycle(3, [
      (0, 1, past),
      (1, 0, Wire),
      (1, 2, Wire),
      (2, 1, Wire),
    ]),
  )
  assert_true(
    has_instantaneous_cycle(2, [(0, 1, past), (0, 1, StatefulDry), (1, 0, Wire)]),
  )
}

///|
test "all three-vertex dependency patterns agree with explicit cycles of length one to three" {
  // Independently mark current edges while decoding each base-three word.
  let current = FixedArray::make(9, false)
  for word in 0..<19683 {
    let paths = []
    let mut code = word
    for i in 0..<9 {
      let digit = code % 3
      code /= 3
      current[i] = digit == 1
      if digit != 0 {
        let path : ReturnPath = if digit == 1 { Wire } else { Delay(1, 0.0) }
        paths.push((i / 3, i % 3, path))
      }
    }
    let cycle = current[0] ||
      current[4] ||
      current[8] ||
      (current[1] && current[3]) ||
      (current[2] && current[6]) ||
      (current[5] && current[7]) ||
      (current[1] && current[5] && current[6]) ||
      (current[2] && current[7] && current[3])
    let actual = has_instantaneous_cycle(3, paths)
    guard actual == cycle else {
      fail(
        "dependency word \{word}: expected instantaneous cycle \{cycle}, got \{actual}",
      )
    }
  }
}

///|
test "an explicit return reads exactly the declared history without an extra tap" {
  for lag in [1, 2, 3] {
    let h = checked_histories(1, [(0, 0, Delay(lag, 0.0))])[0]
    let expected = FixedArray::make(16, 0.0F)
    let actual = FixedArray::make(16, @float.not_a_number)
    for n in 0..<16 {
      let old = if n < lag { 0.0F } else { expected[n - lag] }
      expected[n] = 1.0F + 0.5F * old
      actual[n] = 1.0F + 0.5F * h.read()
      h.write(actual[n])
    }
    check_clock_audio(
      expected[:],
      actual[:],
      "explicit lag \{lag}, input 1, single frames",
    )
  }
}

///|
test "mutual feedback reads both old histories before either write and resets mid-block" {
  let x : FixedArray[Float] = [1, 0, -1, 0, 0.25, -0.5, 1, 0, 0, 0, -1, 0, 0]
  let reset = 5
  let frames = x.length()
  let a = FixedArray::make(frames, 0.0F)
  let b = FixedArray::make(frames, 0.0F)
  for n in 0..<frames {
    let age = if n < reset { n } else { n - reset }
    a[n] = x[n] + 0.5F * (if age < 2 { -0.5F } else { b[n - 2] })
    b[n] = x[n] - 0.25F * (if age < 1 { 1.0F } else { a[n - 1] })
  }
  for
    blocks in [
      Array::make(frames, 1),
      [frames],
      [0, 1, 4, 0, 1, 3, 4],
      [3, 4, 0, 2, 4],
    ] {
    let taps = checked_histories(2, [
      (0, 1, Delay(1, 1.0)),
      (1, 0, Delay(2, -0.5)),
    ])
    let left = taps[0]
    let right = taps[1]
    let u = FixedArray::make(frames, @float.not_a_number)
    let v = FixedArray::make(frames, @float.not_a_number)
    let mut n = 0
    for size in blocks {
      for _ in 0..<size {
        if n == reset {
          left.reset()
          right.reset()
        }
        u[n] = x[n] + 0.5F * right.read()
        v[n] = x[n] - 0.25F * left.read()
        left.write(u[n])
        right.write(v[n])
        n += 1
      }
    }
    let context = "input \{repr(x)}, reset \{reset}, blocks \{repr(blocks)}"
    check_clock_audio(a[:], u[:], "A \{context}")
    check_clock_audio(b[:], v[:], "B \{context}")
  }
}
