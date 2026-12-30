///|
/// The words of a small score, in which a test puts controls and a route.
priv struct TestScore {
  words : Array[Int32]
}

///|
fn TestScore::TestScore() -> TestScore {
  // Nothing in a score is at 0.
  { words: [0], }
}

///|
fn TestScore::add(self : TestScore, words : Array[Int32]) -> Int32 {
  let at = self.words.length()
  self.words.append(words)
  at
}

///|
fn TestScore::node(self : TestScore, node : @layout.NodeRecord) -> Node {
  Node(self.add(node.to_words()))
}

///|
/// A control that `provider` moves, which costs `reads`.
fn TestScore::moved_by(
  self : TestScore,
  provider : Node,
  key : @control.Control,
  reads~ : Int32,
) -> Node {
  let notes = self.node(Silence)
  let control = self.node(
    Control(
      notes,
      setting=Provider(provider, is_one_shot=false),
      keys=One(key.encode()),
    ),
  )
  let image = self.image()
  control.set_provider_reads(image, reads)
  for i, word in image.0 {
    self.words[i] = word
  }
  control
}

///|
/// The same with a signal, which is written in the text as `atom`.
fn TestScore::moved(
  self : TestScore,
  key : @control.Control,
  reads~ : Int32,
  atom? : Int64,
) -> Node {
  let signal = self.node(
    Signal(shape=@layout.SINE, low=0.0, high=1.0, rate=(1L, 1L), atom~),
  )
  self.moved_by(signal, key, reads~)
}

///|
fn TestScore::fixed(
  self : TestScore,
  key : @control.Control,
  value : Double,
) -> Node {
  let notes = self.node(Silence)
  self.node(Control(notes, setting=Fixed(value), keys=One(key.encode())))
}

///|
/// A route with these controls, the innermost first.
fn TestScore::route(self : TestScore, controls : Array[Node]) -> Route {
  self.route_through(controls.map(control => Control(control)))
}

///|
/// A route through these, the innermost first.
fn TestScore::route_through(
  self : TestScore,
  stands : Array[@layout.StepStands],
) -> Route {
  let mut step = @layout.no_step
  for stands in stands.rev() {
    let record : @layout.StepRecord = {
      outward: step,
      stands,
      clock: @layout.no_clock,
    }
    step = @layout.RouteStep(self.add(record.to_words()))
  }
  Route::chain(step)
}

///|
fn TestScore::image(self : TestScore) -> ScoreImage {
  ScoreImage(FixedArray::from_array(self.words))
}

///|
test "a follower costs what is counted for it, with fixed, moved and repeated controls" {
  let score = TestScore()
  let gain = score.moved(Gain, reads=3)
  let pan = score.moved(Pan, reads=5)
  let fixed_pan = score.fixed(Pan, 0.0)
  let route = score.route([gain, pan, fixed_pan])
  let image = score.image()
  let key_sets : Array[ReadOnlyArray[@control.Control]] = [
    [],
    [@control.Gain],
    [@control.Pan],
    [@control.Gain, @control.Pan],
    [@control.Gain, @control.Gain, @control.Pan, @control.Pan],
    @control.Control::all(),
  ]
  for keys in key_sets {
    let f = follower()
    f.choose_controls(image, route, keys, Schema(keys))
    assert_eq(follower_read_cost(image, route, keys), f.read_cost)
  }
  // The gain moves. The fixed value outside of the pan replaces what moves it.
  assert_true(follower_read_cost(image, route, [@control.Gain]) > 0)
  assert_eq(follower_read_cost(image, route, [@control.Pan]), 0)
}

