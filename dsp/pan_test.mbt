///|
/// A pan position candidate: mostly the ends, their neighbours one ulp away,
/// signed zeros and non-finite values, then values around [-1, 1], then any
/// double.
fn pan_candidate(bits : UInt64) -> Double {
  let edges : FixedArray[Double] = [
    -1.0, 1.0, 0.0, -0.0, -1.0000000000000002, 1.0000000000000002, -0.9999999999999999,
    0.9999999999999999, @double.not_a_number, @double.infinity, @double.neg_infinity,
  ]
  match bits % 3UL {
    0UL => edges[((bits >> 2) % edges.length().to_uint64()).to_int()]
    1UL => ((bits >> 2) % 3000001UL).to_double() / 1000000.0 - 1.5
    _ => bits.reinterpret_as_double()
  }
}

///|
test "prop: PanPosition accepts exactly the finite positions from -1 to 1" {
  @qc.quick_check_fn(
    (bits : UInt64) => {
      let position = pan_candidate(bits)
      let valid = @dsp.is_finite(position) &&
        -1.0 <= position &&
        position <= 1.0
      let parsed = match
        (Ok(@dsp.PanPosition(position)) catch { e => Err(e) }) {
        Ok(_) => valid
        Err(@dsp.InvalidPanPosition(given)) =>
          !valid &&
          given.reinterpret_as_uint64() == position.reinterpret_as_uint64()
        Err(_) => false
      }
      parsed && @dsp.PanPosition::is_valid(position) == valid
    },
    max_success=2000,
  )
}

///|
test "prop: pan gains are equal-power, exactly 1 and 0 at the ends" {
  @qc.quick_check_fn(
    (bits : UInt64) => {
      let raw = pan_candidate(bits)
      let position = @dsp.PanPosition(raw) catch { _ => return true }
      let gains = position.gains()
      let left = gains.left
      let right = gains.right
      let same = @dsp.PanPosition::assume_valid(raw)
      let ends = if raw == -1.0 {
        left == 1.0 && right == 0.0
      } else if raw == 1.0 {
        left == 0.0 && right == 1.0
      } else {
        true
      }
      left >= 0.0 &&
      right >= 0.0 &&
      left ==
      Float::from_double(
        if raw == 1.0 {
          0.0
        } else {
          @math.cos((raw + 1.0) * @math.PI * 0.25)
        },
      ) &&
      right == Float::from_double(@math.sin((raw + 1.0) * @math.PI * 0.25)) &&
      ends &&
      same.gains() == gains
    },
    max_success=2000,
  )
}

///|
test "stereo balance attenuates only the opposite channel linearly" {
  for
    (position, left, right) in [
      (-1.0, 1.0F, 0.0F),
      (-0.25, 1.0F, 0.75F),
      (0.0, 1.0F, 1.0F),
      (0.75, 0.25F, 1.0F),
      (1.0, 0.0F, 1.0F),
    ] {
    let gains = @dsp.PanPosition(position).balance()
    assert_eq(gains.left, left)
    assert_eq(gains.right, right)
  }
}

///|
test "panic PanPosition::assume_valid aborts past hard right" {
  ignore(@dsp.PanPosition::assume_valid(1.0000000000000002))
}
