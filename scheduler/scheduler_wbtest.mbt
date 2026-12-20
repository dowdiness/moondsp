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
#derive(Debug)
priv enum GateInput {
  Absent
  PosZero
  NegZero
  Open(Double)
  One
  OutOfRange(Double)
}

///|
impl @feat.Enumerable for GateInput with fn enumerate() {
  @feat.finite(
    @list.List([
      GateInput::Absent,
      GateInput::PosZero,
      GateInput::NegZero,
      GateInput::Open(0.375),
      GateInput::Open(0.88),
      GateInput::One,
      GateInput::OutOfRange(-0.1),
      GateInput::OutOfRange(1.01),
      GateInput::OutOfRange(1.0 / 0.0),
      GateInput::OutOfRange(-1.0 / 0.0),
    ]),
  )
}

///|
test "parse_gate_policy: total specification over gate ratio, hold, and extra controls" {
  @feat.small_check_error(
    (input : (GateInput, (Bool, Bool))) => {
      let (gate, (with_hold, with_extra)) = input
      let mut cmap = @pattern.ControlMap::empty()
      if with_extra {
        cmap = cmap.set(Note, 60.0).set(Gain, 0.8)
      }
      if with_hold {
        cmap = cmap.set(Hold, 0.25)
      }
      match gate {
        Absent => ()
        PosZero => cmap = cmap.set(GateRatio, 0.0)
        NegZero => cmap = cmap.set(GateRatio, -0.0)
        Open(r) => cmap = cmap.set(GateRatio, r)
        One => cmap = cmap.set(GateRatio, 1.0)
        OutOfRange(bad) => cmap = cmap.set(GateRatio, bad)
      }
      let policy = parse_gate_policy(@pattern.Controls::fixed(cmap))
      match gate {
        Absent | One => assert_true(policy is Play(Full))
        PosZero | NegZero =>
          if with_hold {
            assert_true(policy is Play(Full))
          } else {
            assert_true(policy is Skip)
          }
        Open(r) => {
          let expected = @voice_runtime.OpenUnitRatio::from_double(r).unwrap()
          assert_true(policy is Play(Scaled(ratio)) && ratio == expected)
        }
        OutOfRange(_) => assert_true(policy is Reject)
      }
    },
    max_size=40,
  )
}

///|
#derive(Debug)
priv enum MusicalReleaseCase {
  Reachable(Double, Int64, Int64, Int64, Double?)
  NegativeEnd(Int64, Double?)
  HugeEnd(Double?)
  NegativeBeginScaled(Int64, Double)
}

///|
impl @cqc.Arbitrary for MusicalReleaseCase with fn arbitrary(size, rs) {
  let gen_opt_ratio = @cqc.frequency([
    (1, @cqc.pure(None)),
    (
      1,
      @cqc.int_range(1, 999, inclusive=true).map(k => {
        Some(k.to_double() / 1000.0)
      }),
    ),
  ])
  let gen_reach = @cqc.int_range(60, 240, inclusive=true)
    .zip(@cqc.int_range(1, 8, inclusive=true))
    .zip_with3(
      @cqc.int_range(0, 15, inclusive=true).zip(
        @cqc.int_range(1, 8, inclusive=true),
      ),
      gen_opt_ratio,
      (bpm_den, b_len, opt_r) => {
        let (bpm, den) = bpm_den
        let (b, len) = b_len
        MusicalReleaseCase::Reachable(
          bpm.to_double(),
          b.to_int64(),
          (b + len).to_int64(),
          den.to_int64(),
          opt_r,
        )
      },
    )
  let gen_neg_end = @cqc.int_range(1, 999, inclusive=true).zip_with(
    gen_opt_ratio,
    (k, r) => MusicalReleaseCase::NegativeEnd(-k.to_int64(), r),
  )
  let gen_huge = gen_opt_ratio.map(r => MusicalReleaseCase::HugeEnd(r))
  let gen_neg_begin = @cqc.int_range(1, 999, inclusive=true).zip_with(
    @cqc.int_range(1, 999, inclusive=true),
    (k, r) => {
      MusicalReleaseCase::NegativeBeginScaled(
        -k.to_int64(),
        r.to_double() / 1000.0,
      )
    },
  )
  @cqc.frequency([
    (5, gen_reach),
    (2, gen_neg_end),
    (1, gen_huge),
    (2, gen_neg_begin),
  ]).run(size, rs)
}

