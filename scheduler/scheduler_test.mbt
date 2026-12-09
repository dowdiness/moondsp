///|
test "PatternScheduler constructor initializes with zero position" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  let sched = poolless_scheduler(ctx)
  @debug.assert_eq(sched.sample_counter(), 0L)
  @debug.assert_eq(sched.active_note_count(), 0)
}

///|
test "PatternScheduler::bpm round-trips construction and set_tempo" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  let sched = poolless_scheduler(ctx)
  @debug.assert_eq(sched.bpm(), 120.0)
  sched.set_tempo(@transport.Tempo(174.0))
  @debug.assert_eq(sched.bpm(), 174.0)
  // An out-of-range tempo cannot be made, so it cannot reach the scheduler.
  assert_true((Ok(@transport.Tempo(0.0)) catch { e => Err(e) }) is Err(_))
}

///|
/// Helper: build a VoicePool with a minimal osc→adsr→envelope_gain→output
/// template. `amp` wires the ADSR named `env` into the signal path so the
/// constructor's orphan-ADSR gate accepts it.
/// The 0.3 ms release at 48 kHz lasts about 14 samples: the first 128-sample
/// block after gate-off contains a tail, and the following block is silent.
/// Release/Kill tests deliberately use this timing to distinguish their effects.
fn make_test_pool() -> (
  @moondsp.VoicePool,
  @moondsp.GraphDocument,
  @moondsp.DspContext,
) raise {
  let template = @moondsp.GraphDocument::of([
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
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  let pool = Ok(
    @moondsp.VoicePool(
      @moondsp.BoundTemplate::of(@moondsp.AnalyzedGraph::analyze(template), [
        @moondsp.ControlBinding::graph(
          key=@moondsp.Control::Note,
          node="osc",
          param=@moondsp.GraphParam::Frequency,
          unit=MidiToHz,
        ),
        @moondsp.VoiceParam::Gain.binding(@moondsp.Control::Gain),
        @moondsp.VoiceParam::Pan.binding(@moondsp.Control::Pan),
        @moondsp.VoiceParam::Send.binding(@moondsp.Control::Room),
        @moondsp.ControlBinding::gate(key=@moondsp.Control::Gate, node="env"),
      ]),
      ctx,
      max_voices=4,
    ),
  ) catch {
    e => Err(e)
  }
  match pool {
    Ok(p) => (p, template, ctx)
    Err(_) => abort("test pool creation failed")
  }
}

///|
/// Helper: build pool + scheduler + audio buffers for standard test setup.
fn make_test_sched() -> (
  @moondsp.VoicePool,
  @scheduler.PatternScheduler,
  @moondsp.AudioBuffer,
  @moondsp.AudioBuffer,
) raise {
  let (pool, _, sched, left, right) = routed_test_sched()
  (pool, sched, left, right)
}

///|
/// `make_test_sched`, with the id its scheduler plays the pool by.
fn routed_test_sched() -> (
  @moondsp.VoicePool,
  @scheduler.PoolId,
  @scheduler.PatternScheduler,
  @moondsp.AudioBuffer,
  @moondsp.AudioBuffer,
) raise {
  let (pool, _, ctx) = make_test_pool()
  let pools = @scheduler.VoicePools::VoicePools()
  let id = pools.add(pool)
  let sched = @scheduler.PatternScheduler::PatternScheduler(
    tempo=tempo(120.0),
    ctx~,
    pools~,
    route=_ => id,
  )
  let left = @moondsp.AudioBuffer::filled(128)
  let right = @moondsp.AudioBuffer::filled(128)
  (pool, id, sched, left, right)
}

///|
fn tempo(bpm : Double) -> @transport.Tempo raise {
  @transport.Tempo(bpm)
}

///|
/// A scheduler at `bpm` whose only pool, `pool`, plays every sound.
fn scheduler_on(
  pool : @moondsp.VoicePool,
  ctx : @moondsp.DspContext,
  bpm~ : Double = 120.0,
) -> @scheduler.PatternScheduler raise {
  let pools = @scheduler.VoicePools::VoicePools()
  let id = pools.add(pool)
  @scheduler.PatternScheduler::PatternScheduler(
    tempo=tempo(bpm),
    ctx~,
    pools~,
    route=_ => id,
  )
}

///|
/// A scheduler at 120 BPM with no pools, given no sound to play.
fn poolless_scheduler(
  ctx : @moondsp.DspContext,
) -> @scheduler.PatternScheduler raise {
  @scheduler.PatternScheduler::PatternScheduler(
    tempo=tempo(120.0),
    ctx~,
    pools=@scheduler.VoicePools::VoicePools(),
    route=_ => abort("no sound plays"),
  )
}

///|
test "each event plays on the pool its sound routes to" {
  let (drum, _, ctx) = make_test_pool()
  let (synth, _, _) = make_test_pool()
  let pools = @scheduler.VoicePools::VoicePools()
  let drums = pools.add(drum)
  let synths = pools.add(synth)
  let sched = @scheduler.PatternScheduler::PatternScheduler(
    tempo=tempo(120.0),
    ctx~,
    pools~,
    route=sound => if sound is Hit(_) { drums } else { synths },
  )
  let doc = @pattern.PatternDoc::stack(id=pid("routed-events"), docs=[
    hit_doc(pid("routed-drum"), drum_named("bd")),
    note_doc(pid("routed-synth"), 60.0),
  ])
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(doc.lower().looping().unwrap()),
  )
  let left = @moondsp.AudioBuffer::filled(128)
  let right = @moondsp.AudioBuffer::filled(128)
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  @debug.assert_eq(drum.active_voice_count(), 1)
  @debug.assert_eq(synth.active_voice_count(), 1)
  @debug.assert_eq(sched.active_note_count(), 2)
}

///|
/// A pool of one voice whose graph plays a constant 3.0e38 from its onset.
fn loud_pool(ctx : @moondsp.DspContext) -> @moondsp.VoicePool raise {
  let template = @moondsp.GraphDocument::of([
    ("level", @moondsp.DspNode::constant(3.0e38)),
    (
      "env",
      @moondsp.DspNode::adsr(attack=0.0, decay=0.0, sustain=1.0, release=0.01),
    ),
    (
      "amp",
      @moondsp.DspNode::envelope_gain(input="level", envelope="env", amount=1.0),
    ),
    ("out", @moondsp.DspNode::output("amp")),
  ])
  @moondsp.VoicePool(
    @moondsp.BoundTemplate::of(@moondsp.AnalyzedGraph::analyze(template), [
      @moondsp.VoiceParam::Gain.binding(@moondsp.Control::Gain),
      @moondsp.VoiceParam::Pan.binding(@moondsp.Control::Pan),
      @moondsp.VoiceParam::Send.binding(@moondsp.Control::Room),
      @moondsp.ControlBinding::gate(key=@moondsp.Control::Gate, node="env"),
    ]),
    ctx,
    max_voices=1,
  )
}

///|
test "a scheduler counts the samples its mix of pools overflows" {
  // Each pool's centred voice is finite, about 2.1e38 in each channel;
  // their sum is not.
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  let drum = loud_pool(ctx)
  let synth = loud_pool(ctx)
  let pools = @scheduler.VoicePools::VoicePools()
  let drums = pools.add(drum)
  let synths = pools.add(synth)
  let sched = @scheduler.PatternScheduler::PatternScheduler(
    tempo=tempo(120.0),
    ctx~,
    pools~,
    route=sound => if sound is Hit(_) { drums } else { synths },
  )
  let doc = @pattern.PatternDoc::stack(id=pid("loud-events"), docs=[
    hit_doc(pid("loud-drum"), drum_named("bd")),
    note_doc(pid("loud-synth"), 60.0),
  ])
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(doc.lower().looping().unwrap()),
  )
  let left = @moondsp.AudioBuffer::filled(128)
  let right = @moondsp.AudioBuffer::filled(128)
  assert_eq(sched.last_sanitized_count(), 0)
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  assert_eq(drum.last_sanitized_count(), 0)
  assert_eq(synth.last_sanitized_count(), 0)
  assert_eq(sched.last_sanitized_count(), 256)
  assert_eq(buffer_abs_sum(left) + buffer_abs_sum(right), 0.0)
}