///|
test "a follower can follow 128 parameters, with any ID" {
  // Two parameters that move:
  //   - id=41 (previously aborted at id >= 41)
  //   - id=MAX_PARAM_INDICES - 1 (sparse high ID)
  let key_41 = @control.Control::FollowParam(41, instrument=2)
  let key_sparse = @control.Control::FollowParam(
    @control.MAX_PARAM_INDICES - 1,
    instrument=2,
  )
  let score = TestScore()
  let route = score.route([
    score.moved(key_41, reads=3),
    score.moved(key_sparse, reads=5),
  ])
  let image = score.image()

  // Build 128 follow params (0..126 + sparse high ID) + 10 onset params
  let all_params : Array[@control.Control] = []
  for i in 0..<127 {
    all_params.push(@control.Control::FollowParam(i, instrument=2))
  }
  all_params.push(key_sparse)
  for i in 0..<10 {
    all_params.push(@control.Control::OnsetParam(i, instrument=2))
  }
  let ro_params = ReadOnlyArray::from_array(all_params)
  let schema = Schema(ro_params)
  assert_eq(schema.follow_count, 128)
  assert_eq(schema.length() - score_controls.length(), 138)
  assert_eq(schema.length(), score_controls.length() + 138)
  assert_true(schema.direct.length() <= DIRECT_PARAM_SLOT_CAP)

  let slot_41 = schema.slot(key_41).unwrap()
  let slot_sparse = schema.slot(key_sparse).unwrap()
  assert_eq(slot_41, score_controls.length() + 41)
  assert_eq(slot_sparse, score_controls.length() + 127)
  assert_eq(
    schema.slot(@control.Control::OnsetParam(0, instrument=2)),
    Some(score_controls.length() + 128),
  )

  let f = follower()
  f.choose_controls(image, route, ro_params, schema)
  assert_eq(follower_read_cost(image, route, ro_params), f.read_cost)
  assert_true(f.read_cost > 0)
  assert_true(follows(f, key_41))
  assert_true(follows(f, key_sparse))
  assert_true(f.followed.contains(slot_41))
  assert_true(f.followed.contains(slot_sparse))
  assert_false(follows(f, @control.Control::FollowParam(0, instrument=2)))
  assert_false(follows(f, @control.Control::OnsetParam(0, instrument=2)))
  assert_false(follows(f, @control.Control::FollowParam(41, instrument=9)))
  assert_false(
    follows(
      f,
      @control.Control::FollowParam(
        @control.MAX_PARAM_INDICES - 1,
        instrument=9,
      ),
    ),
  )
}

///|
test "#803 phase 1: sparse raw IDs (40, 41, >DIRECT_PARAM_SLOT_CAP, MAX_PARAM_INDICES-1) match equivalent dense bank" {
  // Four simultaneous follow controls only, comparing sparse raw IDs against an
  // equivalent dense bank (0..3). `id = 600` has local_slot = 1201 > DIRECT_PARAM_SLOT_CAP (1024).
  let sparse_id_beyond_cap = DIRECT_PARAM_SLOT_CAP / 2 + 88 // 600 -> local_slot 1201
  assert_true(sparse_id_beyond_cap * 2 + 1 >= DIRECT_PARAM_SLOT_CAP)
  let sparse_local_slots : ReadOnlyArray[@control.Control] = [
    @control.Control::FollowParam(40, instrument=5),
    @control.Control::FollowParam(41, instrument=5),
    @control.Control::FollowParam(sparse_id_beyond_cap, instrument=5),
    @control.Control::FollowParam(@control.MAX_PARAM_INDICES - 1, instrument=5),
  ]
  let dense_keys : ReadOnlyArray[@control.Control] = [
    @control.Control::FollowParam(0, instrument=5),
    @control.Control::FollowParam(1, instrument=5),
    @control.Control::FollowParam(2, instrument=5),
    @control.Control::FollowParam(3, instrument=5),
  ]
  let sparse_schema = Schema(sparse_local_slots)
  let dense_schema = Schema(dense_keys)

  assert_eq(sparse_schema.follow_count, 4)
  assert_eq(dense_schema.follow_count, 4)
  assert_eq(sparse_schema.length(), dense_schema.length())
  assert_true(sparse_schema.direct.length() <= DIRECT_PARAM_SLOT_CAP)
  assert_eq(sparse_schema.sparse_local_slots.length(), 2)
  assert_eq(dense_schema.sparse_local_slots.length(), 0)

  let base = score_controls.length()
  for i in 0..<4 {
    assert_eq(sparse_schema.slot(sparse_local_slots[i]), Some(base + i))
    assert_eq(dense_schema.slot(dense_keys[i]), Some(base + i))
  }

  let costs : ReadOnlyArray[Int32] = [2, 3, 5, 7]
  fn follow_all(
    keys : ReadOnlyArray[@control.Control],
    schema : Schema,
  ) -> Follower raise {
    let score = TestScore()
    let route = score.route(
      [
        for i in 0..<4 => score.moved(keys[i], reads=costs[i])
      ],
    )
    let image = score.image()
    let f = follower()
    f.choose_controls(image, route, keys, schema)
    assert_eq(follower_read_cost(image, route, keys), f.read_cost)
    f
  }

  let f_sparse = follow_all(sparse_local_slots, sparse_schema)
  let f_dense = follow_all(dense_keys, dense_schema)
  assert_eq(f_sparse.read_cost, f_dense.read_cost)
  assert_eq(f_sparse.followed.low, f_dense.followed.low)
  assert_eq(f_sparse.followed.middle, f_dense.followed.middle)
  assert_eq(f_sparse.followed.high, f_dense.followed.high)
  for i in 0..<4 {
    assert_true(follows(f_sparse, sparse_local_slots[i]))
    assert_true(follows(f_dense, dense_keys[i]))
  }
  // Unmentioned neighboring and wrong-instrument IDs are not followed.
  for
    absent in [
      @control.Control::FollowParam(39, instrument=5),
      @control.Control::FollowParam(42, instrument=5),
      @control.Control::FollowParam(sparse_id_beyond_cap - 1, instrument=5),
      @control.Control::FollowParam(sparse_id_beyond_cap + 1, instrument=5),
      @control.Control::FollowParam(40, instrument=6),
      @control.Control::FollowParam(
        @control.MAX_PARAM_INDICES - 1,
        instrument=6,
      ),
    ] {
    assert_false(follows(f_sparse, absent))
  }
}