///|
impl @cqc.Shrink for MusicalReleaseCase with fn shrink(self) {
  match self {
    Reachable(bpm, b, e, den, opt_r) =>
      @cqc.Shrink::shrink((b, e - b, den))
      .filter(t => t.0 >= 0L && t.1 >= 1L && t.2 >= 1L)
      .map(t => Reachable(bpm, t.0, t.0 + t.1, t.2, opt_r))
    NegativeEnd(v, r) =>
      @cqc.Shrink::shrink(v).filter(x => x <= -1L).map(x => NegativeEnd(x, r))
    NegativeBeginScaled(v, r) =>
      @cqc.Shrink::shrink(v)
      .filter(x => x <= -1L)
      .map(x => NegativeBeginScaled(x, r))
    HugeEnd(_) => Iter::empty()
  }
}

///|
test "resolve_note_release: musical EventEnd resolves Full, Scaled, and unreachable spans" {
  @cqc.check(
    (c : MusicalReleaseCase) => {
      match c {
        Reachable(bpm, b, e, den, opt_r) => {
          let clock = make_wb_clock(bpm~)
          let whole = span_of(b, den, e, den)
          let start_sample = clock.sample_at(
            @transport.reachable(whole.begin).unwrap(),
          )
          let full_end = clock.sample_at(
            @transport.reachable(whole.end_).unwrap(),
          )
          match opt_r {
            None => {
              guard resolve_note_release(
                  NotHeld,
                  start_sample,
                  whole,
                  Full,
                  48000.0,
                  clock,
                )
                is Some(rel) else {
                fail("expected MusicalEnd release")
              }
              assert_true(rel.kind() is MusicalEnd)
              @debug.assert_eq(rel.end_sample(), full_end)
              assert_true(rel.musical_begin() is None)
              assert_true(
                rel.musical_end() is Some(end_) && end_.0 == whole.end_,
              )
            }
            Some(r) => {
              let ratio = @voice_runtime.OpenUnitRatio::from_double(r).unwrap()
              guard resolve_note_release(
                  NotHeld,
                  start_sample,
                  whole,
                  Scaled(ratio),
                  48000.0,
                  clock,
                )
                is Some(rel) else {
                fail("expected Scaled release")
              }
              assert_true(rel.kind() is Scaled)
              @debug.assert_eq(
                rel.end_sample(),
                @voice_runtime.scaled_gate_end(start_sample, full_end, ratio),
              )
              assert_true(
                rel.musical_begin() is Some(begin) && begin.0 == whole.begin,
              )
              assert_true(
                rel.musical_end() is Some(end_) && end_.0 == whole.end_,
              )
              @debug.assert_eq(rel.gate_ratio(), ratio)
            }
          }
        }
        NegativeEnd(neg, opt_r) => {
          let clock = make_wb_clock()
          let whole = span_of(0L, 1L, neg, 1L)
          let gate : SpanGate = match opt_r {
            None => Full
            Some(r) =>
              Scaled(@voice_runtime.OpenUnitRatio::from_double(r).unwrap())
          }
          assert_true(
            resolve_note_release(NotHeld, 0L, whole, gate, 48000.0, clock)
            is None,
          )
        }
        HugeEnd(opt_r) => {
          let clock = make_wb_clock()
          let whole = span_of(0L, 1L, 9223372036854775807L, 1L)
          let gate : SpanGate = match opt_r {
            None => Full
            Some(r) =>
              Scaled(@voice_runtime.OpenUnitRatio::from_double(r).unwrap())
          }
          assert_true(
            resolve_note_release(NotHeld, 0L, whole, gate, 48000.0, clock)
            is None,
          )
        }
        NegativeBeginScaled(neg, r) => {
          let clock = make_wb_clock()
          let ratio = @voice_runtime.OpenUnitRatio::from_double(r).unwrap()
          let whole = span_of(neg, 1L, 1L, 2L)
          assert_true(
            resolve_note_release(
              NotHeld,
              0L,
              whole,
              Scaled(ratio),
              48000.0,
              clock,
            )
            is None,
          )
        }
      }
      true
    },
    observe=c => {
      [
        @cqc.classify(c is Reachable(_, _, _, _, None), "Full musical end"),
        @cqc.classify(c is Reachable(_, _, _, _, Some(_)), "Scaled musical end"),
        @cqc.classify(
          c is (NegativeEnd(_, _) | HugeEnd(_) | NegativeBeginScaled(_, _)),
          "unreachable span",
        ),
      ]
    },
    count=100,
  )
}

