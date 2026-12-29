///|
test "all lists every control once, in declaration order" {
  let all = @control.Control::all()
  for i, control in all {
    assert_eq(Hash::hash(control), i)
  }
  // A variant left out of the list leaves a hash past its end.
  assert_eq(all.length(), Hash::hash(@control.Control::VibratoRate) + 1)
}

///|
/// Whether `value` lies in `control`'s domain: seconds from 0 to
/// `MAX_SECONDS`, a unit range from 0 to 1, a gate 0 or 1, a sample number a
/// whole number from 0, a frequency above 0, a resonance from `MIN_RESONANCE`
/// to `MAX_RESONANCE`,
/// anything else any finite value. `NaN` lies in none.
fn modelled_domain(control : @control.Control, value : Double) -> Bool {
  let finite = value == value && value != 1.0 / 0.0 && value != -1.0 / 0.0
  match control {
    Attack | Decay | Hold | Release =>
      value >= 0.0 && value <= @control.MAX_SECONDS
    ReverbSend
    | DelaySend
    | Duck
    | Begin
    | End
    | Sustain
    | Velocity
    | GateRatio => value >= 0.0 && value <= 1.0
    Pan => value >= -1.0 && value <= 1.0
    Gain => finite && value >= 0.0
    Gate => value == 0.0 || value == 1.0
    SampleNumber => finite && value >= 0.0 && value == value.floor()
    LowpassCutoff | HighpassCutoff | LoopCycles => finite && value > 0.0
    LowpassResonance | HighpassResonance =>
      value >= @control.MIN_RESONANCE && value <= @control.MAX_RESONANCE
    VibratoDepth => value >= 0.0 && value <= @control.MAX_VIBRATO_DEPTH
    VibratoRate => finite && value > 0.0 && value <= @control.MAX_VIBRATO_RATE
    Note | Speed | OnsetParam(_, ..) | FollowParam(_, ..) => finite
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
    @control.MIN_RESONANCE,
    @control.MIN_RESONANCE * 0.99,
    @control.MAX_RESONANCE,
    @control.MAX_RESONANCE * 1.01,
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
      | LoopCycles
      | SampleNumber
      | Gate
      | Velocity
      | GateRatio
      | Attack
      | Hold
      | Decay
      | Sustain
      | Release)
    assert_eq(control.follows(), !fixed, msg=control.name())
  }
}

///|
test "domain_text says each kind of domain, and nothing for every number" {
  let text = (key : @control.Control) => key.domain_text()
  assert_eq(text(Pan), Some("from -1 to 1"))
  assert_eq(text(ReverbSend), Some("from 0 to 1"))
  assert_eq(text(Attack), Some("from 0 to 3600"))
  assert_eq(text(HighpassResonance), Some("from 0.0001 to 1000"))
  assert_eq(text(Gain), Some("from 0 up"))
  assert_eq(text(LowpassCutoff), Some("above 0"))
  assert_eq(text(VibratoDepth), Some("from 0 to 12"))
  assert_eq(text(VibratoRate), Some("above 0 to 40"))
  assert_eq(text(Speed), None)
}

///|
test "instrument-local OnsetParam and FollowParam keep Control::all at 25 built-ins" {
  assert_eq(@control.Control::all().length(), 25)
  let o0 = @control.Control::OnsetParam(0, instrument=0)
  let o5 = @control.Control::OnsetParam(5, instrument=0)
  let f0 = @control.Control::FollowParam(0, instrument=0)
  assert_true(o0.is_instrument_param())
  assert_true(f0.is_instrument_param())
  assert_false(@control.Control::Gain.is_instrument_param())
  assert_false(o0.follows())
  assert_false(o5.follows())
  assert_true(f0.follows())
  assert_true(o0.encode() != o5.encode())
  assert_true(o0.encode() != f0.encode())
  assert_true(o0.encode() >= 1024)
}

