///|
fn r(num : Int32, den : Int32) -> @pattern.Rational {
  @pattern.Rational(num.to_int64(), den.to_int64())
}

///|
test "simplification: 6/4 -> 3/2" {
  let rat = r(6, 4)
  inspect(
    rat,
    content=(
      #|{ num: 3, den: 2 }
    ),
  )
}

///|
test "simplification: 2/4 -> 1/2" {
  let rat = r(2, 4)
  inspect(
    rat,
    content=(
      #|{ num: 1, den: 2 }
    ),
  )
}

///|
test "negative denominator normalization" {
  let rat = @pattern.Rational(3L, -4L)
  inspect(
    rat,
    content=(
      #|{ num: -3, den: 4 }
    ),
  )
}

///|
test "negative denominator normalization: -3/-4 -> 3/4" {
  let rat = @pattern.Rational(-3L, -4L)
  inspect(
    rat,
    content=(
      #|{ num: 3, den: 4 }
    ),
  )
}

///|
test "add: 1/2 + 1/3 = 5/6" {
  let result = r(1, 2) + r(1, 3)
  inspect(
    result,
    content=(
      #|{ num: 5, den: 6 }
    ),
  )
}

///|
test "sub: 3/4 - 1/4 = 1/2" {
  let result = r(3, 4) - r(1, 4)
  inspect(
    result,
    content=(
      #|{ num: 1, den: 2 }
    ),
  )
}

///|
test "mul: 2/3 * 3/4 = 1/2" {
  let result = r(2, 3) * r(3, 4)
  inspect(
    result,
    content=(
      #|{ num: 1, den: 2 }
    ),
  )
}

///|
test "div: 3/4 / 3/2 = 1/2" {
  let result = r(3, 4) / r(3, 2)
  inspect(
    result,
    content=(
      #|{ num: 1, den: 2 }
    ),
  )
}

///|
test "compare: 1/2 < 2/3" {
  let a = r(1, 2)
  let b = r(2, 3)
  assert_true(a < b)
  assert_true(b > a)
}

///|
test "compare: 2/4 == 1/2" {
  let a = r(2, 4)
  let b = r(1, 2)
  assert_true(a == b)
  assert_true(a.compare(b) == 0)
}

///|
test "floor: positive 7/4 = 1" {
  let result = r(7, 4).floor()
  inspect(result, content="1")
}

///|
test "floor: positive exact 4/2 = 2" {
  let result = r(4, 2).floor()
  inspect(result, content="2")
}

///|
test "floor: negative -7/4 = -2" {
  let result = r(-7, 4).floor()
  inspect(result, content="-2")
}

///|
test "floor: negative -4/4 = -1" {
  let result = r(-4, 4).floor()
  inspect(result, content="-1")
}

///|
test "from_int: 5 -> 5/1" {
  let rat = @pattern.Rational::from_int(5)
  inspect(
    rat,
    content=(
      #|{ num: 5, den: 1 }
    ),
  )
}

///|
test "to_double: 1/4 = 0.25" {
  let d = r(1, 4).to_double()
  inspect(d, content="0.25")
}

///|
test "panic zero denominator" {
  ignore(@pattern.Rational(1L, 0L))
}

///|
test "large clock fractions cancel shared factors before arithmetic" {
  let n = 1234567890121L
  let d = 22500000L
  let a = @pattern.Rational(n, d)
  assert_true(a + a == @pattern.Rational(n * 2L, d))
  assert_true(a - @pattern.Rational(-n, d) == @pattern.Rational(n * 2L, d))
  assert_true(a * @pattern.Rational(d, 7L) == @pattern.Rational(n, 7L))
  assert_true(a / @pattern.Rational(1L, d) == @pattern.Rational(n, 1L))
}

///|
test "comparison and floor do not overflow intermediate products" {
  let n = 9223372036854775807L
  let a = @pattern.Rational(n, 3L)
  let b = @pattern.Rational(n, 4L)
  assert_true(a > b)
  assert_true(@pattern.Rational(-n, 3L) < @pattern.Rational(-n, 4L))
  assert_eq(@pattern.Rational(-n, 3L).floor(), -3074457345618258603L)
}

