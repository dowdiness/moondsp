///|
fn make_wb_clock(
  bpm~ : Double = 120.0,
  sample_rate_hz~ : Double = 48000.0,
) -> @transport.Clock raise {
  @transport.Clock::at_start(
    @transport.Tempo(bpm),
    @transport.SampleRate(sample_rate_hz),
  )
}

///|
fn span_of(
  begin_num : Int64,
  begin_den : Int64,
  end_num : Int64,
  end_den : Int64,
) -> @pattern.TimeSpan {
  @pattern.TimeSpan(
    @time.Rational(begin_num, begin_den),
    @time.Rational(end_num, end_den),
  )
}

///|
test "parse_gate_policy: absent GateRatio yields Play(Full)" {
  let controls = @pattern.Controls::fixed(@pattern.ControlMap::empty())
  assert_true(parse_gate_policy(controls) is Some(Play(Full)))
}

///|
test "parse_gate_policy: GateRatio 1.0 yields Play(Full)" {
  let controls = @pattern.Controls::fixed(
    @pattern.ControlMap::single(GateRatio, 1.0),
  )
  assert_true(parse_gate_policy(controls) is Some(Play(Full)))
}

///|
test "parse_gate_policy: GateRatio 0.0 without Hold yields Skip" {
  let controls = @pattern.Controls::fixed(
    @pattern.ControlMap::single(GateRatio, 0.0),
  )
  assert_true(parse_gate_policy(controls) is Some(Skip))
}

///|
test "parse_gate_policy: Hold overrides GateRatio 0.0 to Play(Full)" {
  let controls = @pattern.Controls::fixed(
    @pattern.ControlMap::single(GateRatio, 0.0).set(Hold, 0.25),
  )
  assert_true(parse_gate_policy(controls) is Some(Play(Full)))
}

///|
test "parse_gate_policy: open-unit GateRatio yields Play(Scaled(ratio))" {
  let expected = @voice_runtime.OpenUnitRatio::from_double(0.375).unwrap()
  let controls = @pattern.Controls::fixed(
    @pattern.ControlMap::single(GateRatio, 0.375),
  )
  assert_true(
    parse_gate_policy(controls) is Some(Play(Scaled(ratio))) &&
    ratio == expected,
  )
}

///|
test "parse_gate_policy: out-of-range GateRatio returns None" {
  for bad in [-0.1, 1.01, 1.0 / 0.0, -1.0 / 0.0] {
    let controls = @pattern.Controls::fixed(
      @pattern.ControlMap::single(GateRatio, bad),
    )
    assert_true(parse_gate_policy(controls) is None)
  }
}

///|
test "resolve_note_release: EventEnd with Full yields MusicalEnd release" {
  // At 120 BPM and 48 kHz, 1 cycle = 2.0 s = 96,000 samples.
  let clock = make_wb_clock()
  let whole = span_of(0L, 1L, 1L, 2L)
  guard resolve_note_release(NotHeld, 0L, whole, Full, 48000.0, clock)
    is Some(rel) else {
    fail("expected MusicalEnd release")
  }
  assert_true(rel.kind() is MusicalEnd)
  @debug.assert_eq(rel.end_sample(), 48000L)
  assert_true(rel.musical_begin() is None)
  assert_true(rel.musical_end() is Some(end_) && end_.0 == whole.end_)
}

///|
test "resolve_note_release: EventEnd with Scaled yields Scaled release" {
  let clock = make_wb_clock()
  // [1/4, 3/4) -> samples [24_000, 72_000), duration = 48_000; 0.25 -> +12_000 = 36_000.
  let whole = span_of(1L, 4L, 3L, 4L)
  let ratio = @voice_runtime.OpenUnitRatio::from_double(0.25).unwrap()
  guard resolve_note_release(
      NotHeld,
      24000L,
      whole,
      Scaled(ratio),
      48000.0,
      clock,
    )
    is Some(rel) else {
    fail("expected Scaled release")
  }
  assert_true(rel.kind() is Scaled)
  @debug.assert_eq(rel.end_sample(), 36000L)
  assert_true(rel.musical_begin() is Some(begin) && begin.0 == whole.begin)
  assert_true(rel.musical_end() is Some(end_) && end_.0 == whole.end_)
  @debug.assert_eq(rel.gate_ratio(), ratio)
}

