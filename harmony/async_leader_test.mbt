///|
test "PitchSet satisfies Boolean algebra and D_12 automorphism laws" {
  let dm9 = @harmony.PitchSet::from([
    @harmony.PitchClass::f(),
    @harmony.PitchClass::a(),
    @harmony.PitchClass::c(),
    @harmony.PitchClass::e(),
  ])
  let quart = @harmony.PitchSet::from([
    @harmony.PitchClass::g(),
    @harmony.PitchClass::c(),
    @harmony.PitchClass::d(),
    @harmony.PitchClass::e(),
  ])
  let empty : @harmony.PitchSet = Default::default()
  let all = @harmony.PitchSet::chromatic()

  assert_eq(dm9 | empty, dm9)
  assert_eq(dm9 & all, dm9)
  assert_eq(dm9 & (all ^ dm9), empty)
  assert_eq(dm9 | (all ^ dm9), all)

  let common = dm9 & quart
  assert_eq(common.size(), 2)
  assert_true(common.contains(@harmony.PitchClass::c()))
  assert_true(common.contains(@harmony.PitchClass::e()))

  let k = @pitch.Interval(5)
  assert_eq((dm9 | quart).transpose(k), dm9.transpose(k) | quart.transpose(k))
  assert_eq((dm9 & quart).transpose(k), dm9.transpose(k) & quart.transpose(k))
  assert_eq(
    dm9
    .invert(axis=@harmony.PitchClass::d())
    .invert(axis=@harmony.PitchClass::d()),
    dm9,
  )
  assert_eq(Show::to_string(dm9), "{C, E, F, A}")

  // Interop with existing Chord
  let c_maj7 = @harmony.Chord(@harmony.PitchClass::c(), @harmony.Major7)
  assert_eq(c_maj7.pitch_set().size(), 4)
}

///|
test "VoiceLeader satisfies idempotency, fail-closed validation, and 48-bar replay determinism" {
  let dm9 = @harmony.PitchSet::from([
    @harmony.PitchClass::f(),
    @harmony.PitchClass::a(),
    @harmony.PitchClass::c(),
    @harmony.PitchClass::e(),
  ])
  let quart = @harmony.PitchSet::from([
    @harmony.PitchClass::g(),
    @harmony.PitchClass::c(),
    @harmony.PitchClass::d(),
    @harmony.PitchClass::e(),
  ])
  let triad = @harmony.PitchSet::from([
    @harmony.PitchClass::d(),
    @harmony.PitchClass::f(),
    @harmony.PitchClass::a(),
  ])

  let leader = @harmony.VoiceLeader(dm9)
  assert_eq(leader.pitch_set(), dm9)

  // Strict idempotency
  let snap = [leader[0], leader[1], leader[2], leader[3]]
  assert_false(leader.resolve(dm9))
  assert_eq([leader[0], leader[1], leader[2], leader[3]], snap)

  // Fail-closed on 3-note triad
  let rejected = try {
    let _ = leader.resolve(triad)
    false
  } catch {
    @harmony.InvalidVoiceCount(3) => true
    _ => false
  }
  assert_true(rejected)

  // 48-bar asynchronous progression replay (3-bar root x 5-beat color)
  let roots = [
    @harmony.PitchClass::d().oct(2),
    @harmony.PitchClass::bb().oct(1),
    @harmony.PitchClass::g().oct(1),
    @harmony.PitchClass::a().oct(1),
    @harmony.PitchClass::d().oct(2),
    @harmony.PitchClass::c().oct(2),
    @harmony.PitchClass::bb().oct(1),
    @harmony.PitchClass::g().oct(1),
    @harmony.PitchClass::f().oct(2),
    @harmony.PitchClass::c().oct(2),
    @harmony.PitchClass::bb().oct(1),
    @harmony.PitchClass::d().oct(2),
    @harmony.PitchClass::g().oct(1),
    @harmony.PitchClass::bb().oct(1),
    @harmony.PitchClass::a().oct(1),
    @harmony.PitchClass::d().oct(2),
  ]
  let colors = [
    dm9,
    quart,
    @harmony.PitchSet::from([
      @harmony.PitchClass::f(),
      @harmony.PitchClass::a(),
      @harmony.PitchClass::d(),
      @harmony.PitchClass::e(),
    ]),
    @harmony.PitchSet::from([
      @harmony.PitchClass::c(),
      @harmony.PitchClass::e(),
      @harmony.PitchClass::g(),
      @harmony.PitchClass::a(),
    ]),
    @harmony.PitchSet::from([
      @harmony.PitchClass::d(),
      @harmony.PitchClass::f(),
      @harmony.PitchClass::a(),
      @harmony.PitchClass::c(),
    ]),
    @harmony.PitchSet::from([
      @harmony.PitchClass::g(),
      @harmony.PitchClass::a(),
      @harmony.PitchClass::c(),
      @harmony.PitchClass::d(),
    ]),
    @harmony.PitchSet::from([
      @harmony.PitchClass::e(),
      @harmony.PitchClass::g(),
      @harmony.PitchClass::a(),
      @harmony.PitchClass::d(),
    ]),
  ]
  let cycle = @harmony.HarmonyCycle(
    roots,
    root_steps=48,
    colors,
    color_steps=20,
  )
  let l1 = @harmony.VoiceLeader(cycle.sample_color(0))
  let l2 = @harmony.VoiceLeader(cycle.sample_color(0))
  let mut transitions = 0
  for step in 0..<(48 * 16) {
    let c1 = l1.follow(cycle, step)
    let c2 = l2.follow(cycle, step)
    assert_eq(c1, c2)
    if c1 != @harmony.Unchanged {
      transitions += 1
    }
    for v in 0..<4 {
      assert_eq(l1[v], l2[v])
      assert_true(l1[v].number() >= 50 && l1[v].number() <= 78)
    }
  }
  assert_eq(transitions, 51)
}
