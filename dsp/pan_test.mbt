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
      parsed && @dsp.is_pan_position(position) == valid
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
      let left = @dsp.pan_left_gain(position)
      let right = @dsp.pan_right_gain(position)
      let same = @dsp.PanPosition::from_valid(raw)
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
      @dsp.pan_left_gain(same) == left &&
      @dsp.pan_right_gain(same) == right
    },
    max_success=2000,
  )
}

///|
test "panic PanPosition::from_valid aborts past hard right" {
  ignore(@dsp.PanPosition::from_valid(1.0000000000000002))
}
