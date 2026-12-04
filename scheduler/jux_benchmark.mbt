///|
const BENCH_SAMPLE_RATE : Double = 48000.0

///|
const BENCH_BLOCK_SIZE : Int32 = 128

///|
fn bench_ctx() -> @moondsp.DspContext raise {
  @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(BENCH_SAMPLE_RATE),
    block_size=BENCH_BLOCK_SIZE,
  )
}

///|
fn bench_template() -> @moondsp.GraphDocument raise {
  @moondsp.GraphDocument::of([
    ("osc", @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 440.0)),
    (
      "env",
      @moondsp.DspNode::adsr(
        attack=0.00001,
        decay=0.0001,
        sustain=0.7,
        release=0.0003,
      ),
    ),
    (
      "amp",
      @moondsp.DspNode::envelope_gain(input="osc", envelope="env", amount=1.0),
    ),
    ("out", @moondsp.DspNode::output("amp")),
  ])
}

///|
fn bench_bindings() -> Array[@moondsp.ControlBinding[@moondsp.Control]] {
  [
    @moondsp.ControlBinding::graph(
      key=Note,
      node="osc",
      param=@moondsp.GraphParam::Frequency,
      unit=MidiToHz,
    ),
    @moondsp.VoiceParam::Pan.binding(@moondsp.Control::Pan),
    @moondsp.ControlBinding::gate(key=Gate, node="env"),
  ]
}

///|
fn bench_pool(
  template : @moondsp.GraphDocument,
  ctx : @moondsp.DspContext,
) -> @moondsp.VoicePool raise {
  @moondsp.VoicePool(
    @moondsp.BoundTemplate::of(
      @moondsp.AnalyzedGraph::analyze(template),
      bench_bindings(),
    ),
    ctx,
    max_voices=16,
  )
}

///|
fn bench_scheduler(
  ctx : @moondsp.DspContext,
  pool : @moondsp.VoicePool,
) -> PatternScheduler raise {
  let pools = VoicePools()
  let only = pools.add(pool)
  let tempo = Tempo::from_bpm(120.0).unwrap()
  PatternScheduler(tempo~, ctx~, pools~, route=_ => only)
}

///|
fn bench_jux_doc(
  prefix : String,
) -> @pattern.PatternDoc[@score.ScoreEvent] raise {
  let notes = [60.0, 64.0, 67.0, 72.0].mapi((i, pitch) => {
    let sound = @score.Sound::Note(@score.Instrument::default(), pitch~)
    @pattern.PatternDoc::atom(
      id=@identity.PatternNodeId::from_string("\{prefix}:note:\{i}"),
      value=@score.ScoreEvent(sound),
      content=sound.content(),
    )
  })
  @pattern.PatternDoc::sequence(
    id=@identity.PatternNodeId::from_string("\{prefix}:sequence"),
    docs=notes,
  ).jux(
    id=@identity.PatternNodeId::from_string("\{prefix}:jux"),
    transform=Reverse,
  )
}

///|
fn bench_seed_jux_voices(scheduler : PatternScheduler) -> Unit {
  let snapshot = try! bench_jux_doc("bench:seed").lower()
  scheduler.queue_playback_snapshot(
    PlaybackSnapshot::pattern(snapshot.looping().unwrap()),
  )
  let left = @moondsp.AudioBuffer::filled(BENCH_BLOCK_SIZE)
  let right = @moondsp.AudioBuffer::filled(BENCH_BLOCK_SIZE)
  ignore(scheduler.render_block(left, right))
}

///|
test "bench/jux/scheduler_render" (b : @bench.T) {
  let ctx = bench_ctx()
  let pool = bench_pool(bench_template(), ctx)
  let scheduler = bench_scheduler(ctx, pool)
  let snapshot = try! bench_jux_doc("bench:scheduler").lower()
  scheduler.queue_playback_snapshot(
    PlaybackSnapshot::pattern(snapshot.looping().unwrap()),
  )
  let left = @moondsp.AudioBuffer::filled(BENCH_BLOCK_SIZE)
  let right = @moondsp.AudioBuffer::filled(BENCH_BLOCK_SIZE)
  b.bench(name="render_block_8_jux_events", fn() {
    ignore(scheduler.render_block(left, right))
    b.keep(pool.active_voice_count())
    b.keep(left)
    b.keep(right)
  })
}