///|
test "#803 phase 1: held Follower preserves its schema and bindings when control order changes" {
  let k0 = @control.Control::FollowParam(0, instrument=4)
  let k1 = @control.Control::FollowParam(1, instrument=4)
  let k2 = @control.Control::FollowParam(2, instrument=4)
  let order_abc : ReadOnlyArray[@control.Control] = [k0, k1, k2]
  let order_cab : ReadOnlyArray[@control.Control] = [k2, k0, k1]
  let schema_abc = Schema(order_abc)
  let schema_cab = Schema(order_cab)
  assert_true(schema_abc.slot(k0) != schema_cab.slot(k0))

  let score = TestScore()
  let route = score.route([score.moved(k0, reads=3), score.moved(k2, reads=5)])
  let image = score.image()
  let held = follower()
  held.choose_controls(image, route, order_abc, schema_abc)
  let next = follower()
  next.choose_controls(image, route, order_cab, schema_cab)

  // Both followers resolve by their own captured schema with zero aliasing.
  assert_true(follows(held, k0))
  assert_false(follows(held, k1))
  assert_true(follows(held, k2))
  assert_true(follows(next, k0))
  assert_false(follows(next, k1))
  assert_true(follows(next, k2))
  assert_eq(held.read_cost, next.read_cost)
}

///|
test "#803 phase 3: following costs each step once, without what a fixed value replaces" {
  let score = TestScore()
  let route = score.route([
    score.moved(Gain, reads=3),
    // Gains multiply, so the inner one still moves.
    score.fixed(Gain, 0.5),
    score.moved(Pan, reads=5),
    score.fixed(Pan, 0.25),
    score.moved(LowpassCutoff, reads=4),
  ])
  let image = score.image()

  let keys : ReadOnlyArray[@control.Control] = [
    @control.Gain,
    @control.Pan,
    @control.LowpassCutoff,
  ]
  let f = follower()
  f.choose_controls(image, route, keys, Schema(keys))
  assert_true(follows(f, @control.Gain))
  assert_false(follows(f, @control.Pan))
  assert_true(follows(f, @control.LowpassCutoff))
  // Five steps, 3 for the gain and 4 for the filter.
  assert_eq(f.read_cost, 12)
  assert_eq(follower_read_cost(image, route, keys), 12)
}

