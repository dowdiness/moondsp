// #395. The score keeps a handle to the instance it pushes. A passive tape
// belongs to the take and keeps its absolute cursor through instrument resets.

///|
impl TrialStage for CellClock with fn tick(self, rate) {
  self.tick(rate.to_double())
}

///|
impl TrialStage for CellClock with fn reset(self) {
  self.apply(Reset)
}

///|
priv struct Tape {
  samples : FixedArray[Float]
  mut frame : Int32
}

///|
fn Tape::Tape(frames : Int32) -> Tape {
  { samples: FixedArray::make(frames, @float.not_a_number), frame: 0, }
}

///|
impl TrialStage for Tape with fn tick(self, sample) {
  self.samples[self.frame] = sample
  self.frame += 1
  sample
}

///|
impl TrialStage for Tape with fn reset(_self) {
  ()
}

///|
priv struct DirectClock {
  clock : CellClock
  tape : Tape
}

///|
impl TrialStage for DirectClock with fn tick(self, rate) {
  let sample = self.clock.tick(rate.to_double())
  TrialStage::tick(self.tape, sample)
}

///|
impl TrialStage for DirectClock with fn reset(self) {
  self.clock.apply(Reset)
}

///|
fn[T : TrialStage] check_taped_clock(
  make : (CellClock, Tape) -> T,
) -> Unit raise {
  fn render(
    frames : Int32,
    events : Array[(Int32, ClockOp)],
    sizes : Array[Int32],
  ) -> ClockTake raise {
    let take = ClockTake(frames~, operations=events.length())
    let tape = Tape(frames)
    let voice = make(take.clock, tape)
    for i = 0; take.frame < frames; i = (i + 1) % sizes.length() {
      let end = (take.frame + sizes[i]).min(frames)
      for n in take.frame..<end {
        while take.applied_count < events.length() &&
              events[take.applied_count].0 == n {
          let op = events[take.applied_count].1
          match op {
            Push => take.clock.apply(Push)
            Reset => voice.reset()
          }
          take.applied_frames[take.applied_count] = n
          take.applied_ops[take.applied_count] = op
          take.applied_count += 1
        }
        let old = take.clock.cell
        take.samples[n] = voice.tick(8.0)
        if take.clock.cell != old {
          take.hits[take.hit_count] = n
          take.hit_count += 1
        }
      }
      take.frame = end
    }
    assert_eq(tape.frame, frames)
    check_clock_audio(
      take.samples[:],
      tape.samples[:],
      "tape \{repr(events)}, blocks \{repr(sizes)}",
    )
    take
  }

  for score in [[], [(PUSH_A, Push)], [(PUSH_B, Push)]] {
    ignore(check_clock_partitions(CLOCK_FRAMES, score, render~))
  }
  let events = [(46, Push), (48, Reset), (48, Push), (96, Push), (96, Reset)]
  ignore(check_clock_partitions(6113, events, render~))

  // A second construction must keep ringing through a reset of the first.
  let a = CellClock()
  let b = CellClock()
  let l = Tape(128)
  let r = Tape(128)
  let left = make(a, l)
  let right = make(b, r)
  for n in 0..<128 {
    if n == 1 {
      a.apply(Push)
    }
    if n == 47 {
      left.reset()
    }
    ignore(left.tick(8.0))
    ignore(right.tick(8.0))
  }
  let changed = reference_take(128, [(1, Push), (47, Reset)])
  let plain = reference_take(128, [])
  check_clock_audio(changed.samples[:], l.samples[:], "left push 1 reset 47")
  check_clock_audio(plain.samples[:], r.samples[:], "uninterrupted right")
  assert_eq(a, changed.clock)
  assert_eq(b, plain.clock)
}

///|
test "one clock with a passive tape preserves both one-frame pushes and independent histories" {
  check_taped_clock((clock, tape) => DirectClock::{ clock, tape, })
  check_taped_clock((clock, tape) => Chain(clock, tape))
  check_taped_clock((clock, tape) => Callbacks(clock).then(Callbacks(tape)))
  check_taped_clock((clock, tape) => Callbacks(Chain(clock, tape)))
}
