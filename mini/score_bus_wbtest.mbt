///|
fn sample_bus(
  reader : @build.BusReader,
  w : FixedArray[Int32],
  route : Int32,
  key : @control.Control,
  num : Int64,
  den : Int64,
  entered : @time.Rational,
) -> @control.ControlValue {
  let t = @time.Rational(num, den)
  let time = @build.position(t.num, t.den)
  @build.read_mixed(
    reader,
    w,
    route,
    key,
    @build.components(time).0,
    @build.components(time).1,
    @build.components(time).2,
    entered.num,
    entered.den,
  )
}

///|
/// Document signals convert absolute time to Double before taking the phase.
/// Bound only that rounding difference, in units of the signal's range.
fn same_sample(
  w : FixedArray[Int32],
  route : Int32,
  key : @control.Control,
  time : @time.Rational,
  actual : Double?,
  expected : Double?,
) -> Bool {
  if actual == expected {
    return true
  }
  guard actual is Some(a) && expected is Some(b) else { return false }
  for cursor = -route; cursor != 0; cursor = w[cursor] {
    let op = w[cursor + 1]
    if w[op] != 25 || score_controls[w[op + 6]] != key {
      continue
    }
    let p = w[op + 5]
    if w[p] == 9 && w[p + 5] != @build.SQUARE {
      let span = (score_i64(w, p + 8).reinterpret_as_double() -
      score_i64(w, p + 6).reinterpret_as_double()).abs()
      return (a - b).abs() <=
        16.0 *
        2.220446049250313e-16 *
        (1.0 + time.floor().abs().to_double()) *
        span
    }
  }
  false
}

///|
test "packed control samples agree with document buses across slots, mirrors and signed cycles" {
  let reader = @build.bus_reader()
  let zero = @time.Rational(0L, 1L)
  for
    text in [
      "note(\"60\").gain(\"0.25@2 [~ 1] 0.5(2,5),~ 0.125\").rev().fadeOut(4).fast(3)",
      "note(\"60\").gain(\"[0.1 0.2]/2 0.3*3 [0.4 ~ 0.5]@3\").slow(2).rev()", "note(\"60\").gain(\"1(3,8,2) 0.5(2,4)\").rev().rev()",
      "note(\"60\").gain(\"0.25 0.75,~ [1 ~]*3\").fast(3)", "note(\"60\").gain(saw).gain(\"1 ~\").rev()",
      "note(\"60\").gain(square.slow(2)).rev().fast(3)", "note(\"60\").gain(sine.range(0.25,0.75)).slow(3)",
    ] {
    let w = rank_score(text).words
    let route = @build.route_root(w, w[15])
    guard PlaybackInput::text(text).lower() is Pattern(snapshot) else {
      fail("expected loop")
    }
    let event = snapshot.query(@pattern.TimeSpan(zero, one_cycle))[0]
    let read = event.controls().reader(Gain).unwrap()
    for i in -240..<=240 {
      let t = @time.Rational(i.to_int64(), 120L)
      let actual = sample_bus(reader, w, route, Gain, i.to_int64(), 120L, zero)
      assert_true(
        same_sample(w, route, Gain, t, actual.get(), read(t.num, t.den).get()),
        msg="\{text} at \{t}",
      )
    }
  }
}

///|
test "weighted comparisons retain bits beyond Double and signed cross-products" {
  @qc.quick_check_fn_error(
    fn(input : (UInt64, UInt64, UInt32, UInt32)) raise {
      let den = (input.0 >> 1).reinterpret_as_int64().max(1L)
      let phase = (input.1 >> 1).reinterpret_as_int64() % den
      let total = (input.2 >> 1).to_int64().max(1L)
      let bound = (input.3 >> 1).to_int64() % total
      let expected = @time.Rational(phase, den).compare_fraction(bound, total)
      assert_eq(@clock_grid.compare_slot(phase, total, den, bound), expected)
      true
    },
    max_success=500,
  )
  let reader = @build.bus_reader()
  let w = rank_score("note(\"60\").gain(\"0 1\")").words
  let route = @build.route_root(w, w[15])
  for delta in [-1L, 0L, 1L] {
    let value = sample_bus(
      reader,
      w,
      route,
      Gain,
      (1L << 60) + delta,
      1L << 61,
      one_cycle,
    )
    assert_eq(value.get(), Some(if delta < 0L { 0.0 } else { 1.0 }))
  }
}

///|
test "a large absolute cycle does not round saw up to the next cycle" {
  let w = rank_score("note(\"60\").gain(saw)").words
  let value = sample_bus(
    @build.bus_reader(),
    w,
    @build.route_root(w, w[15]),
    Gain,
    100000000L * 720000000L - 1L,
    720000000L,
    one_cycle,
  )
  assert_eq(value.get(), Some(719999999.0 / 720000000.0))
}

///|
test "opaque material cannot hide an over-deep control clock" {
  for depth in [63, 64, 65] {
    let defs = Array::makei(depth - 1, i => "let a\{i+1}=a\{i}.rev();").join("")
    let text = "let a0=note(\"60\").gain(saw);\{defs}a\{depth-1}.jux(rev())"
    let result = Ok(rank_score(text)) catch { e => Err(e) }
    if depth > 64 {
      assert_true(result is Err(OverLimit(Nesting(64))))
    } else {
      let w = result.unwrap().words
      let table = @build.route_root(w, w[15])
      let value = sample_bus(
        @build.bus_reader(),
        w,
        w[table + 1],
        Gain,
        1L,
        4L,
        one_cycle,
      )
      assert_eq(value.get(), Some(if depth == 64 { 0.25 } else { 0.75 }))
    }
  }
}
