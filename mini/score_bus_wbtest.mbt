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
  let time = @build.position(t.numerator, t.denominator)
  @build.read_mixed(
    reader,
    w,
    route,
    key,
    @build.components(time).0,
    @build.components(time).1,
    @build.components(time).2,
    entered.numerator,
    entered.denominator,
  )
}

///|
test "packed control samples agree with ScoreVM across slots, mirrors and signed cycles" {
  let reader = @build.bus_reader()
  let zero = @time.Rational(0L, 1L)
  let eps = @time.Rational(1L, 1000000L)
  let vm = @score.ScoreVM()
  for
    text in [
      "note(\"60\").gain(\"0.25@2 [~ 1] 0.5(2,5),~ 0.125\").rev().fadeOut(4).fast(3)",
      "note(\"60\").gain(\"[0.1 0.2]/2 0.3*3 [0.4 ~ 0.5]@3\").slow(2).rev()", "note(\"60\").gain(\"1(3,8,2) 0.5(2,4)\").rev().rev()",
      "note(\"60\").gain(\"0.25 0.75,~ [1 ~]*3\").fast(3)", "note(\"60\").gain(saw).gain(\"1 ~\").rev()",
      "note(\"60\").gain(square.slow(2)).rev().fast(3)", "note(\"60\").gain(sine.range(0.25,0.75)).slow(3)",
    ] {
    let w = rank_score(text).words
    let route = @build.route_root(w, w[15])
    let program = PlaybackInput::text(text).compile_program()
    for i in -240..<=240 {
      let t = @time.Rational(i.to_int64(), 120L)
      let events = vm.events(program, during=@time.Span(t, t + eps))
      let expected = events[0].value.controls.get(Gain)
      let actual = sample_bus(reader, w, route, Gain, i.to_int64(), 120L, zero)
      assert_true(actual.get() == expected, msg="\{text} at \{t}")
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
      let expected = Compare::compare(
        @time.Rational(phase, den),
        @time.Rational(bound, total),
      )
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

///|
test "signal shape and executable agree at late saw and sub-ulp square boundaries" {
  let zero = @time.Rational::from_int(0)
  let reader = @build.bus_reader()
  for
    (shape, signal_shape, t, expected) in [
      (
        "saw",
        @score.SignalShape::Saw,
        @time.Rational(100000000L * 720000000L - 1L, 720000000L),
        719999999.0 / 720000000.0,
      ),
      (
        "square",
        @score.SignalShape::Square,
        @time.Rational((1L << 60) - 1L, 1L << 61),
        0.0,
      ),
      ("square", @score.SignalShape::Square, @time.Rational(1L, 2L), 1.0),
      (
        "square",
        @score.SignalShape::Square,
        @time.Rational((1L << 60) + 1L, 1L << 61),
        1.0,
      ),
    ] {
    let text = "note(\"60\").gain(\{shape})"
    let w = rank_score(text).words
    let route = @build.route_root(w, w[15])
    let actual = sample_bus(
      reader,
      w,
      route,
      Gain,
      t.numerator,
      t.denominator,
      zero,
    )
    assert_eq(actual.get(), Some(expected))
    let program = PlaybackInput::text(text).compile_program()
    assert_eq(program.buses.length(), 1)
    assert_eq(program.buses[0].shape.name(), signal_shape.name())
    assert_eq(program.buses[0].sample_at(t), expected)
  }
}