///|
test "rational identities preserve large negative normalized values" {
  let value = @pattern.Rational(-9223372036854775807L, 7L)
  let zero = @pattern.Rational::from_int(0)
  let one = @pattern.Rational::from_int(1)
  assert_true(value + zero == value)
  assert_true(value - zero == value)
  assert_true(value * one == value)
  assert_true(value / one == value)
  assert_true(zero + value == value)
}

///|
test "panic division by zero rational" {
  ignore(@pattern.Rational::from_int(3) / @pattern.Rational::from_int(0))
}

///|
test "Rational::lcm returns None for zero or negative fractions" {
  let zero = @pattern.Rational::from_int(0)
  let half = r(1, 2)
  let third = r(1, 3)
  let neg_half = r(-1, 2)
  assert_eq(zero.lcm(zero), None)
  assert_eq(zero.lcm(half), None)
  assert_eq(half.lcm(zero), None)
  assert_eq(neg_half.lcm(third), None)
  assert_eq(half.lcm(neg_half), None)
  assert_eq(half.lcm(third), Some(r(1, 1)))
}

///|
test "Rational gcd handles Int64::min_value safely" {
  let min_val = -9223372036854775808L
  assert_eq(@pattern.Rational(0L, min_val), @pattern.Rational(0L, 1L))
  assert_eq(@pattern.Rational(min_val, min_val), @pattern.Rational(1L, 1L))
  let half_min = @pattern.Rational(min_val, 2L)
  assert_eq(half_min, @pattern.Rational(-4611686018427387904L, 1L))
  assert_eq(
    @pattern.Rational(min_val, -2L),
    @pattern.Rational(4611686018427387904L, 1L),
  )
  assert_eq(
    @pattern.Rational(2L, min_val),
    @pattern.Rational(-1L, 4611686018427387904L),
  )
  assert_eq(
    @pattern.Rational(-2L, min_val),
    @pattern.Rational(1L, 4611686018427387904L),
  )
  let sixth_min = @pattern.Rational(min_val, 6L)
  assert_eq(sixth_min, @pattern.Rational(-4611686018427387904L, 3L))
  let third_min = @pattern.Rational(min_val, 3L)
  assert_eq(third_min.num, min_val)
  assert_eq(third_min.den, 3L)
  assert_eq(
    @pattern.Rational(min_val, 1L) / @pattern.Rational(min_val, 1L),
    @pattern.Rational(1L, 1L),
  )
  assert_eq(
    @pattern.Rational(2L, 1L) / @pattern.Rational(min_val, 1L),
    @pattern.Rational(-1L, 4611686018427387904L),
  )
}

///|
test "panic Rational(1, Int64::min_value) overflow" {
  ignore(@pattern.Rational(1L, -9223372036854775808L))
}

///|
test "panic Rational(-1, Int64::min_value) overflow" {
  ignore(@pattern.Rational(-1L, -9223372036854775808L))
}

///|
test "panic Rational(Int64::min_value, -1) overflow" {
  ignore(@pattern.Rational(-9223372036854775808L, -1L))
}

///|
test "panic Rational division by Int64::min_value overflow" {
  ignore(
    @pattern.Rational(1L, 1L) / @pattern.Rational(-9223372036854775808L, 1L),
  )
}

///|
test "panic Rational division Int64::min_value by -1 overflow" {
  ignore(
    @pattern.Rational(-9223372036854775808L, 1L) / @pattern.Rational(-1L, 1L),
  )
}

///|
test "Rational::checked_neg handles normal values and Int64::min_value" {
  let max_val = 9223372036854775807L
  let min_val = -9223372036854775808L
  assert_eq(r(0, 1).checked_neg(), Some(r(0, 1)))
  assert_eq(r(3, 4).checked_neg(), Some(r(-3, 4)))
  assert_eq(r(-3, 4).checked_neg(), Some(r(3, 4)))
  assert_eq(
    @pattern.Rational(max_val, 1L).checked_neg(),
    Some(@pattern.Rational(-max_val, 1L)),
  )
  assert_eq(@pattern.Rational(min_val, 1L).checked_neg(), None)
  assert_eq(@pattern.Rational(min_val, 3L).checked_neg(), None)
}