///|
fn assert_nothing_playing(sched : @scheduler.PatternScheduler) -> Unit raise {
  assert_eq(sched.active_note_count(), 0)
}

///|
fn pid(value : String) -> @identity.PatternNodeId {
  @identity.PatternNodeId::from_string(value) catch {
    _ => abort("expected valid pattern node id")
  }
}

///|
fn note_snapshot(
  id_value : String,
  note_value : Double,
) -> @pattern.UntrackedPatternSnapshot[@score.ScoreEvent] {
  note_doc(pid(id_value), note_value).lower() catch {
    _ => abort("expected pattern snapshot")
  }
}

///|
fn silence_snapshot(
  id_value : String,
) -> @pattern.UntrackedPatternSnapshot[@score.ScoreEvent] {
  let doc : @pattern.PatternDoc[@score.ScoreEvent] = @pattern.PatternDoc::silence(
    id=pid(id_value),
  )
  doc.lower() catch {
    _ => abort("expected pattern snapshot")
  }
}

///|
fn oid(value : String) -> @identity.OccurrenceId {
  @identity.OccurrenceId::from_string(value) catch {
    _ => abort("expected valid occurrence id")
  }
}

///|
fn sid(value : String) -> @identity.SectionId {
  @identity.SectionId::from_string(value) catch {
    _ => abort("expected valid section id")
  }
}

///|
fn lid(value : String) -> @identity.SectionLayerId {
  @identity.SectionLayerId::from_string(value) catch {
    _ => abort("expected valid section layer id")
  }
}

///|
fn scheduler_section(
  id_value : String,
  midi : Double,
) -> @song.Section[@pattern.UntrackedPatternSnapshot[@score.ScoreEvent]] {
  @song.Section(id=sid(id_value), length_cycles=@time.Rational::from_int(1), layers=[
    @song.SectionLayer(
      id=lid("\{id_value}:main"),
      content=note_snapshot("\{id_value}:main", midi),
    ),
  ]) catch {
    _ => abort("expected section")
  }
}

///|
fn scheduler_song(
  parts : Array[
    @song.SongPart[@pattern.UntrackedPatternSnapshot[@score.ScoreEvent]],
  ],
) -> @song.Song[@pattern.UntrackedPatternSnapshot[@score.ScoreEvent]] {
  @song.Song(parts~) catch {
    _ => abort("expected song")
  }
}

///|
test "render_block: pending snapshot commits at block boundary" {
  let (pool, sched, left, right) = make_test_sched()
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(
      note_snapshot("snapshot_note", 60.0).looping().unwrap(),
    ),
  )
  assert_nothing_playing(sched)
  @debug.assert_eq(pool.active_voice_count(), 0)
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  @debug.assert_eq(pool.active_voice_count(), 1)
  @debug.assert_eq(sched.active_note_count(), 1)
  @debug.assert_eq(sched.sample_counter(), 128L)
}

///|
test "Release detaches the note while its tail finishes sounding" {
  let (_, sched, left, right) = make_test_sched()
  let root = pid("release")
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(
      note_snapshot(root.value(), 60.0).looping().unwrap(),
    ),
  )
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  let outcome = pattern_effect(
    sched,
    @scheduler.PatternVoiceScope::node(root),
    @scheduler.ActiveVoiceEffect::Release,
  )
  @debug.assert_eq(outcome.detached_note_count, 1)
  @debug.assert_eq(sched.active_note_count(), 0)
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  assert_true(buffer_abs_sum(left) > 0.0)
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  @debug.assert_eq(buffer_abs_sum(left) + buffer_abs_sum(right), 0.0)
}