///|
test "each instrument has its own parameters, and all share the built-in controls" {
  let keys : Array[@control.Control] = []
  for id in [0, 1, 40] {
    for instrument in [0, 1, 55, 60] {
      keys.push(OnsetParam(id, instrument~))
      keys.push(FollowParam(id, instrument~))
    }
  }
  for key in @control.Control::all() {
    keys.push(key)
  }
  for i, key in keys {
    for j in 0..<i {
      assert_true(keys[j] != key)
      assert_true(keys[j].encode() != key.encode())
    }
  }
  assert_eq(@control.LocalParam::onset(-1), None)
  assert_eq(@control.LocalParam::onset(@control.MAX_PARAM_INDICES), None)
  assert_eq(@control.LocalParam::follow(-1), None)
  assert_eq(@control.LocalParam::follow(@control.MAX_PARAM_INDICES), None)
  let local_onset = @control.LocalParam::onset(2).unwrap()
  assert_true(local_onset is Onset(2))
  assert_true(
    @control.LocalParam::follow(@control.MAX_PARAM_INDICES - 1)
    is Some(Follow(_)),
  )
  assert_eq(local_onset.to_patch(), OnsetParam(2))
  assert_eq(local_onset.in_bank(3), OnsetParam(2, instrument=3))
  assert_eq(local_onset.to_patch().in_bank(3), OnsetParam(2, instrument=3))
  assert_eq(local_onset.to_patch().in_bank(4), OnsetParam(2, instrument=4))
  assert_true(local_onset.to_patch().is_instrument_param())
  assert_eq(local_onset.to_patch().as_common(), None)
  assert_eq(@control.PatchControl::Gain.in_bank(3), Gain)
  assert_eq(@control.PatchControl::Gain.as_common(), Some(Gain))
  assert_false(@control.PatchControl::Gain.is_instrument_param())
}

///|
test "PatchControl built-ins map 1-to-1 to Control::all" {
  let patch_builtins : FixedArray[@control.PatchControl] = [
    Note,
    Gain,
    Pan,
    ReverbSend,
    DelaySend,
    Duck,
    LowpassCutoff,
    LowpassResonance,
    HighpassCutoff,
    HighpassResonance,
    Attack,
    Decay,
    Sustain,
    Hold,
    Begin,
    End,
    Speed,
    LoopCycles,
    SampleNumber,
    Gate,
    Velocity,
    GateRatio,
    Release,
    VibratoDepth,
    VibratoRate,
  ]
  let bank_builtins = @control.Control::all()
  assert_eq(patch_builtins.length(), bank_builtins.length())
  for i, patch_key in patch_builtins {
    assert_eq(patch_key.in_bank(7), bank_builtins[i])
    assert_eq(patch_key.as_common(), Some(bank_builtins[i]))
    assert_eq(patch_key.name(), bank_builtins[i].name())
  }
}

///|
test "interpolation meets both ends exactly and stays between them" {
  for a in -120..<=120 {
    for b in -120..<=120 {
      let low = a.to_double() / 100.0
      let high = b.to_double() / 100.0
      assert_eq(@control.interpolate(low, high, 0.0), low)
      assert_eq(@control.interpolate(low, high, 1.0), high)
      // The last unit before 1 is where rounding could pass the end.
      for unit in [0.1, 0.5, 0.9999999999999999] {
        let value = @control.interpolate(low, high, unit)
        assert_true(value >= low.min(high) && value <= low.max(high))
      }
    }
  }
}

///|
test "interpolation goes on past both ends, and a flat line stays flat" {
  // 0.85 + 0.05 * 3 is 1, where weighting the two ends gives a little more.
  assert_eq(@control.interpolate(0.85, 0.9, 3.0), 1.0)
  assert_eq(@control.interpolate(0.0, 2.0, -1.0), -2.0)
  assert_eq(@control.interpolate(1.0, 1.0, 1.0e16), 1.0)
  let nan = 0.0 / 0.0
  assert_true(@control.interpolate(1.0, 2.0, nan).is_nan())
  assert_true(@control.interpolate(nan, 0.25, 0.5).is_nan())
}

///|
test "Control::encoded_local_slot maps instrument params densely and built-ins to -1" {
  for key in @control.Control::all() {
    assert_eq(@control.Control::encoded_local_slot(key.encode()), -1)
    assert_eq(@control.Control::encoded_instrument(key.encode()), -1)
  }
  for inst in [0, 1, 31, 32, 63] {
    for id in [0, 1, 31, @control.MAX_PARAM_INDICES - 1] {
      let o = @control.Control::OnsetParam(id, instrument=inst).encode()
      let f = @control.Control::FollowParam(id, instrument=inst).encode()
      assert_eq(@control.Control::encoded_instrument(o), inst)
      assert_eq(@control.Control::encoded_instrument(f), inst)
      assert_eq(@control.Control::encoded_local_slot(o), id * 2)
      assert_eq(@control.Control::encoded_local_slot(f), id * 2 + 1)
    }
  }
}