///|
test "Rational::checked_add and checked_sub handle Int64 boundaries and exact cancellation" {
  let max_val = 9223372036854775807L
  let min_val = -9223372036854775808L
  let zero = @pattern.Rational::from_int(0)
  let one = @pattern.Rational::from_int(1)
  let neg_one = @pattern.Rational::from_int(-1)
  let max_r = @pattern.Rational(max_val, 1L)
  let min_r = @pattern.Rational(min_val, 1L)

  // Identities and exact boundaries
  assert_eq(max_r.checked_add(zero), Some(max_r))
  assert_eq(max_r.checked_add(one), None)
  assert_eq(max_r.checked_add(r(1, 2)), None)
  assert_eq(max_r.checked_sub(neg_one), None)
  assert_eq(min_r.checked_add(zero), Some(min_r))
  assert_eq(min_r.checked_sub(one), None)
  assert_eq(min_r.checked_add(neg_one), None)
  assert_eq(min_r.checked_add(one), Some(@pattern.Rational(-max_val, 1L)))
  assert_eq(min_r.checked_sub(min_r), Some(zero))
  assert_eq(neg_one.checked_sub(min_r), Some(max_r))
  assert_eq(zero.checked_sub(min_r), None)

  // 128-bit intermediate sum/difference that reduces back into Int64
  // (2^60)/6 + (2^60)/10 = (5*2^60 + 3*2^60)/30 = 2^63/30 = 2^62/15
  let p60 = 1152921504606846976L
  let p62 = 4611686018427387904L
  let a = @pattern.Rational(p60, 6L)
  let b = @pattern.Rational(p60, 10L)
  assert_eq(a.checked_add(b), Some(@pattern.Rational(p62, 15L)))

  // 65-bit intermediate products (overflow UInt64!) whose difference fits in Int64:
  // (-2^62)/5 + (2^62)/7 = (-7*2^62 + 5*2^62)/35 = -2^63/35 = I64_MIN/35
  assert_eq(
    @pattern.Rational(-p62, 5L).checked_add(@pattern.Rational(p62, 7L)),
    Some(@pattern.Rational(min_val, 35L)),
  )
  // Positive counterpart (+2^63/35) overflows Int64::max_value
  assert_eq(
    @pattern.Rational(p62, 5L).checked_add(@pattern.Rational(-p62, 7L)),
    None,
  )
  // (2^61)/5 - (2^61)/7 = 2^62/35 fits in Int64
  let p61 = 2305843009213693952L
  assert_eq(
    @pattern.Rational(p61, 5L).checked_sub(@pattern.Rational(p61, 7L)),
    Some(@pattern.Rational(p62, 35L)),
  )

  // Coprime large denominators whose product overflows Int64
  assert_eq(
    @pattern.Rational(1L, 4294967291L).checked_add(
      @pattern.Rational(1L, 4294967279L),
    ),
    None,
  )
}

///|
test "Rational::checked_mul and checked_div cross-cancel and detect overflow and div-by-zero" {
  let max_val = 9223372036854775807L
  let min_val = -9223372036854775808L
  let p62 = 4611686018427387904L
  let zero = @pattern.Rational::from_int(0)

  // Cross-cancellation avoids unnecessary intermediate overflow
  assert_eq(
    @pattern.Rational(max_val, 1L).checked_mul(@pattern.Rational(1L, max_val)),
    Some(r(1, 1)),
  )
  assert_eq(
    @pattern.Rational(min_val, 3L).checked_mul(@pattern.Rational(3L, 2L)),
    Some(@pattern.Rational(-p62, 1L)),
  )
  assert_eq(
    @pattern.Rational(min_val, 3L).checked_mul(@pattern.Rational(-3L, 2L)),
    Some(@pattern.Rational(p62, 1L)),
  )

  // Mul overflows
  assert_eq(
    @pattern.Rational(min_val, 1L).checked_mul(@pattern.Rational(-1L, 1L)),
    None,
  )
  assert_eq(
    @pattern.Rational(max_val, 1L).checked_mul(@pattern.Rational(2L, 1L)),
    None,
  )
  assert_eq(
    @pattern.Rational(1L, max_val).checked_mul(@pattern.Rational(1L, 2L)),
    None,
  )

  // Div by zero and boundaries
  assert_eq(r(3, 4).checked_div(zero), None)
  assert_eq(zero.checked_div(zero), None)
  assert_eq(
    @pattern.Rational(min_val, 1L).checked_div(@pattern.Rational(min_val, 1L)),
    Some(r(1, 1)),
  )
  assert_eq(
    @pattern.Rational(min_val, 1L).checked_div(@pattern.Rational(-1L, 1L)),
    None,
  )
  assert_eq(
    @pattern.Rational(1L, 1L).checked_div(@pattern.Rational(min_val, 1L)),
    None,
  )
  assert_eq(
    @pattern.Rational(2L, 1L).checked_div(@pattern.Rational(min_val, 1L)),
    Some(@pattern.Rational(-1L, p62)),
  )
}