///|
test "Rejected retune preserves audio and the previously queued snapshot" {
  let (pool, id, sched, left, right) = routed_test_sched()
  let (_, reference, expected_left, expected_right) = make_test_sched()
  let root = pid("rejected-retune")
  let playing = note_snapshot(root.value(), 60.0)
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(playing.looping().unwrap()),
  )
  reference.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(playing.looping().unwrap()),
  )
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  assert_true(
    reference.render_block(
      output=@moondsp.StereoBuffer(left=expected_left, right=expected_right),
    )
    is None,
  )
  let pending = silence_snapshot("already-queued")
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(pending.looping().unwrap()),
  )
  reference.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(pending.looping().unwrap()),
  )
  // A valid mutation followed by an invalid one must not partially apply:
  // no frequency is NaN.
  let invalid = @scheduler.VoiceControlBatch(pool=id, 2)
  invalid.push(pool.slot(Gain).unwrap(), 0.0)
  invalid.push(pool.slot(Note).unwrap(), 0.0 / 0.0)
  assert_true(
    sched.queue_pattern_snapshot_effect(
      @scheduler.PlaybackSnapshot::pattern(
        note_snapshot("rejected-replacement", 72.0).looping().unwrap(),
      ),
      @scheduler.PatternVoiceScope::node(root),
      @scheduler.ActiveVoiceEffect::Retune(invalid),
      @scheduler.ActiveVoiceEffectOutcome(),
    )
    is Some(_),
  )
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  assert_true(
    reference.render_block(
      output=@moondsp.StereoBuffer(left=expected_left, right=expected_right),
    )
    is None,
  )
  for i in 0..<left.length() {
    @debug.assert_eq(left.get(i), expected_left.get(i))
    @debug.assert_eq(right.get(i), expected_right.get(i))
  }
  // Cross the next cycle onset and the old note's release tail.
  for _ in 0..<760 {
    assert_true(
      sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
    )
  }
  @debug.assert_eq(sched.active_note_count(), 0)
  @debug.assert_eq(buffer_abs_sum(left) + buffer_abs_sum(right), 0.0)
}

///|
test "Song layer selection does not cross section boundaries" {
  let (_, sched, left, right) = make_test_sched()
  let (_, reference, expected_left, expected_right) = make_test_sched()
  reference.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(
      note_snapshot("unrelated", 72.0).looping().unwrap(),
    ),
  )
  assert_true(
    reference.render_block(
      output=@moondsp.StereoBuffer(left=expected_left, right=expected_right),
    )
    is None,
  )
  let layer = lid("shared-layer")
  let selected = try! @song.Section(
    id=sid("selected"),
    length_cycles=@time.Rational::from_int(1),
    layers=[
      @song.SectionLayer(id=layer, content=note_snapshot("selected:main", 60.0)),
    ],
  )
  let unrelated = try! @song.Section(
    id=sid("unrelated"),
    length_cycles=@time.Rational::from_int(1),
    layers=[
      @song.SectionLayer(
        id=layer,
        content=note_snapshot("unrelated:main", 72.0),
      ),
    ],
  )
  let song = scheduler_song([
    try! @song.SongPart::at(
      id=oid("selected"),
      start=@time.Rational::from_int(0),
      section=selected,
    ),
    try! @song.SongPart::at(
      id=oid("unrelated"),
      start=@time.Rational::from_int(0),
      section=unrelated,
    ),
  ])
  sched.queue_playback_snapshot(@scheduler.PlaybackSnapshot::song(song))
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  let outcome = song_effect(
    sched,
    @scheduler.SongVoiceScope::layer(sid("selected"), layer),
    @scheduler.ActiveVoiceEffect::Kill,
  )
  @debug.assert_eq(outcome.detached_note_count, 1)
  @debug.assert_eq(sched.active_note_count(), 1)
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  assert_true(
    reference.render_block(
      output=@moondsp.StereoBuffer(left=expected_left, right=expected_right),
    )
    is None,
  )
  assert_true(buffer_abs_sum(expected_left) > 0.0)
  for i in 0..<left.length() {
    @debug.assert_eq(left.get(i), expected_left.get(i))
    @debug.assert_eq(right.get(i), expected_right.get(i))
  }
}

///|
test "Retune preflights later voices before mutating the first voice" {
  let (pool, id, sched, left, right) = routed_test_sched()
  let (reference_pool, reference, expected_left, expected_right) = make_test_sched()
  let root = pid("mixed-templates")
  for pair in [(pool, sched), (reference_pool, reference)] {
    let (p, s) = pair
    s.queue_playback_snapshot(
      @scheduler.PlaybackSnapshot::pattern(
        note_snapshot(root.value(), 60.0).looping().unwrap(),
      ),
    )
    assert_true(
      s.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
    )
    // Old voices have an ADSR named `env`; new voices name theirs `gate`.
    // Old voices bind Gain to their voice frame, which takes every value;
    // new voices bind it to their envelope depth, which takes no NaN.
    p.set_template(
      @moondsp.BoundTemplate::of(
        @moondsp.AnalyzedGraph::analyze(
          @moondsp.GraphDocument::of([
            (
              "gate",
              @moondsp.DspNode::adsr(
                attack=0.00001,
                decay=0.0001,
                sustain=0.7,
                release=0.0003,
              ),
            ),
            (
              "osc",
              @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 440.0),
            ),
            (
              "amp",
              @moondsp.DspNode::envelope_gain(
                input="osc",
                envelope="gate",
                amount=1.0,
              ),
            ),
            ("out", @moondsp.DspNode::output("amp")),
          ]),
        ),
        [
          @moondsp.ControlBinding::graph(
            key=@moondsp.Control::Note,
            node="osc",
            param=@moondsp.GraphParam::Frequency,
          ),
          @moondsp.ControlBinding::graph(
            key=Gain,
            node="amp",
            param=@moondsp.GraphParam::Amount,
          ),
          @moondsp.ControlBinding::gate(key=@moondsp.Control::Gate, node="gate"),
        ],
      ),
    )
    // A distinct entry starts while the retiring original voice is still held.
    let quick = @pattern.PatternDoc::stack(id=root, docs=[
      note_doc(pid("mixed-templates-new:note"), 60.0).fast(
        id=pid("mixed-templates-new"),
        factor=scale(400),
      ),
    ])
    s.queue_playback_snapshot(
      @scheduler.PlaybackSnapshot::pattern(quick.lower().looping().unwrap()),
    )
    assert_true(
      s.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
    )
  }
  @debug.assert_eq(sched.active_note_count(), 2)
  // The original voice takes the NaN gain; the new voice refuses it.
  let controls = @scheduler.VoiceControlBatch(pool=id, 1)
  controls.push(pool.slot(Gain).unwrap(), 0.0 / 0.0)
  assert_true(
    sched.apply_pattern_voice_effect(
      @scheduler.PatternVoiceScope::node(root),
      @scheduler.ActiveVoiceEffect::Retune(controls),
      @scheduler.ActiveVoiceEffectOutcome(),
    )
    is Some(_),
  )
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  assert_true(
    reference.render_block(
      output=@moondsp.StereoBuffer(left=expected_left, right=expected_right),
    )
    is None,
  )
  for i in 0..<left.length() {
    @debug.assert_eq(left.get(i), expected_left.get(i))
    @debug.assert_eq(right.get(i), expected_right.get(i))
  }
}

