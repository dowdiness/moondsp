///|
test "who goes along a route stops at what it reads, and ends where that ends" {
  let score = TestScore()
  let set = key => @layout.StepStands::Control(score.fixed(key, 0.5))
  // As `.gain().speed().echo().gain().speed().room().gain()`.
  let route = score.route_through([
    set(Gain),
    set(Speed),
    Effect(1),
    set(Gain),
    set(Speed),
    Effect(0),
    set(Gain),
  ])
  let image = score.image()
  let walk = RouteWalk()
  let set_of = (keys : Array[@control.Control]) => {
    let set = ControlSet()
    for key in keys {
      set.add(builtin_schema.slot(key).unwrap())
    }
    set
  }
  // The number of each step that it stops at, and how many it goes.
  let go = (from, reading, wanted) => {
    let steps = []
    walk.begin(from, reading)
    while walk.next(image, builtin_schema, wanted) is Some(slot) {
      assert_eq(slot, walk.key)
      steps.push(walk.steps)
    }
    (steps, walk.steps)
  }
  let first = route.innermost()
  // What is about sound outside of the first effect is not about the note.
  assert_eq(go(first, Onset, no_controls), ([1, 2, 5], 7))
  assert_eq(go(first, Follow, set_of([Gain, Speed])), ([1, 2, 5], 7))
  assert_eq(go(first, Follow, set_of([Speed])), ([2, 5], 7))
  // Nothing is left to read after the effect.
  assert_eq(go(first, Follow, set_of([Gain])), ([1], 3))
  // An effect reads what is about sound up to the next one.
  let mark = first.outward(image).outward(image)
  assert_eq(mark.effect(image), Some(1))
  assert_eq(go(mark.outward(image), Effect, no_controls), ([1], 3))
}