///|
test "panic Rational add overflow" {
  ignore(@pattern.Rational(9223372036854775807L, 1L) + r(1, 1))
}

///|
test "panic Rational sub overflow" {
  ignore(@pattern.Rational(-9223372036854775808L, 1L) - r(1, 1))
}

///|
test "panic Rational mul overflow" {
  ignore(@pattern.Rational(9223372036854775807L, 1L) * r(2, 1))
}

///|
fn big_gcd_signed(a : @bigint.BigInt, b : @bigint.BigInt) -> @bigint.BigInt {
  let zero = @bigint.BigInt::from_int(0)
  let mut x = if a < zero { -a } else { a }
  let mut y = if b < zero { -b } else { b }
  while y != zero {
    let t = y
    y = x % y
    x = t
  }
  x
}

///|
fn big_to_rational(
  num : @bigint.BigInt,
  den : @bigint.BigInt,
) -> @pattern.Rational? {
  let zero = @bigint.BigInt::from_int(0)
  guard den != zero else { return None }
  let (n, d) = if den < zero { (-num, -den) } else { (num, den) }
  if n == zero {
    return Some(@pattern.Rational::from_int(0))
  }
  let g = big_gcd_signed(n, d)
  let rn = n / g
  let rd = d / g
  let min_i64 = @bigint.BigInt::from_int64(-9223372036854775808L)
  let max_i64 = @bigint.BigInt::from_int64(9223372036854775807L)
  guard rn >= min_i64 && rn <= max_i64 && rd <= max_i64 else { return None }
  Some(@pattern.Rational(rn.to_int64(), rd.to_int64()))
}

///|
let prop_num_pool : Array[Int64] = [
  0L, 1L, -1L, 2L, -2L, 3L, -3L, 5L, -7L, 12L, -15L, 2147483647L, -2147483648L, 4294967291L,
  -4294967291L, 1152921504606846976L, -1152921504606846976L, 2305843009213693952L,
  -2305843009213693952L, 4611686018427387904L, -4611686018427387904L, 9223372036854775806L,
  -9223372036854775807L, 9223372036854775807L, -9223372036854775808L,
]

///|
let prop_den_pool : Array[Int64] = [
  1L, 2L, 3L, 4L, 5L, 6L, 7L, 10L, 12L, 15L, 90L, 48000L, 2147483647L, 4294967279L,
  4294967291L, 4611686018427387903L, 9223372036854775783L, 9223372036854775807L,
]

///|
fn pick_rational(seed_n : Int32, seed_d : Int32) -> @pattern.Rational {
  let n = prop_num_pool[(seed_n & 0x7fffffff) % prop_num_pool.length()]
  let d = prop_den_pool[(seed_d & 0x7fffffff) % prop_den_pool.length()]
  @pattern.Rational(n, d)
}

///|
test "prop: checked Rational arithmetic matches exact BigInt model" {
  @qc.quick_check_fn(
    fn(inputs : (Int32, Int32, Int32, Int32)) {
      let (an, ad, bn, bd) = inputs
      let a = pick_rational(an, ad)
      let b = pick_rational(bn, bd)
      let ba_n = @bigint.BigInt::from_int64(a.num)
      let ba_d = @bigint.BigInt::from_int64(a.den)
      let bb_n = @bigint.BigInt::from_int64(b.num)
      let bb_d = @bigint.BigInt::from_int64(b.den)

      let expected_add = big_to_rational(ba_n * bb_d + bb_n * ba_d, ba_d * bb_d)
      let expected_sub = big_to_rational(ba_n * bb_d - bb_n * ba_d, ba_d * bb_d)
      let expected_mul = big_to_rational(ba_n * bb_n, ba_d * bb_d)
      let expected_div = big_to_rational(ba_n * bb_d, ba_d * bb_n)
      let expected_neg = big_to_rational(-ba_n, ba_d)

      a.checked_add(b) == expected_add &&
      a.checked_sub(b) == expected_sub &&
      a.checked_mul(b) == expected_mul &&
      a.checked_div(b) == expected_div &&
      a.checked_neg() == expected_neg
    },
    max_success=2000,
  )
}

