///|
let one_cycle : @time.Rational = @time.Rational(1L, 1L)

///|
fn finish_score(
  input : @mini.PlaybackInput,
  window~ : @pattern.QueryWindow = @pattern.QueryWindow::from_span(
    @time.Rational(2L, 45L),
  ).unwrap(),
) -> @core.Program raise @mini.SourceProblem {
  let n = 1 + @sound.standard_instruments.length()
  let all_keys = @control.Control::all()
  let pools = ReadOnlyArray::from_array(
    [
      for _ in 0..<n => {
        @compiled.PoolProfile(keys=all_keys, max_voices=1, has_body=false)
      }
    ],
  )
  @compiled.unpack(
    @mini.PreparedScore::from_input(input).compile(
      @compiled.Request(window~, hz=48000, pools~),
    ).0,
  ).0
}

///|
test "a paused cut inherits in candidate order, rejects stale pairs and never resurrects a fade" {
  let clock = @transport.Clock::at_start(
    @transport.Tempo(120.001),
    @transport.SampleRate(48000.0),
  )
  let a = finish_score(
    @mini.PlaybackInput::text("stack(note(\"60\").fadeIn(2),s(\"bd\"))"),
  )
  let b = finish_score(
    @mini.PlaybackInput::text("stack(s(\"bd\"),note(\"62\").fadeIn(2))"),
  )
  let song = finish_score(
    @mini.PlaybackInput::text(
      "song(section(\"a\",1,silence()),part(\"x\",\"a\"))",
    ),
  )
  let run = @core.performance(clock, @transport.BlockFrames(128))
  @core.restart(run, a)
  let ab = @build.compare_scores(a, b)
  assert_true(clock.advance(917U) is Completed)
  let tick = 917L * 120001L
  assert_true(@core.replace(run, ab))
  assert_eq(@core.entry_tick(run, 0), 0L)
  assert_eq(@core.entry_tick(run, 1), tick)
  assert_false(@core.replace(run, ab))
  assert_false(@core.replace(run, @build.compare_scores(b, song)))
  assert_true(physical_equal(@read.current(run).unwrap(), b))
  assert_eq(@core.entry_tick(run, 1), tick)
  assert_true(@core.replace(run, @build.compare_scores(b, a)))
  assert_eq(@core.entry_tick(run, 0), tick)
  assert_eq(@core.entry_tick(run, 1), 0L)
  clock.reset()
  @core.restart(run, a)
  assert_eq(@core.entry_tick(run, 0), 0L)
}

///|
test "carry transfers the original lap to a releasing voice and static reuse drops the image" {
  let clock = @transport.Clock::at_start(
    @transport.Tempo(120.0),
    @transport.SampleRate(48000.0),
  )
  let input = @mini.PlaybackInput::text(
    "song(section(\"a\",1,note(\"60\").fadeIn(4)),part(\"x\",\"a\")).repeat()",
  )
  let p = finish_score(input)
  let run = @core.performance(clock, @transport.BlockFrames(128))
  @core.restart(run, p)
  let q = @read.rows(run)
  let b = @read.bus_reader()
  let carry = @read.follower()
  let voice = @read.follower()
  assert_true(clock.advance(191999U) is Completed)
  assert_true(@read.begin_window(run) is Completed)
  assert_true(@read.next_entry(run))
  assert_false(@read.is_onset(q, 0))
  assert_true(@read.next_entry(run))
  assert_true(@read.is_onset(q, 0))
  let schema = @read.empty_param_schema()
  let values = FixedArray::make(
    @read.schema_slot_count(schema),
    @control.ControlValue::absent(),
  )
  @read.read_onset_controls(b, q, 0, values, schema~, instrument_slot=-1)
  assert_eq(values[@control.Control::Gain.encode()].get(), Some(0.0))
  @read.bind_follower(
    carry,
    q,
    0,
    [Gain, Pan],
    schema=@read.empty_param_schema(),
  )
  assert_true(@read.retains(carry, p))
  assert_false(@read.follows(carry, Pan))
  assert_false(@read.next_entry(run))
  @read.transfer(carry, voice)
  assert_false(@read.retains(carry, p))
  assert_true(@read.retains(voice, p))
  let next = finish_score(
    @mini.PlaybackInput::text(
      "song(section(\"a\",1,note(\"62\").gain(0.5)),part(\"x\",\"a\")).repeat()",
    ),
  )
  assert_true(@core.replace(run, @build.compare_scores(p, next)))
  clock.set_tempo(@transport.Tempo(240.0))
  assert_true(clock.advance(72000U) is Completed)
  let follow_values = FixedArray::make(
    @read.FOLLOWER_MASK_BITS,
    @control.ControlValue::absent(),
  )
  assert_true(@read.read_followed_controls(voice, b, clock, follow_values))
  let v = follow_values[@control.Control::Gain.encode()].get().unwrap()
  assert_true((v - 143999.0 / 384000.0).abs() < 1.0e-15)
  assert_true(clock.advance(24000U) is Completed)
  assert_true(@read.begin_window(run) is Completed)
  while @read.next_entry(run) {
    if @read.is_onset(q, 0) {
      @read.bind_follower(
        voice,
        q,
        0,
        [Gain],
        schema=@read.empty_param_schema(),
      )
    }
  }
  assert_false(@read.retains(voice, p))
  assert_false(@read.retains(voice, next))
  assert_false(@read.follows(voice, Gain))
}

