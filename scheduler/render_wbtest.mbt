///|
test "Unrepresentable render frame silences dry and send without accepting queued edits" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  let pool = @moondsp.VoicePool(
    @moondsp.BoundTemplate::of(
      @moondsp.AnalyzedGraph::analyze(
        @moondsp.GraphDocument::of([
          ("constant", @moondsp.DspNode::constant(1.0)),
          ("out", @moondsp.DspNode::output("constant")),
        ]),
      ),
      [],
    ),
    ctx,
    max_voices=1,
  )
  let pools = VoicePools()
  let only = pools.add(pool)
  let tempo = @transport.Tempo(1000.0)
  let route = (_ : @score.Sound) => only
  let sched = PatternScheduler(tempo~, ctx~, pools~, route~)
  let sound = @score.Sound::Note(@score.Instrument::default(), pitch=60.0)
  let snapshot = @pattern.PatternDoc::atom(
    id=@identity.PatternNodeId::from_string("unaccepted"),
    value=@score.ScoreEvent(sound),
    content=sound.content(),
  ).lower()
  sched.queue_playback_snapshot(
    PlaybackSnapshot::pattern(snapshot.looping().unwrap()),
  )
  // Move directly to the last representable sample at 1000 BPM without
  // rendering billions of blocks. The next 128-sample frame overflows ticks.
  let mut remaining = 1152921504606L
  while remaining > 0L {
    let count = if remaining > 2147483647L {
      2147483647
    } else {
      remaining.to_int()
    }
    assert_true(sched.clock.advance(count.reinterpret_as_uint()) is None)
    remaining -= count.to_int64()
  }
  let before = sched.sample_counter()
  let left = @moondsp.AudioBuffer::filled(128, init=1.0)
  let right = @moondsp.AudioBuffer::filled(128, init=-1.0)
  let send_left = @moondsp.AudioBuffer::filled(128, init=2.0)
  let send_right = @moondsp.AudioBuffer::filled(128, init=-2.0)
  assert_true(
    sched.render_block_with_send(left, right, send_left, send_right)
    is Some(ClockExhausted),
  )
  for buffer in [left, right, send_left, send_right] {
    for i in 0..<buffer.length() {
      assert_eq(buffer.get(i), 0.0)
    }
  }
  assert_eq(sched.sample_counter(), before)
  assert_eq(sched.active_note_count(), 0)
}