///|
test "a voice control batch of negative capacity is refused" {
  let (_, id, _, _, _) = routed_test_sched()
  let refused = try @scheduler.VoiceControlBatch(pool=id, -1) catch {
    error => Some(error)
  } noraise {
    _ => None
  }
  @debug.assert_eq(
    refused,
    Some(@moondsp.ControlBatchError::NegativeCapacity(-1)),
  )
}

///|
test "render_block: queued snapshot does not backfill past onsets" {
  let (pool, sched, left, right) = make_test_sched()
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  @debug.assert_eq(sched.sample_counter(), 128L)
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(
      note_snapshot("late_snapshot_note", 60.0).looping().unwrap(),
    ),
  )
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  @debug.assert_eq(pool.active_voice_count(), 0)
  @debug.assert_eq(sched.active_note_count(), 0)
  @debug.assert_eq(sched.sample_counter(), 256L)
}

///|
test "render_block: silent edit lets active note ring" {
  let (pool, sched, left, right) = make_test_sched()
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(
      note_snapshot("ring_note", 60.0).looping().unwrap(),
    ),
  )
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  @debug.assert_eq(pool.active_voice_count(), 1)
  @debug.assert_eq(sched.active_note_count(), 1)
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(
      silence_snapshot("ring_silence").looping().unwrap(),
    ),
  )
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  @debug.assert_eq(pool.active_voice_count(), 1)
  @debug.assert_eq(sched.active_note_count(), 1)
}

///|
test "render_block: multiple pending snapshots keep the latest" {
  let (pool, sched, left, right) = make_test_sched()
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(
      note_snapshot("coalesced_note", 60.0).looping().unwrap(),
    ),
  )
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(
      silence_snapshot("coalesced_silence").looping().unwrap(),
    ),
  )
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  @debug.assert_eq(pool.active_voice_count(), 0)
  @debug.assert_eq(sched.active_note_count(), 0)
}

///|
test "render_block: pending song snapshot commits at block boundary" {
  let (_, sched, left, right) = make_test_sched()
  let main_id = oid("song-snapshot:main")
  let section = scheduler_section("section:song-snapshot", 60.0)
  let song = scheduler_song([@song.SongPart(id=main_id, section~)])
  sched.queue_playback_snapshot(@scheduler.PlaybackSnapshot::song(song))
  assert_nothing_playing(sched)
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  let outcome = song_effect(
    sched,
    @scheduler.SongVoiceScope::occurrence(main_id),
    @scheduler.ActiveVoiceEffect::Release,
  )
  @debug.assert_eq(outcome.detached_note_count, 1)
  @debug.assert_eq(sched.active_note_count(), 0)
  @debug.assert_eq(sched.sample_counter(), 128L)
}

///|
test "render_block: song content replacement commits at block boundary" {
  let (_, sched, left, right) = make_test_sched()
  let main_id = oid("song-snapshot:same-layout")
  let section_id = "section:same-layout"
  let layer_id = lid("\{section_id}:main")
  let section = scheduler_section(section_id, 60.0)
  let doc = scheduler_song([@song.SongPart(id=main_id, section~)])
  sched.queue_playback_snapshot(@scheduler.PlaybackSnapshot::song(doc))
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  let edited_section = try! @song.Section(
    id=sid(section_id),
    length_cycles=@time.Rational::from_int(1),
    layers=[
      @song.SectionLayer(
        id=layer_id,
        content=note_snapshot(layer_id.value(), 62.0),
      ),
    ],
  )
  let edited = scheduler_song([
    @song.SongPart(id=main_id, section=edited_section),
  ])
  sched.queue_playback_snapshot(@scheduler.PlaybackSnapshot::song(edited))
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  @debug.assert_eq(sched.sample_counter(), 256L)
}

///|
test "render_block: earlier song onset does not backfill past events" {
  let (pool, sched, left, right) = make_test_sched()
  let main_id = oid("song-snapshot:no-backfill")
  let section = scheduler_section("section:no-backfill", 60.0)
  let doc = scheduler_song([
    try! @song.SongPart::at(
      id=main_id,
      start=@time.Rational::from_int(1),
      section~,
    ),
  ])
  sched.queue_playback_snapshot(@scheduler.PlaybackSnapshot::song(doc))
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  @debug.assert_eq(pool.active_voice_count(), 0)
  let edited = scheduler_song([@song.SongPart(id=main_id, section~)])
  sched.queue_playback_snapshot(@scheduler.PlaybackSnapshot::song(edited))
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  @debug.assert_eq(pool.active_voice_count(), 0)
  @debug.assert_eq(sched.active_note_count(), 0)
  @debug.assert_eq(sched.sample_counter(), 256L)
}

///|
test "render_block: moving a song occurrence lets an active note ring" {
  let (pool, sched, left, right) = make_test_sched()
  let main_id = oid("song-snapshot:ring")
  let section = scheduler_section("section:ring", 60.0)
  let doc = scheduler_song([@song.SongPart(id=main_id, section~)])
  sched.queue_playback_snapshot(@scheduler.PlaybackSnapshot::song(doc))
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  @debug.assert_eq(pool.active_voice_count(), 1)
  @debug.assert_eq(sched.active_note_count(), 1)
  let edited = scheduler_song([
    try! @song.SongPart::at(
      id=main_id,
      start=@time.Rational::from_int(2),
      section~,
    ),
  ])
  sched.queue_playback_snapshot(@scheduler.PlaybackSnapshot::song(edited))
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  @debug.assert_eq(pool.active_voice_count(), 1)
  @debug.assert_eq(sched.active_note_count(), 1)
}

