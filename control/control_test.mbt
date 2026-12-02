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
test "admits states each control's domain at its boundaries" {
  let nan = 0.0 / 0.0
  let inf = 1.0 / 0.0
  assert_true(@control.Control::Hold.admits(0.0))
  assert_true(@control.Control::Hold.admits(@control.MAX_SECONDS))
  assert_false(@control.Control::Hold.admits(@control.MAX_SECONDS + 0.001))
  assert_false(@control.Control::Attack.admits(-0.001))
  assert_false(@control.Control::Release.admits(inf))
  assert_false(@control.Control::Hold.admits(nan))
  assert_true(@control.Control::Room.admits(1.0))
  assert_false(@control.Control::Room.admits(1.001))
  assert_false(@control.Control::LpfResonance.admits(0.0))
  assert_true(@control.Control::HpfResonance.admits(0.001))
  assert_false(@control.Control::LpfResonance.admits(inf))
  assert_true(@control.Control::Gain.admits(-3.0))
  assert_false(@control.Control::Note.admits(nan))
  assert_false(@control.Control::Note.admits(inf))
  assert_false(@control.Control::Lpf.admits(0.0))
  assert_false(@control.Control::Hpf.admits(-5.0))
  assert_false(@control.Control::Sustain.admits(1.5))
  assert_false(@control.Control::Decay.admits(-0.1))
}

///|
test "project takes any value into its control's domain and keeps admitted ones" {
  let values = [0.0 / 0.0, -1.0 / 0.0, -5.0, 0.0, 0.4, 2.6, 100000.0, 1.0 / 0.0]
  for control in @control.Control::all() {
    for value in values {
      let projected = control.project(value)
      assert_true(control.admits(projected), msg="\{control.name()} \{value}")
      if control.admits(value) {
        assert_eq(projected, value, msg="\{control.name()} \{value}")
      }
    }
  }
  assert_eq(@control.Control::Sustain.project(1.5), 1.0)
  assert_eq(@control.Control::SampleNumber.project(2.6), 3.0)
}

///|
test "begin, end and the sample number are fixed at onset; the rest follow" {
  for control in @control.Control::all() {
    let fixed = control is (Begin | End | SampleNumber)
    assert_eq(control.follows(), !fixed, msg=control.name())
  }
  assert_true(@control.Control::Begin.admits(0.0))
  assert_true(@control.Control::End.admits(1.0))
  assert_false(@control.Control::Begin.admits(-0.001))
  assert_false(@control.Control::End.admits(1.001))
  assert_true(@control.Control::Speed.admits(-2.0))
  assert_false(@control.Control::Speed.admits(1.0 / 0.0))
  assert_false(@control.Control::Speed.admits(0.0 / 0.0))
}