///|
test "resolve_note_release: AfterSeconds yields Fixed release and ignores SpanGate" {
  let clock = make_wb_clock()
  // whole.begin = 1/4 cycle -> 24_000 samples; hold = 0.5 s at 48 kHz -> 24_000 samples.
  let whole = span_of(1L, 4L, 3L, 4L)
  let ratio = @voice_runtime.OpenUnitRatio::from_double(0.25).unwrap()
  for span_gate in ([Full, Scaled(ratio)] : Array[SpanGate]) {
    guard resolve_note_release(
        Held(0.5),
        24000L,
        whole,
        span_gate,
        48000.0,
        clock,
      )
      is Some(rel) else {
      fail("expected Fixed release")
    }
    assert_true(rel.kind() is Fixed)
    @debug.assert_eq(rel.end_sample(), 48000L)
    assert_true(rel.musical_begin() is None)
    assert_true(rel.musical_end() is None)
  }
}

///|
test "resolve_note_release: AfterSeconds rounds fractional hold up to next sample" {
  let clock = make_wb_clock()
  let whole = span_of(0L, 1L, 1L, 2L)
  // 1.5 samples at 48 kHz -> ceiling is 2 samples.
  guard resolve_note_release(
      Held(1.5 / 48000.0),
      0L,
      whole,
      Full,
      48000.0,
      clock,
    )
    is Some(rel) else {
    fail("expected Fixed release")
  }
  assert_true(rel.kind() is Fixed)
  @debug.assert_eq(rel.end_sample(), 2L)
}

///|
test "resolve_note_release: unreachable EventEnd span yields None" {
  let clock = make_wb_clock()
  let ratio = @voice_runtime.OpenUnitRatio::from_double(0.5).unwrap()
  // Unreachable end_ (negative or beyond FASTEST_SCALE limit).
  let neg_end = span_of(0L, 1L, -1L, 1L)
  let huge_end = span_of(0L, 1L, 9223372036854775807L, 1L)
  for whole in [neg_end, huge_end] {
    assert_true(
      resolve_note_release(NotHeld, 0L, whole, Full, 48000.0, clock) is None,
    )
    assert_true(
      resolve_note_release(NotHeld, 0L, whole, Scaled(ratio), 48000.0, clock)
      is None,
    )
  }
  // Reachable end_ but unreachable begin on Scaled path.
  let neg_begin = span_of(-1L, 1L, 1L, 2L)
  assert_true(
    resolve_note_release(NotHeld, 0L, neg_begin, Scaled(ratio), 48000.0, clock)
    is None,
  )
}

///|
test "carry: a physical hold starts at dispatch even after a tempo cut" {
  let clock = make_wb_clock()
  let whole = span_of(255L, 192000L, 1L, 2L)
  assert_true(clock.advance(128U) is Completed)
  clock.set_tempo(@transport.Tempo(30.0))
  assert_eq(clock.sample_at(@transport.reachable(whole.begin).unwrap()), 126L)
  let release = resolve_note_release(
    Held(0.5),
    128L,
    whole,
    Full,
    48000.0,
    clock,
  ).unwrap()
  assert_eq(release.end_sample(), 24128L)
}

///|
test "resolve_note_release: AfterSeconds Int64 end_sample overflow yields None" {
  let clock = make_wb_clock()
  // Reachable onset at cycle 1000 (start = 96_000_000 samples).
  // Choose hold_seconds so physical_samples is just below Int64::max_value,
  // ensuring start + samples overflows Int64 without relying on float-to-int saturation.
  let whole = span_of(1000L, 1L, 1001L, 1L)
  let near_max_seconds = 9223372036854770000.0 / 48000.0
  assert_true(
    resolve_note_release(
      Held(near_max_seconds),
      96000000L,
      whole,
      Full,
      48000.0,
      clock,
    )
    is None,
  )
}