///|
test "TimeMap and gate queries do not wrap or panic near Int64::max_value" {
  let max_val = 9223372036854775807L
  let near_max = @pattern.TimeSpan(
    @pattern.Rational(max_val - 2L, 1L),
    @pattern.Rational(max_val, 1L),
  )
  let big_scale = @pattern.TimeScale::new(@pattern.Rational(1000000L, 1L)).unwrap()
  let fast_pat = @pattern.Pat::pure(1).fast(big_scale)
  assert_eq(fast_pat.query(near_max).length(), 0)

  let rev_pat = @pattern.Pat::pure(1).rev()
  assert_eq(rev_pat.query(near_max).length(), 0)

  let seq_pat = @pattern.sequence([@pattern.Pat::pure(1), @pattern.Pat::pure(2)])
  assert_eq(seq_pat.query(near_max).length(), 0)

  let gated = @pattern.Pat::pure(1).gate(
    @pattern.GateFraction::new(r(1, 3)).unwrap(),
  )
  let at_max = @pattern.TimeSpan(
    @pattern.Rational(max_val - 1L, 1L),
    @pattern.Rational(max_val, 1L),
  )
  assert_eq(gated.query(at_max).length(), 0)
}

///|
test "ControlTrace evaluation returns absent instead of wrapping near Int64 extremes" {
  let max_val = 9223372036854775807L
  let min_val = -9223372036854775808L
  let ramp_id = @identity.PatternNodeId::from_string("ramp")
  let rev_id = @identity.PatternNodeId::from_string("rev")
  let seq_id = @identity.PatternNodeId::from_string("seq")
  let note_id = @identity.PatternNodeId::from_string("note")
  let merge_id = @identity.PatternNodeId::from_string("merge")
  let epoch = @identity.SourceEpoch::SourceEpoch(1L)
  let source = @identity.SourceAtomId::SourceAtomId(epoch, 1L)
  let ramp : @pattern.PatternDoc[@pattern.ControlMap] = @pattern.PatternDoc::continuous(
    id=ramp_id,
    key=Lpf,
    f=(t, _) => t,
    signature="t",
    source=Some(source),
  )
  let note_source = @identity.SourceAtomId::SourceAtomId(epoch, 2L)
  let note : @pattern.PatternDoc[@pattern.ControlMap] = @pattern.PatternDoc::atom(
    id=note_id,
    source_atom=note_source,
    value=@pattern.ControlMap::empty(),
  )
  let rev_doc = @pattern.PatternDoc::merge_control(
    id=merge_id,
    left=note,
    right=ramp.rev(id=rev_id),
  )
  let rev_snap = rev_doc.lower_tracked()
  let rev_trace = rev_snap.control_traces(source)[0]
  assert_true(rev_trace.value_at(@pattern.Rational(max_val, 1L)).is_absent())
  assert_true(
    rev_trace.value_before(@pattern.Rational(min_val, 1L)).is_absent(),
  )

  let ramp2_id = @identity.PatternNodeId::from_string("ramp2")
  let ramp2 : @pattern.PatternDoc[@pattern.ControlMap] = @pattern.PatternDoc::continuous(
    id=ramp2_id,
    key=Lpf,
    f=(t, _) => t,
    signature="t",
    source=Some(source),
  )
  let seq_doc = @pattern.PatternDoc::merge_control(
    id=merge_id,
    left=note,
    right=@pattern.PatternDoc::sequence(id=seq_id, docs=[ramp, ramp2]),
  )
  let seq_snap = seq_doc.lower_tracked()
  let events = seq_snap.query_for_entry(
    0,
    @pattern.TimeSpan(
      @pattern.Rational::from_int(0),
      @pattern.Rational::from_int(1),
    ),
  )
  let seq_reader = events[0].controls().reader(Lpf).unwrap()
  assert_true(seq_reader(max_val, 1L).is_absent())
  assert_true(seq_reader(min_val, 1L).is_absent())
}