///|
test "render_block: multiple pending song snapshots keep the latest" {
  let (pool, sched, left, right) = make_test_sched()
  let main_id = oid("song-snapshot:coalesced")
  let section = scheduler_section("section:coalesced", 60.0)
  let first = scheduler_song([@song.SongPart(id=main_id, section~)])
  let latest = scheduler_song([
    try! @song.SongPart::at(
      id=main_id,
      start=@time.Rational::from_int(2),
      section~,
    ),
  ])
  sched.queue_playback_snapshot(@scheduler.PlaybackSnapshot::song(first))
  sched.queue_playback_snapshot(@scheduler.PlaybackSnapshot::song(latest))
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  @debug.assert_eq(pool.active_voice_count(), 0)
  @debug.assert_eq(sched.active_note_count(), 0)
}

///|
test "a later queued snapshot replaces an earlier one in the one pending slot" {
  // The pattern would sound at once; the song queued after it starts at cycle 2.
  let (pool, sched, left, right) = make_test_sched()
  let pattern = note_snapshot("playback-snapshot:pattern", 60.0)
  let main_id = oid("playback-snapshot:song")
  let section = scheduler_section("section:playback-snapshot", 64.0)
  let song = scheduler_song([
    try! @song.SongPart::at(
      id=main_id,
      start=@time.Rational::from_int(2),
      section~,
    ),
  ])
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(pattern.looping().unwrap()),
  )
  sched.queue_playback_snapshot(@scheduler.PlaybackSnapshot::song(song))
  assert_eq(sched.active_note_count(), 0)
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  @debug.assert_eq(pool.active_voice_count(), 0)
  @debug.assert_eq(sched.active_note_count(), 0)
  assert_eq(buffer_abs_sum(left) + buffer_abs_sum(right), 0.0)
  // The pattern queued next replaces the song at once, and enters at cycle 1.
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(pattern.looping().unwrap()),
  )
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  @debug.assert_eq(sched.pending_material_change_count(), 1)
  // A cycle is 96,000 samples at 120 BPM, 750 blocks.
  for _ in 1..<751 {
    assert_true(
      sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
    )
  }
  @debug.assert_eq(sched.pending_material_change_count(), 0)
  @debug.assert_eq(sched.active_note_count(), 1)
  for _ in 751..<1501 {
    assert_true(
      sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
    )
  }
  // Only the pattern's cycle-2 note sounds; the song never started.
  @debug.assert_eq(sched.pending_material_change_count(), 0)
  @debug.assert_eq(sched.active_note_count(), 1)
}

///|
/// Accept `doc` as the playing material, entering at the next unrendered sample.
fn play(
  sched : @scheduler.PatternScheduler,
  doc : @pattern.PatternDoc[@score.ScoreEvent],
) -> Unit {
  let snapshot = doc.lower() catch { _ => abort("expected pattern snapshot") }
  sched.accept_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(snapshot.looping().unwrap()),
  )
}

///|
/// Replace the playing material with silence at its next entry boundary.
fn stop(sched : @scheduler.PatternScheduler) -> Unit {
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(
      silence_snapshot("played").looping().unwrap(),
    ),
  )
}

///|
test "render_block: empty pattern triggers no voices" {
  let (pool, sched, left, right) = make_test_sched()
  let pat : @pattern.PatternDoc[@score.ScoreEvent] = @pattern.PatternDoc::silence(
    id=pid("played"),
  )
  play(sched, pat)
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  @debug.assert_eq(pool.active_voice_count(), 0)
  @debug.assert_eq(sched.active_note_count(), 0)
}

///|
test "render_block: fast(2) triggers two voices per cycle" {
  let (pool, sched, left, right) = make_test_sched()
  let pat = note_doc(pid("played:note"), 60.0).fast(
    id=pid("played"),
    factor=scale(2),
  )
  play(sched, pat)
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  assert_true(pool.active_voice_count() >= 1)
  let mut voices_seen = pool.active_voice_count()
  for _i = 1; _i < 376; _i = _i + 1 {
    assert_true(
      sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
    )
    if pool.active_voice_count() > voices_seen {
      voices_seen = pool.active_voice_count()
    }
  }
  assert_true(voices_seen >= 2)
}

///|
test "render_block: gate-off is sent within the block containing the endpoint" {
  let (_, sched, left, right) = make_test_sched()
  let note_pat = note_doc(pid("played"), 60.0)
  play(sched, note_pat)
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  stop(sched)
  for _i = 0; _i < 750; _i = _i + 1 {
    assert_true(
      sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
    )
  }
  @debug.assert_eq(sched.sample_counter(), 96128L)
  @debug.assert_eq(sched.active_note_count(), 0)
}

///|
test "render_block: gate ratio ends a note before its next onset" {
  let (_, sched, left, right) = make_test_sched()
  let pat = @pattern.PatternDoc::merge_control(
    id=pid("played"),
    left=note_doc(pid("played:note"), 60.0),
    right=@pattern.PatternDoc::pure(
      id=pid("played:gate"),
      value=@pattern.ControlMap::single(GateRatio, 0.125),
    ),
  )
  play(sched, pat)
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  stop(sched)
  for _ in 0..<92 {
    assert_true(
      sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
    )
  }
  @debug.assert_eq(sched.sample_counter(), 11904L)
  @debug.assert_eq(sched.active_note_count(), 1)
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  @debug.assert_eq(sched.sample_counter(), 12032L)
  @debug.assert_eq(sched.active_note_count(), 0)
}

///|
test "render_block: gate ratio 0 skips note without triggering a voice" {
  let (pool, sched, left, right) = make_test_sched()
  let pat = @pattern.PatternDoc::merge_control(
    id=pid("played"),
    left=note_doc(pid("played:note"), 60.0),
    right=@pattern.PatternDoc::pure(
      id=pid("played:gate"),
      value=@pattern.ControlMap::single(GateRatio, 0.0),
    ),
  )
  play(sched, pat)
  assert_true(sched.render_block(left, right) is None)
  @debug.assert_eq(sched.active_note_count(), 0)
  @debug.assert_eq(pool.active_voice_count(), 0)
}

