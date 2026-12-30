///|
fn read_serial(words : FixedArray[Int32], i : Int32) -> Int64 {
  words[i + 1].to_int64() * 4294967296L + (words[i].to_int64() & 4294967295L)
}

///|
test "a serial never leaves a half-written word pair" {
  let writer : ScoreWriter = { words: FixedArray::make(3, 77), used: 0, }
  writer.write_int64(9007199254740991L, 0)
  assert_eq(read_serial(writer.words, 0), 9007199254740991L)
  let result = Ok(writer.write_int64(1L, 42)) catch { e => Err(e) }
  assert_true(result is Err(OverLimit(Exhausted(CompiledSize, 42))))
  assert_eq(writer.used, 2)
  assert_eq(writer.words[2], 77)
}

///|
test "exact_arrangement_peak handles boundary ties, 128 repeating occurrences, and saturation" {
  let w = @time.Rational::from_int(1)
  fn span(i : Int32) -> @time.Span {
    @time.Span(@time.Rational::from_int(i), @time.Rational::from_int(i + 1))
  }
  fn cost(events : Double, calls : Double) -> SectionCost {
    {
      events: Spend(events, fixed=events),
      work: Spend(calls, fixed=calls),
      width: 1.0,
      layers: [],
    }
  }
  // [0, 1) and [2, 3) with window_span = 1: open_start(B) = 1 == end_(A).
  // Half-open windows cannot intersect both, so peak is 150, not 300.
  let separated_spans = [span(0), span(2)]
  let peak = exact_arrangement_peak(
    separated_spans,
    ["a", "b"],
    Map([("a", cost(150.0, 1000.0)), ("b", cost(150.0, 1000.0))]),
    @time.Rational::from_int(3),
    false,
    w,
  )
  assert_eq(peak.events.value, 150.0)
  assert_eq(peak.work.value, 1000.0)

  // 128 sequential repeating occurrences touch at most two adjacent parts.
  let many_spans = Array::makei(128, span)
  let many_names = ReadOnlyArray::from_array(Array::make(128, "s"))
  let many_peak = exact_arrangement_peak(
    many_spans,
    many_names,
    Map([("s", cost(10.0, 50.0))]),
    @time.Rational::from_int(128),
    true,
    @time.Rational(1L, 90L),
  )
  assert_eq(many_peak.events.value, 20.0)
  assert_eq(many_peak.work.value, 100.0)

  // The useful count is exact even when the estimated cost is fractional.
  let per_use = 2.0 + 256.0 / 90.0
  let copies_spans = Array::make(96, separated_spans[0])
  let copies_names = ReadOnlyArray::from_array(Array::make(96, "s"))
  let copies_peak = exact_arrangement_peak(
    copies_spans,
    copies_names,
    Map([("s", cost(per_use, 1.0))]),
    w,
    false,
    w,
  )
  assert_true((copies_peak.events.value - 96.0 * per_use).abs() < 1.0e-9)
  assert_eq(copies_peak.events.active.length(), 96)

  // Laps past the old cap of 16385 stay exact. Laps that saturate are no
  // measurement, and leave a cost of zero at zero.
  let one_span = [span(0)]
  let one_name : ReadOnlyArray[String] = ["s"]
  for
    row in [
      (20000L, 40000.0),
      (COST_LIMIT.to_int64() - 2L, (COST_LIMIT - 2).to_double() * 2.0),
      (COST_LIMIT.to_int64() * 2L, 1.0 / 0.0),
    ] {
    let (laps, total) = row
    let lap_peak = exact_arrangement_peak(
      one_span,
      one_name,
      Map([("s", cost(0.0, 2.0))]),
      w,
      true,
      @time.Rational(laps, 1L),
    )
    // A window of whole laps also touches the lap across its seam.
    assert_eq(
      lap_peak.work.value,
      if total.is_inf() {
        total
      } else {
        total + 2.0
      },
    )
    assert_eq(lap_peak.events.value, 0.0)
  }
  // So does a cost too large to measure.
  let endless = exact_arrangement_peak(
    one_span,
    one_name,
    Map([("s", cost(1.0 / 0.0, 1.0))]),
    w,
    false,
    w,
  )
  assert_eq(endless.events.value, 1.0 / 0.0)
}

///|
test "DelayConfig and MasterConfig reject out-of-range and non-finite values" {
  let nan = 0.0 / 0.0
  let inf = 1.0 / 0.0
  assert_true(
    (Ok(DelayConfig(left_beats=0.0)) catch { e => Err(e) })
    is Err(Invalid(None, _)),
  )
  assert_true(
    (Ok(DelayConfig(left_beats=-1.0)) catch { e => Err(e) })
    is Err(Invalid(None, _)),
  )
  assert_true(
    (Ok(DelayConfig(left_beats=nan)) catch { e => Err(e) })
    is Err(Invalid(None, _)),
  )
  assert_true(
    (Ok(DelayConfig(left_beats=inf)) catch { e => Err(e) })
    is Err(Invalid(None, _)),
  )
  assert_true(
    (Ok(DelayConfig(right_beats=0.0)) catch { e => Err(e) })
    is Err(Invalid(None, _)),
  )
  assert_true(
    (Ok(DelayConfig(right_beats=nan)) catch { e => Err(e) })
    is Err(Invalid(None, _)),
  )
  assert_true(
    (Ok(DelayConfig(feedback=-0.1)) catch { e => Err(e) })
    is Err(Invalid(None, _)),
  )
  assert_true(
    (Ok(DelayConfig(feedback=0.96)) catch { e => Err(e) })
    is Err(Invalid(None, _)),
  )
  assert_true(
    (Ok(DelayConfig(feedback=2.0)) catch { e => Err(e) })
    is Err(Invalid(None, _)),
  )
  assert_true(
    (Ok(DelayConfig(feedback=nan)) catch { e => Err(e) })
    is Err(Invalid(None, _)),
  )
  assert_true(
    (Ok(DelayConfig(damping=-0.1)) catch { e => Err(e) })
    is Err(Invalid(None, _)),
  )
  assert_true(
    (Ok(DelayConfig(damping=0.96)) catch { e => Err(e) })
    is Err(Invalid(None, _)),
  )
  assert_true(
    (Ok(DelayConfig(damping=nan)) catch { e => Err(e) })
    is Err(Invalid(None, _)),
  )
  assert_true(
    (Ok(MasterConfig(drive=-0.1)) catch { e => Err(e) })
    is Err(Invalid(None, _)),
  )
  assert_true(
    (Ok(MasterConfig(drive=2.0)) catch { e => Err(e) }) is Err(Invalid(None, _)),
  )
  assert_true(
    (Ok(MasterConfig(drive=nan)) catch { e => Err(e) }) is Err(Invalid(None, _)),
  )
  assert_true(
    (Ok(MasterConfig(compression=-0.1)) catch { e => Err(e) })
    is Err(Invalid(None, _)),
  )
  assert_true(
    (Ok(MasterConfig(compression=1.1)) catch { e => Err(e) })
    is Err(Invalid(None, _)),
  )
  assert_true(
    (Ok(MasterConfig(compression=inf)) catch { e => Err(e) })
    is Err(Invalid(None, _)),
  )
  // Valid boundary values succeed
  let d = DelayConfig(
    left_beats=0.5,
    right_beats=1.5,
    feedback=0.95,
    damping=0.95,
  )
  assert_eq(d.feedback, 0.95)
  let m = MasterConfig(drive=1.0, compression=1.0)
  assert_eq(m.drive, 1.0)
}