///|
test "packed whole starts agree with an independent sample lattice across arbitrary partitions" {
  let input = @mini.PlaybackInput::text(
    "song(section(\"a\",1/16,note(\"60\")),section(\"b\",1/16,silence()),part(\"x\",\"a\"),part(\"y\",\"b\")).repeat()",
  )
  let p = finish_score(
    input,
    window=@pattern.QueryWindow::from_span(one_cycle).unwrap(),
  )
  let clock = @transport.Clock::at_start(
    @transport.Tempo(240.0),
    @transport.SampleRate(48000.0),
  )
  let span = @read.span()
  @qc.quick_check_fn_error(
    fn(x : (UInt32, UInt16)) raise {
      clock.reset()
      let first = x.0.to_int64()
      let count = 1 + x.1.to_int() % 48000
      let run = @core.performance(clock, @transport.BlockFrames(count))
      @core.restart(run, p)
      let q = @read.rows(run)
      assert_true(clock.advance(x.0) is Completed)
      assert_true(@read.begin_window(run) is Completed)
      let mut actual = 0
      while @read.next_entry(run) {
        for i in 0..<@read.row_count(q) {
          if @read.is_onset(q, i) {
            let lap = (first + 5999L) / 6000L + actual.to_int64()
            assert_true(@read.project_span(q, i, span) is Completed)
            assert_eq(@read.start_tick(span), lap * 1440000000L)
            assert_eq(@read.finish_tick(span), lap * 1440000000L + 11520000000L)
            actual += 1
          }
        }
      }
      let expected = (first + count.to_int64() + 5999L) / 6000L -
        (first + 5999L) / 6000L
      assert_eq(actual.to_int64(), expected)
      true
    },
    max_success=500,
  )
}

///|
test "128 separate voice generations, one carry batch and current leave one writable image" {
  let input = @mini.PlaybackInput::text("note(\"60\").gain(saw)")
  let programs = Array::makei(131, _ => finish_score(input))
  let voices = FixedArray::makei(128, _ => @read.follower())
  let carry = FixedArray::makei(2, _ => @read.follower())
  let clock = @transport.Clock::at_start(
    @transport.Tempo(120.0),
    @transport.SampleRate(48000.0),
  )
  let run = @core.performance(clock, @transport.BlockFrames(128))
  @core.restart(run, programs[0])
  let q = @read.rows(run)
  for i in 0..<=128 {
    if i != 0 {
      @read.transfer(carry[0], voices[i - 1])
      @read.retire(carry[1])
    }
    assert_true(@read.begin_window(run) is Completed)
    assert_true(@read.next_entry(run))
    for f in carry {
      @read.bind_follower(f, q, 0, [Gain], schema=@read.empty_param_schema())
    }
    assert_false(@read.next_entry(run))
    assert_true(clock.advance(96000U) is Completed)
    assert_true(
      @core.replace(run, @build.compare_scores(programs[i], programs[i + 1])),
    )
    for j, p in programs {
      let live = physical_equal(@read.current(run).unwrap(), p) ||
        voices.iter().any(f => @read.retains(f, p)) ||
        carry.iter().any(f => @read.retains(f, p))
      assert_eq(live, j <= i + 1)
    }
  }
  let pool = @read.reservation(128)
  @read.reserve_future(pool, 0)
  for f in voices {
    @read.reserve_follower(pool, f)
  }
  for f in carry {
    @read.reserve_follower(pool, f)
  }
  assert_eq(@read.reserved_work(pool), 256L)
}