///|
#derive(Debug)
priv enum PhysicalHoldCase {
  ExactOrFractional(Int64, Int32, Int32, Double)
  Overflow(Int64, Int64)
}

///|
impl @cqc.Arbitrary for PhysicalHoldCase with fn arbitrary(size, rs) {
  let gen_ws = @cqc.frequency([
    (1, @cqc.pure(0)),
    (4, @cqc.int_range(1, 23999, inclusive=true)),
  ])
  let gen_ft = @cqc.frequency([
    (2, @cqc.pure(0)),
    (3, @cqc.int_range(1, 9, inclusive=true)),
  ])
  let gen_norm = @cqc.int_range(0, 99999, inclusive=true)
    .zip(gen_ws)
    .zip_with3(gen_ft, @cqc.int_range(1, 999, inclusive=true), (
      start_ws,
      frac_tenths,
      r,
    ) => {
      let (start, whole_samples) = start_ws
      let ws = if whole_samples == 0 && frac_tenths == 0 {
        1
      } else {
        whole_samples
      }
      PhysicalHoldCase::ExactOrFractional(
        start.to_int64(),
        ws,
        frac_tenths,
        r.to_double() / 1000.0,
      )
    })
  let gen_ovf = @cqc.int_range(100, 9999, inclusive=true).zip_with(
    @cqc.int_range(0, 99999, inclusive=true),
    (sc, b) => PhysicalHoldCase::Overflow(sc.to_int64(), b.to_int64()),
  )
  @cqc.frequency([(4, gen_norm), (1, gen_ovf)]).run(size, rs)
}

///|
impl @cqc.Shrink for PhysicalHoldCase with fn shrink(self) {
  match self {
    ExactOrFractional(start, ws, ft, r) =>
      @cqc.Shrink::shrink((start, ws))
      .filter(t => t.0 >= 0L && t.1 >= 0 && (t.1 > 0 || ft > 0))
      .map(t => ExactOrFractional(t.0, t.1, ft, r))
    Overflow(sc, b) =>
      @cqc.Shrink::shrink((sc, b))
      .filter(t => t.0 >= 100L && t.1 >= 0L)
      .map(t => Overflow(t.0, t.1))
  }
}

///|
test "resolve_note_release: physical AfterSeconds ignores SpanGate, rounds fractional holds up, and rejects Int64 overflow" {
  @cqc.check(
    (c : PhysicalHoldCase) => {
      let clock = make_wb_clock()
      match c {
        ExactOrFractional(start_sample, whole_samples, frac_tenths, r) => {
          let hold_s = (
              whole_samples.to_double() + frac_tenths.to_double() / 10.0
            ) /
            48000.0
          let ratio = @voice_runtime.OpenUnitRatio::from_double(r).unwrap()
          let whole = span_of(1L, 4L, 3L, 4L)
          let expected = if frac_tenths > 0 {
            start_sample + whole_samples.to_int64() + 1L
          } else {
            start_sample + (hold_s * 48000.0).ceil().to_int64()
          }
          for span_gate in ([Full, Scaled(ratio)] : Array[SpanGate]) {
            guard resolve_note_release(
                Held(hold_s),
                start_sample,
                whole,
                span_gate,
                48000.0,
                clock,
              )
              is Some(rel) else {
              fail("expected Fixed release")
            }
            assert_true(rel.kind() is Fixed)
            @debug.assert_eq(rel.end_sample(), expected)
            assert_true(rel.musical_begin() is None)
            assert_true(rel.musical_end() is None)
          }
        }
        Overflow(start_cycle, backoff) => {
          let start_sample = start_cycle * 96000L
          let whole = span_of(start_cycle, 1L, start_cycle + 1L, 1L)
          let near_max_seconds = (9223372036854770000L - backoff).to_double() /
            48000.0
          assert_true(
            resolve_note_release(
              Held(near_max_seconds),
              start_sample,
              whole,
              Full,
              48000.0,
              clock,
            )
            is None,
          )
        }
      }
      true
    },
    observe=c => {
      [
        @cqc.classify(
          c is ExactOrFractional(_, 0, _, _),
          "sub-sample hold < 1 frame",
        ),
        @cqc.classify(
          c is ExactOrFractional(_, _, ft, _) && ft > 0,
          "fractional hold ceiling",
        ),
        @cqc.classify(c is Overflow(_, _), "Int64 overflow"),
      ]
    },
    count=100,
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