///|
test "render_block: decimal gate ratio 0.88 scales end_sample without altering rational TimeSpan" {
  let (_, sched, left, right) = make_test_sched()
  let pat = @pattern.PatternDoc::merge_control(
    id=pid("played"),
    left=note_doc(pid("played:note"), 60.0),
    right=@pattern.PatternDoc::pure(
      id=pid("played:gate"),
      value=@pattern.ControlMap::single(GateRatio, 0.88),
    ),
  )
  // 1 cycle at 60 BPM / 48 kHz = 96000 samples; 0.88 * 96000 = 84480 = 660 * 128.
  play(sched, pat)
  assert_true(sched.render_block(left, right) is None)
  stop(sched)
  for _ in 0..<658 {
    assert_true(sched.render_block(left, right) is None)
  }
  @debug.assert_eq(sched.sample_counter(), 84352L)
  @debug.assert_eq(sched.active_note_count(), 1)
  assert_true(sched.render_block(left, right) is None)
  @debug.assert_eq(sched.sample_counter(), 84480L)
  @debug.assert_eq(sched.active_note_count(), 0)
}

///|
test "render_block: out-of-range gate ratio rejects note without triggering a voice" {
  for bad_ratio in [-0.1, 1.5, 1.0 / 0.0, -1.0 / 0.0] {
    let (pool, sched, left, right) = make_test_sched()
    let pat = @pattern.PatternDoc::merge_control(
      id=pid("played"),
      left=note_doc(pid("played:note"), 60.0),
      right=@pattern.PatternDoc::pure(
        id=pid("played:gate"),
        value=@pattern.ControlMap::single(GateRatio, bad_ratio),
      ),
    )
    play(sched, pat)
    assert_true(sched.render_block(left, right) is None)
    @debug.assert_eq(sched.rejected_note_count(), 1)
    @debug.assert_eq(sched.active_note_count(), 0)
    @debug.assert_eq(pool.active_voice_count(), 0)
  }
}

///|
test "render_block: gate ratio 0 with explicit hold plays without skipping" {
  let (pool, sched, left, right) = make_test_sched()
  let pat = @pattern.PatternDoc::merge_control(
    id=pid("played"),
    left=@pattern.PatternDoc::merge_control(
      id=pid("played:with_gate"),
      left=note_doc(pid("played:note"), 60.0),
      right=@pattern.PatternDoc::pure(
        id=pid("played:gate"),
        value=@pattern.ControlMap::single(GateRatio, 0.0),
      ),
    ),
    right=@pattern.PatternDoc::pure(
      id=pid("played:hold"),
      value=@pattern.ControlMap::single(Hold, 0.05),
    ),
  )
  play(sched, pat)
  assert_true(sched.render_block(left, right) is None)
  @debug.assert_eq(sched.rejected_note_count(), 0)
  @debug.assert_eq(sched.active_note_count(), 1)
  @debug.assert_eq(pool.active_voice_count(), 1)
}

///|
test "render_block: scaled gate ratio retimes proportionally on tempo change" {
  let (_, sched, left, right) = make_test_sched()
  let pat = @pattern.PatternDoc::merge_control(
    id=pid("played"),
    left=note_doc(pid("played:note"), 60.0),
    right=@pattern.PatternDoc::pure(
      id=pid("played:gate"),
      value=@pattern.ControlMap::single(GateRatio, 0.5),
    ),
  )
  // At 120 BPM / 48 kHz, 1 cycle = 96000 samples (gate 0.5 -> 48000 samples).
  play(sched, pat)
  assert_true(sched.render_block(left, right) is None)
  stop(sched)
  @debug.assert_eq(sched.sample_counter(), 128L)
  @debug.assert_eq(sched.active_note_count(), 1)
  // Double tempo to 240 BPM after 128 samples:
  // at 240 BPM, sample_at(0) = 64 and sample_at(1) = 48064 -> scaled end = 24064 = 188 * 128.
  sched.set_tempo(@transport.Tempo(240.0))
  for _ in 0..<186 {
    assert_true(sched.render_block(left, right) is None)
  }
  @debug.assert_eq(sched.sample_counter(), 23936L)
  @debug.assert_eq(sched.active_note_count(), 1)
  assert_true(sched.render_block(left, right) is None)
  @debug.assert_eq(sched.sample_counter(), 24064L)
  @debug.assert_eq(sched.active_note_count(), 0)
}

///|
test "render_block: dense pattern fires multiple note-ons per block" {
  let (pool, sched, left, right) = make_test_sched()
  let pat = note_doc(pid("played:note"), 60.0).fast(
    id=pid("played"),
    factor=scale(1000),
  )
  play(sched, pat)
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  // Onsets at samples 0 and 96: the first note has ended and still rings.
  @debug.assert_eq(pool.active_voice_count(), 2)
  @debug.assert_eq(sched.active_note_count(), 1)
}

