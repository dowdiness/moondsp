///|
test "RootPitch accepts endpoints and fractional MIDI values" {
  for value in [0.0, 0.25, 60.0, 60.25, 60.5, 69.0, 126.75, 127.0] {
    assert_true(@pitch.RootPitch::is_valid(value))
    let root = @pitch.RootPitch(value)
    assert_eq(root.midi(), value)
    assert_eq(@pitch.RootPitch::assume_valid(value), root)
  }
}

///|
test "RootPitch canonicalizes negative zero to positive zero" {
  let from_ctor = @pitch.RootPitch(-0.0)
  let from_assume = @pitch.RootPitch::assume_valid(-0.0)
  assert_eq(
    from_ctor.midi().reinterpret_as_uint64(),
    (0.0 : Double).reinterpret_as_uint64(),
  )
  assert_eq(
    from_assume.midi().reinterpret_as_uint64(),
    (0.0 : Double).reinterpret_as_uint64(),
  )
}

///|
test "RootPitch rejects out-of-range values, NaN, and infinities" {
  let invalid = [
    -128.0,
    -1.0,
    -0.0001,
    127.0001,
    128.0,
    1000.0,
    @double.not_a_number,
    @double.infinity,
    -@double.infinity,
  ]
  for value in invalid {
    assert_false(@pitch.RootPitch::is_valid(value))
    let refused = try {
      ignore(@pitch.RootPitch(value))
      false
    } catch {
      InvalidRootPitch(_) => true
    }
    assert_true(refused)
  }
}

///|
test "RootPitch ordering and equality preserve fractional tuning" {
  let c4 = @pitch.RootPitch(60.0)
  let c4_quarter = @pitch.RootPitch(60.25)
  let c4_half = @pitch.RootPitch(60.5)
  assert_true(c4 < c4_quarter)
  assert_true(c4_quarter < c4_half)
  assert_eq(c4_quarter, @pitch.RootPitch(60.25))
  assert_not_eq(c4, c4_quarter)
}
