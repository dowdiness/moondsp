// The one-clock experiment in #394 / #671. All times are zero-based frames.
// See ../docs/development/2026-12-18-dsp-clock-replay.md.

///|
#derive(Eq, Debug)
priv enum ClockOp {
  Push
  Reset
}

///|
#derive(Eq, Debug)
priv struct CellClock {
  mut q : Double
  mut bump : Double
  mut cell : Double // floor(q) at the last read, before the advance
}

///|
fn CellClock::CellClock() -> CellClock {
  { q: 0.0, bump: 0.0, cell: 0.0, }
}

///|
fn CellClock::apply(self : CellClock, op : ClockOp) -> Unit {
  match op {
    Push => self.bump = 1.0
    Reset => {
      self.q = 0.0
      self.bump = 0.0
      self.cell = 0.0
    }
  }
}

///|
fn CellClock::tick(self : CellClock, cells_per_second : Double) -> Float {
  let { q, bump, .. } = self
  let cell = @math.floor(q)
  let p = q - cell
  // ADR-0027's scalar sine takes a single turn. The cell contains eight.
  let turns = 8.0 * p
  let sine = @trig.sine_of_turns(turns - @math.floor(turns))
  let y = Float::from_double(0.5 * sine * @math.exp(-8.0 * p))
  self.cell = cell
  self.q = q + cells_per_second * (1.0 + bump) / 48000.0
  self.bump = bump * 0.9999
  y
}

///|
/// Reset affects only the clock. The renderer keeps its cursor and trace.
priv struct ClockTake {
  clock : CellClock
  mut frame : Int32
  samples : FixedArray[Float]
  applied_frames : FixedArray[Int32]
  applied_ops : FixedArray[ClockOp]
  mut applied_count : Int32
  hits : FixedArray[Int32]
  mut hit_count : Int32
}

///|
fn ClockTake::ClockTake(frames~ : Int32, operations~ : Int32) -> ClockTake {
  {
    clock: CellClock(),
    frame: 0,
    samples: FixedArray::make(frames, @float.not_a_number),
    applied_frames: FixedArray::make(operations, -1),
    applied_ops: FixedArray::make(operations, Reset),
    applied_count: 0,
    hits: FixedArray::make(frames, -1),
    hit_count: 0,
  }
}

///|
/// Record the actual cursor, even when two identical triggers coincide.
fn ClockTake::apply(self : ClockTake, op : ClockOp) -> Unit {
  self.clock.apply(op)
  self.applied_frames[self.applied_count] = self.frame
  self.applied_ops[self.applied_count] = op
  self.applied_count += 1
}

///|
fn ClockTake::write_sample(self : ClockTake) -> Unit {
  let previous = self.clock.cell
  self.samples[self.frame] = self.clock.tick(8.0)
  if self.clock.cell != previous {
    self.hits[self.hit_count] = self.frame
    self.hit_count += 1
  }
  self.frame += 1
}

///|
/// Independent oracle: match each absolute frame against the input directly.
fn reference_take(
  frames : Int32,
  events : Array[(Int32, ClockOp)],
) -> ClockTake {
  let take = ClockTake(frames~, operations=events.length())
  for n in 0..<frames {
    for (at, op) in events {
      if at == n {
        take.apply(op)
      }
    }
    take.write_sample()
  }
  take
}

///|
/// Render [frame, end) from a time-ordered score. Each inner loop emits
/// only the uninterrupted samples before the next operation or block end.
fn ClockTake::block(
  self : ClockTake,
  events : Array[(Int32, ClockOp)],
  end : Int32,
) -> Unit {
  while self.applied_count < events.length() {
    let (at, op) = events[self.applied_count]
    if at >= end {
      break
    }
    while self.frame < at {
      self.write_sample()
    }
    self.apply(op)
  }
  while self.frame < end {
    self.write_sample()
  }
}