///|
test "render_block: stolen voice gate-off is harmless" {
  let template = @moondsp.GraphDocument::of([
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
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  let pool = Ok(
    @moondsp.VoicePool(
      @moondsp.BoundTemplate::of(@moondsp.AnalyzedGraph::analyze(template), [
        @moondsp.ControlBinding::graph(
          key=@moondsp.Control::Note,
          node="osc",
          param=@moondsp.GraphParam::Frequency,
        ),
        @moondsp.ControlBinding::gate(key=@moondsp.Control::Gate, node="env"),
      ]),
      ctx,
      max_voices=1,
    ),
  ) catch {
    e => Err(e)
  }
  match pool {
    Err(_) => assert_true(false)
    Ok(pool) => {
      let sched = scheduler_on(pool, ctx)
      let pat = note_doc(pid("played:note"), 60.0).fast(
        id=pid("played"),
        factor=scale(2),
      )
      let left = @moondsp.AudioBuffer::filled(128)
      let right = @moondsp.AudioBuffer::filled(128)
      play(sched, pat)
      for _i = 0; _i < 800; _i = _i + 1 {
        assert_true(
          sched.render_block(output=@moondsp.StereoBuffer(left~, right~))
          is None,
        )
      }
      assert_true(true)
    }
  }
}

///|
/// Sum of absolute sample values across an `AudioBuffer`. Used to
/// detect whether a buffer carries any signal vs is silent.
fn buffer_abs_sum(buf : @moondsp.AudioBuffer) -> Double {
  let total = for i in 0..<buf.length(); sum = 0.0 {
    let v = buf.get(i)
    continue sum + (if v < 0.0 { -v.to_double() } else { v.to_double() })
  } nobreak {
    sum
  }
  total
}

///|
test "render_block silence produces zero output" {
  let (_, sched, left, right) = make_test_sched()
  let pat : @pattern.PatternDoc[@score.ScoreEvent] = @pattern.PatternDoc::silence(
    id=pid("played"),
  )
  play(sched, pat)
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  let all_zero = for i in 0..<left.length() {
    if left.get(i) != 0.0 || right.get(i) != 0.0 {
      break false
    }
  } nobreak {
    true
  }
  inspect(all_zero, content="true")
}

///|
test "Switching send output leaves dry playback and transport unchanged" {
  let (_, sched, left, right) = make_test_sched()
  let (_, dry_sched, dry_left, dry_right) = make_test_sched()
  let snapshot = @pattern.PatternDoc::pure(
    id=pid("send-toggle"),
    value=played(@pattern.ControlMap::single(Note, 60.0).set(Room, 0.5)),
  ).lower()
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(snapshot.looping().unwrap()),
  )
  dry_sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(snapshot.looping().unwrap()),
  )
  let send_left = @moondsp.AudioBuffer::filled(left.length())
  let send_right = @moondsp.AudioBuffer::filled(right.length())
  for enabled in [true, false, true] {
    left.fill(1.0)
    right.fill(-1.0)
    if enabled {
      assert_true(
        sched.render_block(
          output=@moondsp.StereoBuffer(left~, right~),
          reverb_send=@moondsp.StereoBuffer(left=send_left, right=send_right),
        )
        is None,
      )
    } else {
      assert_true(
        sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
      )
    }
    assert_true(
      dry_sched.render_block(
        output=@moondsp.StereoBuffer(left=dry_left, right=dry_right),
      )
      is None,
    )
    assert_true(dry_left.any(sample => sample != 0.0))
    @debug.assert_eq(sched.sample_counter(), dry_sched.sample_counter())
    for i in 0..<left.length() {
      @debug.assert_eq(left.get(i), dry_left.get(i))
      @debug.assert_eq(right.get(i), dry_right.get(i))
      if enabled {
        assert_true((send_left.get(i) - dry_left.get(i) * 0.5).abs() < 0.000001)
        assert_true(
          (send_right.get(i) - dry_right.get(i) * 0.5).abs() < 0.000001,
        )
      }
    }
  }
}

///|
test "deferred pattern replacement preserves selected voice provenance" {
  let (_, sched, left, right) = make_test_sched()
  let root = pid("deferred-provenance-root")
  let selected = pid("deferred-provenance-selected")
  let sibling = pid("deferred-provenance-sibling")
  let initial = @pattern.PatternDoc::stack(id=root, docs=[
    note_doc(selected, 60.0),
    note_doc(sibling, 72.0),
  ])
  let replacement = @pattern.PatternDoc::stack(id=root, docs=[
    note_doc(pid("deferred-provenance-selected:note"), 64.0).fast(
      id=selected,
      factor=scale(2),
    ),
    note_doc(sibling, 72.0),
  ])
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(initial.lower().looping().unwrap()),
  )
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  @debug.assert_eq(sched.active_note_count(), 2)
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(replacement.lower().looping().unwrap()),
  )
  let old_outcome = pattern_effect(
    sched,
    @scheduler.PatternVoiceScope::node(selected),
    @scheduler.ActiveVoiceEffect::Kill,
  )
  @debug.assert_eq(old_outcome.detached_note_count, 1)
  @debug.assert_eq(sched.active_note_count(), 1)
  for _ in 0..<760 {
    assert_true(
      sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
    )
  }
  let new_outcome = pattern_effect(
    sched,
    @scheduler.PatternVoiceScope::node(selected),
    @scheduler.ActiveVoiceEffect::Kill,
  )
  @debug.assert_eq(new_outcome.detached_note_count, 1)
  // The sibling remains audible after both selected generations are killed.
  @debug.assert_eq(sched.active_note_count(), 1)
}

///|
test "deferred song replacement preserves selected layer provenance" {
  let (_, sched, left, right) = make_test_sched()
  let occurrence = oid("deferred-song-provenance-occurrence")
  let section_id = sid("deferred-song-provenance-section")
  let lead_id = lid("deferred-song-provenance-lead")
  let pad_id = lid("deferred-song-provenance-pad")
  let lead = note_snapshot(lead_id.value(), 60.0)
  let pad = note_snapshot(pad_id.value(), 72.0)
  let section = try! @song.Section(
    id=section_id,
    length_cycles=@time.Rational::from_int(4),
    layers=[
      @song.SectionLayer(id=lead_id, content=lead),
      @song.SectionLayer(id=pad_id, content=pad),
    ],
  )
  let initial = scheduler_song([@song.SongPart(id=occurrence, section~)])
  let edited_lead = note_doc(pid(lead_id.value()), 64.0)
    .fast(id=pid("\{lead_id.value()}:fast"), factor=scale(2))
    .lower()
  let replacement_section = try! @song.Section(
    id=section_id,
    length_cycles=@time.Rational::from_int(4),
    layers=[
      @song.SectionLayer(id=lead_id, content=edited_lead),
      @song.SectionLayer(id=pad_id, content=pad),
    ],
  )
  let replacement = scheduler_song([
    @song.SongPart(id=occurrence, section=replacement_section),
  ])
  sched.queue_playback_snapshot(@scheduler.PlaybackSnapshot::song(initial))
  assert_true(
    sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
  )
  @debug.assert_eq(sched.active_note_count(), 2)
  sched.queue_playback_snapshot(@scheduler.PlaybackSnapshot::song(replacement))
  let old_outcome = song_effect(
    sched,
    @scheduler.SongVoiceScope::layer(section_id, lead_id),
    @scheduler.ActiveVoiceEffect::Kill,
  )
  @debug.assert_eq(old_outcome.detached_note_count, 1)
  @debug.assert_eq(sched.active_note_count(), 1)
  for _ in 0..<760 {
    assert_true(
      sched.render_block(output=@moondsp.StereoBuffer(left~, right~)) is None,
    )
  }
  let new_outcome = song_effect(
    sched,
    @scheduler.SongVoiceScope::layer(section_id, lead_id),
    @scheduler.ActiveVoiceEffect::Kill,
  )
  @debug.assert_eq(new_outcome.detached_note_count, 1)
  // The unchanged pad layer remains tracked after both lead generations stop.
  @debug.assert_eq(sched.active_note_count(), 1)
}