///|
test "bench/jux/stereo_routing" (b : @bench.T) {
  let ctx = bench_ctx()
  let template = bench_template()
  let pool = bench_pool(template, ctx)
  let scheduler = bench_scheduler(ctx, pool)
  bench_seed_jux_voices(scheduler)
  let left = @moondsp.AudioBuffer::filled(BENCH_BLOCK_SIZE)
  let right = @moondsp.AudioBuffer::filled(BENCH_BLOCK_SIZE)
  b.bench(name="voicepool_process_8_panned_jux_voices", fn() {
    left.fill(0.0)
    right.fill(0.0)
    pool.process(ctx, left, right)
    b.keep(left)
    b.keep(right)
  })
}

///|
test "bench/jux/render_block" (b : @bench.T) {
  let ctx = bench_ctx()
  let pool = bench_pool(bench_template(), ctx)
  let scheduler = bench_scheduler(ctx, pool)
  let snapshot = try! bench_jux_doc("bench:jux").lower()
  scheduler.queue_playback_snapshot(
    PlaybackSnapshot::pattern(snapshot.looping().unwrap()),
  )
  let left = @moondsp.AudioBuffer::filled(BENCH_BLOCK_SIZE)
  let right = @moondsp.AudioBuffer::filled(BENCH_BLOCK_SIZE)
  b.bench(name="render_block_jux_rev", fn() {
    ignore(scheduler.render_block(left, right))
    b.keep(left)
    b.keep(right)
  })
}

///|
test "bench/entries/prepared_playback" (b : @bench.T) {
  let ctx = bench_ctx()
  let pool = bench_pool(bench_template(), ctx)
  let scheduler = bench_scheduler(ctx, pool)
  let snapshot = try! @pattern.PatternDoc::stack(
    id=@identity.PatternNodeId::from_string("bench:entries"),
    docs=[
      bench_jux_doc("bench:entries:3").slow(
        id=@identity.PatternNodeId::from_string("bench:entries:3:slow"),
        factor=@pattern.TimeScale::new(@pattern.Rational::from_int(3)).unwrap(),
      ),
      bench_jux_doc("bench:entries:4").slow(
        id=@identity.PatternNodeId::from_string("bench:entries:4:slow"),
        factor=@pattern.TimeScale::new(@pattern.Rational::from_int(4)).unwrap(),
      ),
    ],
  ).lower()
  let left = @moondsp.AudioBuffer::filled(BENCH_BLOCK_SIZE)
  let right = @moondsp.AudioBuffer::filled(BENCH_BLOCK_SIZE)
  scheduler.queue_playback_snapshot(
    PlaybackSnapshot::pattern(snapshot.looping().unwrap()),
  )
  ignore(scheduler.render_block(left, right))
  b.bench(name="prepared_two_materials_render", fn() {
    ignore(scheduler.render_block(left, right))
    b.keep(left)
  })
  b.bench(name="prepared_two_materials_accept_and_render", fn() {
    scheduler.queue_playback_snapshot(
      PlaybackSnapshot::pattern(snapshot.looping().unwrap()),
    )
    ignore(scheduler.render_block(left, right))
    b.keep(left)
  })
  let send_left = @moondsp.AudioBuffer::filled(BENCH_BLOCK_SIZE)
  let send_right = @moondsp.AudioBuffer::filled(BENCH_BLOCK_SIZE)
  b.bench(name="prepared_two_materials_render_with_send", fn() {
    ignore(scheduler.render_block_with_send(left, right, send_left, send_right))
    b.keep(left)
    b.keep(send_left)
  })
}