///|
test "#803 phase 3: Controls::read_follow clears only what it reads and hides the rest" {
  let k0 = @control.Control::FollowParam(0, instrument=3)
  let k1 = @control.Control::FollowParam(65, instrument=3)
  let schema = Schema([k0, k1])
  let s0 = schema.slot(k0).unwrap()
  let s1 = schema.slot(k1).unwrap()
  assert_true(s0 >= 23 && s0 < 64)
  assert_true(s1 >= 23)

  // Pre-seed the backing buffer with stale sentinel values in every slot.
  let frame = Controls()
  frame.values.fill(@control.ControlValue(999.0))
  // Nothing is set on the route, and only k0 is followed.
  let f = follower()
  f.image = ScoreImage([0])
  f.schema = schema
  f.followed.add(s0)
  assert_true(frame.read_follow(f, control_reader(), 0L))
  assert_true(frame[k0].is_absent())
  // The old value is still there, but nobody can read it.
  assert_eq(frame.values[s1].get(), Some(999.0))
  assert_true(frame[k1].is_absent())
}

///|
test "Controls supports Double assignment, Schema indexing, iter2, Default, Show, and ControlValue Mul" {
  let c : Controls = Default::default()
  c[Gain] = 0.5
  c[Pan] = -0.25
  assert_eq(c[Gain].get(), Some(0.5))
  assert_eq(c[Pan].get(), Some(-0.25))
  inspect(c, content="{gain: 0.5, pan: -0.25}")

  let collected : Array[String] = []
  for key, value in c {
    collected.push("\{key.name()}=\{value}")
  }
  assert_eq(collected, ["gain=0.5", "pan=-0.25"])

  let s : Schema = Default::default()
  assert_eq(s[Gain], Some(@control.Control::Gain.encode()))
  let product = @control.ControlValue(0.5) * @control.ControlValue(0.4)
  assert_eq(product.get(), Some(0.2))
}

///|
test "a fixed value over a pattern stops only its own control in any word of a set" {
  let params = ReadOnlyArray::from_array(
    [
      for i in 0..<@control.MAX_FOLLOW_PARAMS => {
        @control.Control::FollowParam(i, instrument=2)
      }
    ],
  )
  let schema = Schema(params)
  // The slots at both ends of each word, but for the controls that every instrument has.
  let base = score_controls.length()
  let last = params.length() - 1
  let ids = [0, 63 - base, 64 - base, 127 - base, 128 - base, last]
  for kept_id in ids {
    for covered_id in ids {
      if kept_id == covered_id {
        continue
      }
      let kept = params[kept_id]
      let covered = params[covered_id]
      // Inside out: pattern of `kept`, pattern of `covered`, fixed value of `covered`.
      let score = TestScore()
      let route = score.route([
        score.moved(kept, reads=3),
        score.moved(covered, reads=3),
        score.fixed(covered, 0.0),
      ])
      let result = follower()
      result.choose_controls(score.image(), route, params, schema)
      assert_true(follows(result, kept), msg="\{kept_id}, \{covered_id}: kept")
      assert_false(
        follows(result, covered),
        msg="\{kept_id}, \{covered_id}: covered",
      )
    }
  }
}

///|
test "what moves a control is the outermost signal of the text" {
  let score = TestScore()
  let steps = score.node(Sequence([score.node(Number(0.5))]))
  let route = score.route([
    score.moved(Gain, reads=1, atom=5L),
    score.moved(Pan, reads=1, atom=6L),
    score.moved(Speed, reads=1),
    score.moved(Gain, reads=1, atom=7L),
    // A pattern of values is no signal, and `.fadeIn` is not written as one.
    score.moved_by(steps, Gain, reads=1),
    score.moved(Pan, reads=1),
  ])
  let follower = follower()
  let image = score.image()
  let serials = FixedArray::make(builtin_schema.slot_count, 0L)
  follower.choose_controls(image, route, [Gain, Pan, Speed], builtin_schema)
  follower.image = image
  follower.route = route
  copy_signals(follower, serials)
  let serial = key => serials[builtin_schema.slot(key).unwrap()]
  assert_eq((serial(Gain), serial(Pan), serial(Speed)), (7L, 6L, 0L))
}