///|
/// The positive whole time scale `n`.
fn scale(n : Int32) -> @pattern.TimeScale {
  @pattern.TimeScale::new(@time.Rational::from_int(n)).unwrap()
}

///|
/// Apply `effect` to the pattern voices `scope` selects, failing when it is
/// refused.
fn pattern_effect(
  sched : @scheduler.PatternScheduler,
  scope : @scheduler.PatternVoiceScope,
  effect : @scheduler.ActiveVoiceEffect,
) -> @scheduler.ActiveVoiceEffectOutcome raise {
  let outcome = @scheduler.ActiveVoiceEffectOutcome()
  if sched.apply_pattern_voice_effect(scope, effect, outcome) is Some(error) {
    fail("pattern effect refused: \{error}")
  }
  outcome
}

///|
/// Apply `effect` to the song voices `scope` selects, failing when it is
/// refused.
fn song_effect(
  sched : @scheduler.PatternScheduler,
  scope : @scheduler.SongVoiceScope,
  effect : @scheduler.ActiveVoiceEffect,
) -> @scheduler.ActiveVoiceEffectOutcome raise {
  let outcome = @scheduler.ActiveVoiceEffectOutcome()
  if sched.apply_song_voice_effect(scope, effect, outcome) is Some(error) {
    fail("song effect refused: \{error}")
  }
  outcome
}

///|
test "PatternScheduler tracks delay_time_cycles and delay_feedback and renders delay send" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=16,
  )
  let graph = @moondsp.AnalyzedGraph::analyze(
    @moondsp.GraphDocument::of([
      ("c", @moondsp.DspNode::constant(0.5)),
      ("out", @moondsp.DspNode::output("c")),
    ]),
  )
  let template = @moondsp.BoundTemplate::of(graph, [
    @moondsp.VoiceParam::Gain.binding(@control.Control::Gain),
    @moondsp.VoiceParam::Pan.binding(@control.Control::Pan),
    @moondsp.VoiceParam::Send.binding(@control.Control::Room),
    @moondsp.VoiceParam::DelaySend.binding(@control.Control::Delay),
  ])
  let pools = @scheduler.VoicePools::VoicePools()
  let pool_id = pools.add(@moondsp.VoicePool(template, ctx, max_voices=4))
  let sched = @scheduler.PatternScheduler(
    tempo=@transport.Tempo(120.0),
    ctx~,
    pools~,
    route=_ => pool_id,
  )
  assert_eq(sched.delay_time_cycles().get(), None)
  assert_eq(sched.delay_feedback().get(), None)
  let snapshot = @pattern.PatternDoc::pure(
    id=pid("delay-sends"),
    value=played(
      @pattern.ControlMap::single(Note, 60.0)
      .set(Room, 0.25)
      .set(Delay, 0.5)
      .set(DelayTime, 0.375)
      .set(DelayFeedback, 0.65),
    ),
  ).lower()
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(snapshot.looping().unwrap()),
  )
  let left = ctx.make_buffer()
  let right = ctx.make_buffer()
  let send_left = ctx.make_buffer()
  let send_right = ctx.make_buffer()
  let delay_left = ctx.make_buffer()
  let delay_right = ctx.make_buffer()
  assert_true(
    sched.render_block(
      output=@moondsp.StereoBuffer(left~, right~),
      reverb_send=@moondsp.StereoBuffer(left=send_left, right=send_right),
      delay_send=@moondsp.StereoBuffer(left=delay_left, right=delay_right),
    )
    is None,
  )
  assert_eq(sched.delay_time_cycles().get(), Some(0.375))
  assert_eq(sched.delay_feedback().get(), Some(0.65))
  assert_true(left.any(s => s != 0.0))
  for i in 0..<16 {
    let l = left.get(i).to_double()
    assert_true((send_left.get(i).to_double() - l * 0.25).abs() < 1.0e-5)
    assert_true((delay_left.get(i).to_double() - l * 0.5).abs() < 1.0e-5)
  }
  sched.reset_transport()
  assert_eq(sched.delay_time_cycles().get(), None)
  assert_eq(sched.delay_feedback().get(), None)
}

///|
test "PatternScheduler::render_block writes delay_send when reverb_send is omitted" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=16,
  )
  let nodes = @moondsp.GraphDocument::of([
    ("c", @moondsp.DspNode::constant(0.5)),
    ("out", @moondsp.DspNode::output("c")),
  ])
  let template = @moondsp.BoundTemplate::of(
    @moondsp.AnalyzedGraph::analyze(nodes),
    [
      @moondsp.VoiceParam::Gain.binding(@control.Control::Gain),
      @moondsp.VoiceParam::Pan.binding(@control.Control::Pan),
      @moondsp.VoiceParam::DelaySend.binding(@control.Control::Delay),
    ],
  )
  let pool = @moondsp.VoicePool(template, ctx, max_voices=4)
  let pools = @scheduler.VoicePools()
  let pool_id = pools.add(pool)
  let sched = @scheduler.PatternScheduler(
    tempo=@transport.Tempo(120.0),
    ctx~,
    pools~,
    route=_ => pool_id,
  )
  let snapshot = @pattern.PatternDoc::pure(
    id=pid("delay-only-send"),
    value=played(@pattern.ControlMap::single(Note, 60.0).set(Delay, 0.5)),
  ).lower()
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(snapshot.looping().unwrap()),
  )
  let output = ctx.make_stereo_buffer()
  let delay_send = ctx.make_stereo_buffer()
  assert_true(sched.render_block(output~, delay_send~) is None)
  assert_true(output.left().any(s => s != 0.0))
  for i in 0..<16 {
    let l = output.left().get(i).to_double()
    let r = output.right().get(i).to_double()
    assert_true((delay_send.left().get(i).to_double() - l * 0.5).abs() < 1.0e-5)
    assert_true(
      (delay_send.right().get(i).to_double() - r * 0.5).abs() < 1.0e-5,
    )
  }
}
