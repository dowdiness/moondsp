///|
test "ActiveNotes and scheduler scratch buffers reset cleanly and handle voice effects" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  let graph = @moondsp.AnalyzedGraph::analyze(
    @moondsp.GraphDocument::of([
      ("osc", @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 440.0)),
      (
        "env",
        @moondsp.DspNode::adsr(
          attack=0.001,
          decay=0.05,
          sustain=0.8,
          release=0.05,
        ),
      ),
      (
        "amp",
        @moondsp.DspNode::envelope_gain(input="osc", envelope="env", amount=0.5),
      ),
      ("out", @moondsp.DspNode::output("amp")),
    ]),
  )
  let bindings = [
    @moondsp.ControlBinding::graph(
      key=@moondsp.Control::Note,
      node="osc",
      param=@moondsp.GraphParam::Frequency,
      unit=@moondsp.ControlUnit::MidiToHz,
    ),
    @moondsp.ControlBinding::gate(key=@moondsp.Control::Gate, node="env"),
  ]
  let pool = @moondsp.VoicePool(
    @moondsp.BoundTemplate::of(graph, bindings),
    ctx,
    max_voices=2,
  )
  let pools = VoicePools()
  let only = pools.add(pool)
  let tempo = @transport.Tempo(240.0)
  let route = (_ : @score.Sound) => only
  let sched = PatternScheduler(tempo~, ctx~, pools~, route~)

  let node_a = @identity.PatternNodeId::from_string("node_a")
  let node_b = @identity.PatternNodeId::from_string("node_b")
  let sound_a = @score.Sound::Note(@score.Instrument::default(), pitch=60.0)
  let sound_b = @score.Sound::Note(@score.Instrument::default(), pitch=67.0)
  let doc = @pattern.PatternDoc::stack(
    id=@identity.PatternNodeId::from_string("root"),
    docs=[
      @pattern.PatternDoc::atom(
        id=node_a,
        value=@score.ScoreEvent(sound_a),
        content=sound_a.content(),
      ),
      @pattern.PatternDoc::atom(
        id=node_b,
        value=@score.ScoreEvent(sound_b),
        content=sound_b.content(),
      ),
    ],
  )
  let snap = PlaybackSnapshot::pattern(doc.lower().looping().unwrap())
  let left = @moondsp.AudioBuffer::filled(128)
  let right = @moondsp.AudioBuffer::filled(128)

  // First run: two simultaneous onsets occupy both voices.
  sched.accept_playback_snapshot(snap)
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  assert_eq(sched.active_note_count(), 2)

  // Apply pattern voice effect (Release) on node_a without allocating a closure.
  let outcome = ActiveVoiceEffectOutcome()
  assert_true(
    sched.apply_pattern_voice_effect(
      PatternVoiceScope::node(node_a),
      Release,
      outcome,
    )
    is None,
  )
  assert_eq(outcome.detached_note_count, 1)
  assert_eq(sched.active_note_count(), 1)

  // Apply pattern voice effect (Retune) on node_b.
  let batch = VoiceControlBatch(pool=only, 2)
  let note_slot = pool.slot(@moondsp.Control::Note).unwrap()
  batch.push(note_slot, 72.0)
  assert_true(
    sched.apply_pattern_voice_effect(
      PatternVoiceScope::node(node_b),
      Retune(batch),
      outcome,
    )
    is None,
  )
  assert_eq(outcome.retuned_voice_count, 1)
  assert_eq(outcome.detached_note_count, 0)

  // Reset and replay: must produce identical first-block output as a fresh scheduler.
  sched.reset_transport_and_kill_notes()
  assert_eq(sched.active_note_count(), 0)
  assert_eq(sched.carried_sourced.length(), 0)
  assert_eq(sched.carried_whole.length(), 0)
  assert_eq(sched.query_events.length(), 0)

  sched.accept_playback_snapshot(snap)
  let replay_left = @moondsp.AudioBuffer::filled(128)
  let replay_right = @moondsp.AudioBuffer::filled(128)
  assert_true(
    sched.render_block(
      output=@moondsp.StereoBuffer(left=replay_left, right=replay_right),
    )
    is None,
  )
  assert_eq(sched.active_note_count(), 2)
  for i in 0..<128 {
    assert_eq(replay_left.get(i), left.get(i))
    assert_eq(replay_right.get(i), right.get(i))
  }
}