///|
fn partitioned_take(
  frames : Int32,
  events : Array[(Int32, ClockOp)],
  sizes : Array[Int32],
) -> ClockTake raise {
  guard sizes.all(n => n >= 0) && sizes.any(n => n > 0) else {
    fail("block sizes must be nonnegative and make progress")
  }
  // Validate once before rendering. Equal frames keep their input order.
  let mut earliest = 0
  for (at, _) in events {
    guard at >= earliest else {
      fail("expected event frame >= \{earliest}, got \{at}")
    }
    earliest = at
  }
  let take = ClockTake(frames~, operations=events.length())
  for i = 0; take.frame < frames; i = (i + 1) % sizes.length() {
    take.block(events, (take.frame + sizes[i]).min(frames))
  }
  take
}

///|
/// Materialize readable pairs only after rendering.
fn ClockTake::applied(self : ClockTake) -> Array[(Int32, ClockOp)] {
  [
    for i in 0..<self.applied_count => {
      (self.applied_frames[i], self.applied_ops[i])
    }
  ]
}

///|
/// Scan the whole output even on failure. Omit first to require bit-identical samples.
fn check_clock_audio(
  expected : ArrayView[Float],
  actual : ArrayView[Float],
  context : String,
  first? : Int32,
) -> Unit raise {
  if first is Some(n) {
    guard n >= 0 && n < expected.length() else {
      fail(
        "\{context} invalid first difference \{n} for \{expected.length()} samples",
      )
    }
  }
  guard actual.length() == expected.length() else {
    fail(
      "\{context} incomplete trace at frame \{actual.length().min(expected.length())}, expected \{expected.length()} samples, got \{actual.length()}, max abs error undefined",
    )
  }
  let mut mismatch : Int32? = None
  let mut peak = 0.0
  for i in 0..<expected.length() {
    let x = expected[i]
    let y = actual[i]
    guard x.is_finite() && y.is_finite() else {
      fail(
        "\{context} frame \{i}: expected \{x}, got \{y}, max abs error undefined (non-finite)",
      )
    }
    if x.reinterpret_as_uint() != y.reinterpret_as_uint() {
      if mismatch is None {
        mismatch = Some(i)
      }
      peak = peak.max((x.to_double() - y.to_double()).abs())
    }
  }
  let (n, reason) = match (first, mismatch) {
    (None, None) => return
    (Some(want), Some(got)) if want == got => return
    (None, Some(i)) =>
      (i, "expected identical samples, first difference at \{i}")
    (Some(i), None) =>
      (i, "expected first difference at \{i}, got identical samples")
    (Some(want), Some(got)) =>
      (got, "expected first difference at \{want}, got \{got}")
  }
  fail(
    "\{context} \{reason}, frame \{n}: expected \{expected[n]}, got \{actual[n]}, max abs error \{peak}",
  )
}

///|
fn check_clock_take(
  expected : ClockTake,
  actual : ClockTake,
  sizes : Array[Int32],
) -> Unit raise {
  let events = expected.applied()
  let applied = actual.applied()
  let context = "blocks \{repr(sizes)}, expected events \{repr(events)}, applied \{repr(applied)}"
  check_clock_audio(expected.samples[:], actual.samples[:], context)
  let context = "\{context}, max abs sample error 0"
  guard actual.frame == expected.frame else {
    fail("\{context}, expected cursor \{expected.frame}, got \{actual.frame}")
  }
  guard applied == events else { fail(context) }
  let hits = expected.hits[:expected.hit_count]
  let observed = actual.hits[:actual.hit_count]
  for i in 0..<expected.hit_count.max(actual.hit_count) {
    guard hits.get(i) == observed.get(i) else {
      fail(
        "\{context}, hit \{i}: expected frame \{repr(hits.get(i))}, got \{repr(observed.get(i))}",
      )
    }
  }
  guard actual.clock == expected.clock else {
    fail(
      "\{context}, after \{expected.frame} frames: expected \{repr(expected.clock)}, got \{repr(actual.clock)}",
    )
  }
}