///|
test "only patch reads retain a route, with one cost per key even when bindings repeat" {
  let input = @mini.PlaybackInput::text(
    "note(\"60\").gain(\"0.1 0.2 0.3 0.4 0.5\").rev().pan(saw).pan(0.5)",
  )
  let score = finish_score(input)
  let clock = @transport.Clock::at_start(
    @transport.Tempo(120.0),
    @transport.SampleRate(48000.0),
  )
  let run = @core.performance(clock, @transport.BlockFrames(128))
  @core.restart(run, score)
  let q = @read.rows(run)
  let f = @read.follower()
  let b = @read.bus_reader()
  let follow_values = FixedArray::make(
    @read.FOLLOWER_MASK_BITS,
    @control.ControlValue::absent(),
  )
  assert_true(@read.begin_window(run) is Completed)
  assert_true(@read.next_entry(run))
  @read.bind_follower(f, q, 0, [Pan, Gate], schema=@read.empty_param_schema())
  assert_false(@read.retains(f, score))
  @read.bind_follower(
    f,
    q,
    0,
    [Gain, Gain, Pan],
    schema=@read.empty_param_schema(),
  )
  assert_eq(@read.follower_work(f), 9)
  for i in 0..<5 {
    let before = @build.visits(b)
    assert_true(@read.read_followed_controls(f, b, clock, follow_values))
    assert_true(
      (follow_values[@control.Control::Gain.encode()].get().unwrap() -
      (5 - i).to_double() / 10.0).abs() <
      1.0e-15,
    )
    assert_true(@build.visits(b) - before <= @read.follower_work(f))
    assert_true(clock.advance(19200U) is Completed)
  }
}

///|
test "installation invalidates unfinished windows; refusal preserves them" {
  let clock = @transport.Clock::at_start(
    @transport.Tempo(1000.0),
    @transport.SampleRate(48000.0),
  )
  let run = @core.performance(clock, @transport.BlockFrames(128))
  let a = finish_score(
    @mini.PlaybackInput::text("stack(note(\"60\"),note(\"62\"))"),
  )
  let b = finish_score(@mini.PlaybackInput::text("note(\"67\")"))
  @core.restart(run, a)
  assert_true(@read.begin_window(run) is Completed)
  assert_true(@read.next_entry(run))
  assert_false(@core.replace(run, @build.compare_scores(b, a)))
  assert_true(@read.next_entry(run))
  assert_true(@core.replace(run, @build.compare_scores(a, b)))
  assert_eq(@read.row_count(@read.rows(run)), 0)
  assert_false(@read.next_entry(run))
  assert_true(@read.begin_window(run) is Completed)
  @core.restart(run, a)
  assert_false(@read.next_entry(run))
  assert_true(@read.begin_window(run) is Completed)
  assert_true(@read.next_entry(run))
  @core.detach(run)
  assert_eq(@read.row_count(@read.rows(run)), 0)
  assert_false(@read.next_entry(run))
}

///|
test "short reads can narrow but never widen the admitted performance window" {
  let program = finish_score(
    @mini.PlaybackInput::text("note(\"60\").fast(1500)"),
  )
  @cqc.check(
    (c : ShortReadWindowCase) => {
      let admitted = c.admitted.0
      let requested = c.requested.0
      let clock = @transport.Clock::at_start(
        @transport.Tempo(120.0),
        @transport.SampleRate(48000.0),
      )
      let run = @core.performance(clock, @transport.BlockFrames(admitted))
      @core.restart(run, program)
      // One onset every 64 frames, at 0, 64, 128, ...
      let effective = if requested < admitted { requested } else { admitted }
      let expected = (effective - 1) / 64 + 1
      assert_true(
        @read.begin_window(run, up_to=@transport.BlockFrames(requested))
        is Completed,
      )
      let mut count = 0
      while @read.next_entry(run) {
        let rows = @read.rows(run)
        for i in 0..<@read.row_count(rows) {
          if @read.is_onset(rows, i) {
            count += 1
          }
        }
      }
      assert_eq(count, expected)
      true
    },
    observe=c => {
      [
        @cqc.classify(c.requested.0 < c.admitted.0, "narrowed read"),
        @cqc.classify(c.requested.0 > c.admitted.0, "clamped oversized read"),
      ]
    },
    count=40,
  )
}

///|
#derive(Debug)
priv struct AdmittedFrames(Int32)

///|
impl @cqc.Arbitrary for AdmittedFrames with fn arbitrary(size, rs) {
  AdmittedFrames(@cqc.elements([64, 128, 192, 256]).run(size, rs))
}

///|
impl @cqc.Shrink for AdmittedFrames with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 / 64)
  .filter(k => k >= 1)
  .map(k => AdmittedFrames(k * 64))
}

///|
#derive(Debug)
priv struct RequestedFrames(Int32)

///|
impl @cqc.Arbitrary for RequestedFrames with fn arbitrary(size, rs) {
  RequestedFrames(@cqc.int_range(1, 320, inclusive=true).run(size, rs))
}

///|
impl @cqc.Shrink for RequestedFrames with fn shrink(self) {
  @cqc.Shrink::shrink(self.0).filter(v => v >= 1).map(v => RequestedFrames(v))
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct ShortReadWindowCase {
  admitted : AdmittedFrames
  requested : RequestedFrames
}
