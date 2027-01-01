///|
/// A step for the tests.
priv struct Step {
  start : Int64
  end : Int64
  total : Int64
  by_cycles : Bool
}

///|
fn Step::enter(self : Step, time : Position, stops~ : Bool) -> Bool {
  let { start, end, total, by_cycles, } = self
  time.try_enter_step(start~, end~, total~, by_cycles~, stops~)
}

///|
/// The cycles 3 and 4 of each 6.
let turn : Step = { start: 3L, end: 5L, total: 6L, by_cycles: true, }

///|
/// The second quarter of each cycle.
let quarter : Step = { start: 1L, end: 2L, total: 4L, by_cycles: false, }

///|
test "a part counts the cycles of its own turns" {
  let own = [
    for cycle in -3L..<12L => cycle_in_turn(cycle, start=3L, end=5L, lap=6L)
  ]
  // Between its turns it counts on, as for a note that still sounds.
  assert_eq(own, [-2, -1, 0, 1, 2, 3, 0, 1, 2, 3, 4, 5, 2, 3, 4])
}

///|
/// What the clock of `step` shows at each eighth of a cycle, in eighths.
fn entered(
  step : Step,
  stops~ : Bool,
  eighths : Array[Int32],
) -> Array[Double] raise {
  let result = []
  for eighth in eighths {
    let time = Position()
    time.from_tick(eighth.to_int64(), 8L)
    assert_true(step.enter(time, stops~))
    result.push(time.numerator().to_double() / time.den.to_double())
  }
  result
}

///|
test "a clock stops at the end of its step, or goes on until the step comes again" {
  // Before the first quarter ends, the step of the cycle before is the last one.
  assert_eq(entered(quarter, stops=true, Array::makei(12, i => i)), [
    0.0, 0.0, 0.0, 0.5, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.5,
  ])
  assert_eq(entered(quarter, stops=false, Array::makei(12, i => i)), [
    2.0, 2.5, 0.0, 0.5, 1.0, 1.5, 2.0, 2.5, 3.0, 3.5, 1.0, 1.5,
  ])
  let half_cycles = Array::makei(20, i => 4 * i)
  assert_eq(entered(turn, stops=true, half_cycles), [
    0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.5, 1.0, 1.5, 2.0, 2.0, 2.0, 2.0, 2.0, 2.0,
    2.0, 2.0, 2.0, 2.5,
  ])
}

///|
test "a step contains the boundary at the side that time comes from" {
  let inside = (step : Step, eighth, side) => {
    let { start, end, total, by_cycles, } = step
    let time = Position()
    time.from_tick(eighth, 8L)
    let moment = Moment()
    moment.start(time, side, has_progress=false)
    moment.is_in_step(start~, end~, total~, by_cycles~)
  }
  assert_true(inside(quarter, 2L, After))
  assert_false(inside(quarter, 2L, Before))
  assert_false(inside(quarter, 4L, After))
  assert_true(inside(quarter, 4L, Before))
  assert_true(inside(turn, 24L, After))
  assert_false(inside(turn, 24L, Before))
  assert_true(inside(turn, 40L, Before))
}

///|
test "in a mirrored cycle a step comes in the other order, and still goes forward" {
  let moment = Moment()
  let clocks = []
  for eighth in 0L..<8L {
    let at = Position()
    at.from_tick(eighth, 8L)
    moment.start(at, After, has_progress=true)
    assert_true(moment.try_mirror())
    assert_true(
      moment.try_enter_step(start=1L, end=2L, total=4L, by_cycles=false),
    )
    let { time, progress, .. } = moment
    clocks.push(
      (
        time.numerator().to_double() / time.den.to_double(),
        progress.numerator().to_double() / progress.den.to_double(),
      ),
    )
  }
  // The step sounds from 4/8 to 6/8, backwards. Then it goes on as if it played alone.
  assert_eq(clocks[4:].to_owned(), [
    (1.0, 0.0),
    (0.5, 0.5),
    (2.0, 1.0),
    (1.5, 1.5),
  ])
}

///|
test "what does not fit is reported" {
  let time = Position()
  time.set_cycle(MIN_TIME, 0L, 1L)
  assert_false(quarter.enter(time, stops=true))
  assert_false(turn.enter(time, stops=true))
  let first = { ..turn, start: 0L, end: 1L, total: 3L, }
  assert_false(first.enter(time, stops=true))
  time.set_cycle(MIN_TIME + 4L, 0L, 1L)
  assert_false(turn.enter(time, stops=true))
  time.set_cycle(MAX_TIME, 0L, 1L)
  assert_false(quarter.enter(time, stops=true))
  assert_false(turn.enter(time, stops=true))
}
