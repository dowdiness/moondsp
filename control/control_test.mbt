///|
test "all lists every control once, in declaration order" {
  let all = @control.Control::all()
  for i, control in all {
    assert_eq(Hash::hash(control), i)
  }
  // A variant left out of the list leaves a hash past its end.
  assert_eq(all.length(), Hash::hash(@control.Control::Release) + 1)
}

///|
/// Whether `value` lies in `control`'s domain: seconds from 0 to
/// `MAX_SECONDS`, a unit range from 0 to 1, delay feedback from 0 to 0.95,
/// a gate 0 or 1, a sample number a whole number from 0, a frequency,
/// resonance, or delay time above 0, anything else any finite value. `NaN`
/// lies in none.
fn modelled_domain(control : @control.Control, value : Double) -> Bool {
  let finite = value == value && value != 1.0 / 0.0 && value != -1.0 / 0.0
  match control {
    Attack | Decay | Hold | Release =>
      value >= 0.0 && value <= @control.MAX_SECONDS
    DelayFeedback => value >= 0.0 && value <= 0.95
    Room | Delay | Begin | End | Sustain | Velocity | GateRatio =>
      value >= 0.0 && value <= 1.0
    Gate => value == 0.0 || value == 1.0
    SampleNumber => finite && value >= 0.0 && value == value.floor()
    DelayTime | Lpf | Hpf | LpfResonance | HpfResonance => finite && value > 0.0
    Note | Gain | Pan | Speed => finite
  }
}

///|
test "prop: admits holds exactly each control's domain" {
  let max_finite = 1.7976931348623157e308
  let edges = [
    0.0,
    -0.001,
    0.001,
    0.5,
    0.95,
    0.951,
    1.0,
    1.001,
    2.0,
    -3.0,
    4.9406564584124654e-324,
    @control.MAX_SECONDS,
    @control.MAX_SECONDS + 0.001,
    max_finite,
    -max_finite,
    1.0 / 0.0,
    -1.0 / 0.0,
    0.0 / 0.0,
  ]
  @qc.quick_check_fn(
    (seed : Int32) => {
      let values = edges.copy()
      values.push(seed.to_double())
      values.push(seed.to_double() / 1000.0)
      @control.Control::all()
      .iter()
      .all(control => {
        values
        .iter()
        .all(value => control.admits(value) == modelled_domain(control, value))
      })
    },
    max_success=200,
  )
}

///|
test "onset-fixed controls do not follow; the rest follow" {
  for control in @control.Control::all() {
    let fixed = control
      is (Begin
      | End
      | SampleNumber
      | Gate
      | Velocity
      | GateRatio
      | DelayTime
      | DelayFeedback)
    assert_eq(control.follows(), !fixed, msg=control.name())
  }
}

///|
test "documented_range is narrower than domain only for Gain and Pan" {
  for control in @control.Control::all() {
    match control {
      Gain => assert_eq(control.documented_range(), Some((0.0, 1.0)))
      Pan => assert_eq(control.documented_range(), Some((-1.0, 1.0)))
      _ => assert_eq(control.documented_range(), None, msg=control.name())
    }
    if control.documented_range() is Some((least, greatest)) {
      assert_true(least <= greatest, msg=control.name())
      assert_true(control.admits(least), msg=control.name())
      assert_true(control.admits(greatest), msg=control.name())
    }
  }
}
