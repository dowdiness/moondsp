///|
#derive(Debug)
priv struct Float32NaN {
  bits : UInt32
  value : Float
}

///|
impl @cqc.Arbitrary for Float32NaN with fn arbitrary(size, rs) {
  let payload : UInt32 = @cqc.Arbitrary::arbitrary(size, rs)
  let mantissa = (payload & 0x007F_FFFFU) | 1U
  let sign = payload & 0x8000_0000U
  let bits = sign | 0x7F80_0000U | mantissa
  Float32NaN::{ bits, value: Float::reinterpret_from_uint(bits), }
}

///|
impl @cqc.Shrink for Float32NaN with fn shrink(self) {
  let canonical = 0x7FC0_0000U
  if self.bits != canonical {
    [
      Float32NaN::{
        bits: canonical,
        value: Float::reinterpret_from_uint(canonical),
      },
    ].iter()
  } else {
    Iter::empty()
  }
}

///|
test "sine_quarter of NaN is NaN" {
  @cqc.check(
    (nan : Float32NaN) => {
      assert_true(sine_quarter(nan.value).is_nan())
      true
    },
    observe=nan => {
      [
        @cqc.classify((nan.bits & 0x8000_0000U) != 0U, "negative NaN"),
        @cqc.classify((nan.bits & 0x0040_0000U) == 0U, "signaling NaN"),
      ]
    },
    count=100,
  )
}

///|
fn assert_sine_phase_matches_core(phase : Double) -> Unit raise {
  assert_eq(
    sine_of_turns(phase).reinterpret_as_uint64(),
    @math.sin(phase * 2.0 * @math.PI).reinterpret_as_uint64(),
  )
}

///|
test "sine and cosine of turns preserve core rounding across one turn" {
  for i in 0..<=65536 {
    let turns = i.to_double() / 65536.0
    assert_sine_phase_matches_core(turns)
    assert_eq(
      cosine_of_turns(turns).reinterpret_as_uint64(),
      @math.cos(turns * 2.0 * @math.PI).reinterpret_as_uint64(),
    )
  }
  assert_sine_phase_matches_core(-0.0)
  assert_sine_phase_matches_core(1UL.reinterpret_as_double())
}

///|
test "sine of turns preserves cancellation and reduction boundary rounding" {
  // Exact quadrant/octant boundaries and the high-word cutoffs used by core.
  let boundaries = [
    0.125,
    0.25,
    0.375,
    0.5,
    0.625,
    0.75,
    0.875,
    0x3fe921fb00000000UL.reinterpret_as_double() / (2.0 * @math.PI),
    0x3fe921fc00000000UL.reinterpret_as_double() / (2.0 * @math.PI),
    0x3ff921fb00000000UL.reinterpret_as_double() / (2.0 * @math.PI),
    0x3ff921fc00000000UL.reinterpret_as_double() / (2.0 * @math.PI),
    0x4002d97c00000000UL.reinterpret_as_double() / (2.0 * @math.PI),
    0x400921fb00000000UL.reinterpret_as_double() / (2.0 * @math.PI),
    0x400921fc00000000UL.reinterpret_as_double() / (2.0 * @math.PI),
    0x4012d97c00000000UL.reinterpret_as_double() / (2.0 * @math.PI),
    0x4012d97d00000000UL.reinterpret_as_double() / (2.0 * @math.PI),
    0x401921fb00000000UL.reinterpret_as_double() / (2.0 * @math.PI),
  ]
  for phase in boundaries {
    let bits = phase.reinterpret_as_uint64()
    for offset in 0..<=16 {
      assert_sine_phase_matches_core(
        (bits - offset.to_uint64()).reinterpret_as_double(),
      )
      assert_sine_phase_matches_core(
        (bits + offset.to_uint64()).reinterpret_as_double(),
      )
    }
  }
  for offset in 0..<=16 {
    assert_sine_phase_matches_core(
      (1.0.reinterpret_as_uint64() - offset.to_uint64()).reinterpret_as_double(),
    )
  }
}
