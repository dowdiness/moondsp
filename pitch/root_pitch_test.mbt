///|
/// A fractional MIDI candidate from `bits`: values in `[0.0, 127.0]`, near
/// both endpoints, or further out of range.
fn pitch_candidate(bits : Int32) -> Double {
  let frac = (bits % 16).to_double() / 16.0
  let near = (bits / 16 % 9).abs().to_double() - 4.0 + frac
  match (bits / 144 % 4).abs() {
    0 => (bits / 576 % 128).abs().to_double() + frac
    1 => near
    2 => 127.0 + near
    _ => (bits / 576).to_double() / 8.0
  }
}

///|
/// Whether `value` is a valid root pitch: accepted and read back canonically,
/// or rejected naming itself.
fn pitch_accepted(value : Double) -> Bool? {
  try @pitch.RootPitch(value) catch {
    InvalidRootPitch(rejected) =>
      if (value.is_nan() && rejected.is_nan()) || rejected == value {
        Some(false)
      } else {
        None
      }
  } noraise {
    root => if root.midi == value { Some(true) } else { None }
  }
}

///|
test "prop: a RootPitch is exactly a finite value in [0.0, 127.0]" {
  @qc.quick_check_fn(
    (bits : Int32) => {
      let value = pitch_candidate(bits)
      let valid = @pitch.RootPitch::is_valid(value)
      valid == (value >= 0.0 && value <= 127.0) &&
      pitch_accepted(value) == Some(valid)
    },
    max_success=2000,
  )
}

///|
test "prop: RootPitch::assume_valid builds what RootPitch builds" {
  @qc.quick_check_fn(
    (bits : Int32) => {
      let value = pitch_candidate(bits)
      guard @pitch.RootPitch::is_valid(value) else { return true }
      let built = try @pitch.RootPitch(value) catch {
        _ => None
      } noraise {
        root => Some(root)
      }
      built == Some(@pitch.RootPitch::assume_valid(value))
    },
    max_success=2000,
  )
}

///|
test "prop: RootPitch ordering, equality, and hashing agree with midi" {
  @qc.quick_check_fn(
    (input : (Int32, Int32)) => {
      let a = (input.0 % 509).abs().to_double() / 4.0
      let b = (input.1 % 509).abs().to_double() / 4.0
      let x = @pitch.RootPitch::assume_valid(a)
      let y = @pitch.RootPitch::assume_valid(b)
      Compare::compare(x, y) == a.compare(b) &&
      (x == y) == (a == b) &&
      (!(x == y) || Hash::hash(x) == Hash::hash(y))
    },
    max_success=1000,
  )
}

///|
test "RootPitch accepts endpoints and fractional MIDI values" {
  for value in [0.0, 0.25, 60.0, 60.25, 60.5, 69.0, 126.75, 127.0] {
    assert_true(@pitch.RootPitch::is_valid(value))
    assert_eq(pitch_accepted(value), Some(true))
    assert_eq(@pitch.RootPitch::assume_valid(value), @pitch.RootPitch(value))
  }
}

///|
test "RootPitch canonicalizes negative zero to positive zero" {
  let zero = @pitch.RootPitch(0.0)
  let from_ctor = @pitch.RootPitch(-0.0)
  let from_assume = @pitch.RootPitch::assume_valid(-0.0)
  assert_eq(
    from_ctor.midi.reinterpret_as_uint64(),
    (0.0 : Double).reinterpret_as_uint64(),
  )
  assert_eq(
    from_assume.midi.reinterpret_as_uint64(),
    (0.0 : Double).reinterpret_as_uint64(),
  )
  assert_eq(Hash::hash(from_ctor), Hash::hash(zero))
  assert_eq(Hash::hash(from_assume), Hash::hash(zero))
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
    assert_eq(pitch_accepted(value), Some(false))
  }
}

///|
test "panic RootPitch::assume_valid aborts below 0" {
  ignore(@pitch.RootPitch::assume_valid(-0.0001))
}

///|
test "panic RootPitch::assume_valid aborts above 127" {
  ignore(@pitch.RootPitch::assume_valid(127.0001))
}

///|
test "panic RootPitch::assume_valid aborts on NaN" {
  ignore(@pitch.RootPitch::assume_valid(@double.not_a_number))
}

///|
test "panic RootPitch::assume_valid aborts on positive infinity" {
  ignore(@pitch.RootPitch::assume_valid(@double.infinity))
}

///|
test "panic RootPitch::assume_valid aborts on negative infinity" {
  ignore(@pitch.RootPitch::assume_valid(-@double.infinity))
}

///|
test "RootPitch::parse accepts one MIDI pitch or note name in range" {
  assert_eq(@pitch.RootPitch::parse("C-1").unwrap().midi, 0.0)
  assert_eq(@pitch.RootPitch::parse("G9").unwrap().midi, 127.0)
  assert_eq(@pitch.RootPitch::parse(" Bb ").unwrap().midi, 70.0)
  assert_eq(@pitch.RootPitch::parse("60.5").unwrap().midi, 60.5)
  assert_eq(@pitch.RootPitch::parse("A4").unwrap().midi, 69.0)
  for
    text in [
      "", "~", "C10", "-1", "127.1", "C4 D4", "C4*2", "[60]", "60x", "NaN", ".",
      "60..5",
    ] {
    assert_eq(@pitch.RootPitch::parse(text), None, msg=text)
  }
}
