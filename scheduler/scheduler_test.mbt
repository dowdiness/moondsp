///|
test "PatternScheduler constructor initializes with zero position" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  let sched = @scheduler.PatternScheduler(bpm=120.0, ctx~, pools=[], route=_ => {
    0
  })
  @debug.assert_eq(sched.sample_counter(), 0L)
  @debug.assert_eq(sched.active_note_count(), 0)
}

///|
test "PatternScheduler::bpm round-trips construction and set_tempo" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  let sched = @scheduler.PatternScheduler(bpm=120.0, ctx~, pools=[], route=_ => {
    0
  })
  @debug.assert_eq(sched.bpm(), 120.0)
  sched.set_tempo(@scheduler.Tempo::from_bpm(174.0).unwrap()).unwrap()
  @debug.assert_eq(sched.bpm(), 174.0)
  // An out-of-range tempo cannot be made, so it cannot reach the scheduler.
  assert_true(@scheduler.Tempo::from_bpm(0.0) is Err(_))
}

///|
test "current_block exposes sample range and logical arc" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  let sched = @scheduler.PatternScheduler(bpm=120.0, ctx~, pools=[], route=_ => {
    0
  })
  let frame = sched.current_block().unwrap()
  @debug.assert_eq(frame.sample_begin, 0L)
  @debug.assert_eq(frame.sample_end, 128L)
  assert_true(frame.logical_arc.begin == @pattern.Rational::from_int(0))
  assert_true(frame.logical_arc.end_ == @pattern.Rational(128L, 96000L))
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
  let (pool, _, ctx) = make_test_pool()
  let sched = @scheduler.PatternScheduler(bpm=120.0, ctx~, pools=[pool], route=_ => {
    0
  })
  let left = @moondsp.AudioBuffer::filled(128)
  let right = @moondsp.AudioBuffer::filled(128)
  (pool, sched, left, right)
}

///|
test "each event plays on the pool its sound routes to" {
  let (drum, _, ctx) = make_test_pool()
  let (synth, _, _) = make_test_pool()
  let sched = @scheduler.PatternScheduler(
    bpm=120.0,
    ctx~,
    pools=[drum, synth],
    route=sound => if sound is Hit(_) { 0 } else { 1 },
  )
  let doc = @pattern.PatternDoc::stack(id=pid("routed-events"), docs=[
    hit_doc(pid("routed-drum"), drum_named("bd")),
    note_doc(pid("routed-synth"), 60.0),
  ])
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(doc.lower().playback()),
  )
  let left = @moondsp.AudioBuffer::filled(128)
  let right = @moondsp.AudioBuffer::filled(128)
  sched.render_block(left, right)
  @debug.assert_eq(drum.active_voice_count(), 1)
  @debug.assert_eq(synth.active_voice_count(), 1)
  @debug.assert_eq(sched.active_note_count(), 2)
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
  @song.Section(
    id=sid(id_value),
    length_cycles=@pattern.Rational::from_int(1),
    layers=[
      @song.SectionLayer(
        id=lid("\{id_value}:main"),
        content=note_snapshot("\{id_value}:main", midi),
      ),
    ],
  ) catch {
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
test "render_block: pattern snapshot starts one voice" {
  let (pool, sched, left, right) = make_test_sched()
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(
      note_snapshot("single_note", 60.0).playback(),
    ),
  )
  sched.render_block(left, right)
  @debug.assert_eq(pool.active_voice_count(), 1)
  @debug.assert_eq(sched.active_note_count(), 1)
  @debug.assert_eq(sched.sample_counter(), 128L)
}

///|
test "render_block: pending snapshot commits at block boundary" {
  let (pool, sched, left, right) = make_test_sched()
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(
      note_snapshot("snapshot_note", 60.0).playback(),
    ),
  )
  assert_nothing_playing(sched)
  @debug.assert_eq(pool.active_voice_count(), 0)
  sched.render_block(left, right)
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
      note_snapshot(root.value(), 60.0).playback(),
    ),
  )
  sched.render_block(left, right)
  let outcome = pattern_effect(
    sched,
    @scheduler.PatternVoiceScope::node(root),
    @scheduler.ActiveVoiceEffect::Release,
  )
  @debug.assert_eq(outcome.detached_note_count, 1)
  @debug.assert_eq(sched.active_note_count(), 0)
  sched.render_block(left, right)
  assert_true(buffer_abs_sum(left) > 0.0)
  sched.render_block(left, right)
  @debug.assert_eq(buffer_abs_sum(left) + buffer_abs_sum(right), 0.0)
}

///|
test "Kill detaches the note and silences it immediately" {
  let (_, sched, left, right) = make_test_sched()
  let root = pid("kill")
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(
      note_snapshot(root.value(), 60.0).playback(),
    ),
  )
  sched.render_block(left, right)
  let outcome = pattern_effect(
    sched,
    @scheduler.PatternVoiceScope::node(root),
    @scheduler.ActiveVoiceEffect::Kill,
  )
  @debug.assert_eq(outcome.detached_note_count, 1)
  @debug.assert_eq(sched.active_note_count(), 0)
  sched.render_block(left, right)
  @debug.assert_eq(buffer_abs_sum(left) + buffer_abs_sum(right), 0.0)
}

///|
test "Retune changes the sounding voice without detaching its note" {
  let (pool, sched, left, right) = make_test_sched()
  let root = pid("retune")
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(
      note_snapshot(root.value(), 60.0).playback(),
    ),
  )
  sched.render_block(left, right)
  assert_true(buffer_abs_sum(left) > 0.0)
  // Mute the voice gain rather than asserting oscillator sample values.
  let mute = @scheduler.VoiceControlBatch(
    instrument=0,
    (pool.slot(Gain).unwrap(), 0.0),
  )
  let outcome = pattern_effect(
    sched,
    @scheduler.PatternVoiceScope::node(root),
    @scheduler.ActiveVoiceEffect::Retune(mute),
  )
  @debug.assert_eq(outcome.retuned_voice_count, 1)
  @debug.assert_eq(outcome.detached_note_count, 0)
  @debug.assert_eq(sched.active_note_count(), 1)
  @debug.assert_eq(pool.active_voice_count(), 1)
  sched.render_block(left, right)
  @debug.assert_eq(buffer_abs_sum(left) + buffer_abs_sum(right), 0.0)
}

///|
test "Rejected retune preserves audio and the previously queued snapshot" {
  let (pool, sched, left, right) = make_test_sched()
  let (_, reference, expected_left, expected_right) = make_test_sched()
  let root = pid("rejected-retune")
  let playing = note_snapshot(root.value(), 60.0)
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(playing.playback()),
  )
  reference.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(playing.playback()),
  )
  sched.render_block(left, right)
  reference.render_block(expected_left, expected_right)
  let pending = silence_snapshot("already-queued")
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(pending.playback()),
  )
  reference.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(pending.playback()),
  )
  // A valid mutation followed by an invalid one must not partially apply:
  // no frequency is NaN.
  let invalid = @scheduler.VoiceControlBatch(
    instrument=0,
    (pool.slot(Gain).unwrap(), 0.0),
    rest=[(pool.slot(Note).unwrap(), 0.0 / 0.0)],
  )
  assert_true(
    sched.queue_pattern_snapshot_effect(
      @scheduler.PlaybackSnapshot::pattern(
        note_snapshot("rejected-replacement", 72.0).playback(),
      ),
      @scheduler.PatternVoiceScope::node(root),
      @scheduler.ActiveVoiceEffect::Retune(invalid),
      @scheduler.ActiveVoiceEffectOutcome(),
    )
    is Some(_),
  )
  sched.render_block(left, right)
  reference.render_block(expected_left, expected_right)
  for i in 0..<left.length() {
    @debug.assert_eq(left.get(i), expected_left.get(i))
    @debug.assert_eq(right.get(i), expected_right.get(i))
  }
  // Cross the next cycle onset and the old note's release tail.
  for _ in 0..<760 {
    sched.render_block(left, right)
  }
  @debug.assert_eq(sched.active_note_count(), 0)
  @debug.assert_eq(buffer_abs_sum(left) + buffer_abs_sum(right), 0.0)
}

///|
test "Pattern selection kills the selected child but leaves its sibling sounding" {
  let (_, sched, left, right) = make_test_sched()
  let (_, reference, expected_left, expected_right) = make_test_sched()
  reference.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(
      note_snapshot("sibling", 72.0).playback(),
    ),
  )
  reference.render_block(expected_left, expected_right)
  let doc = @pattern.PatternDoc::stack(id=pid("mix"), docs=[
    note_doc(pid("selected"), 60.0),
    note_doc(pid("sibling"), 72.0),
  ])
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(doc.lower().playback()),
  )
  sched.render_block(left, right)
  let outcome = pattern_effect(
    sched,
    @scheduler.PatternVoiceScope::node(pid("selected")),
    @scheduler.ActiveVoiceEffect::Kill,
  )
  @debug.assert_eq(outcome.detached_note_count, 1)
  @debug.assert_eq(sched.active_note_count(), 1)
  sched.render_block(left, right)
  reference.render_block(expected_left, expected_right)
  assert_true(buffer_abs_sum(expected_left) > 0.0)
  for i in 0..<left.length() {
    @debug.assert_eq(left.get(i), expected_left.get(i))
    @debug.assert_eq(right.get(i), expected_right.get(i))
  }
}

///|
test "Song layer selection does not cross section boundaries" {
  let (_, sched, left, right) = make_test_sched()
  let (_, reference, expected_left, expected_right) = make_test_sched()
  reference.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(
      note_snapshot("unrelated", 72.0).playback(),
    ),
  )
  reference.render_block(expected_left, expected_right)
  let layer = lid("shared-layer")
  let selected = try! @song.Section(
    id=sid("selected"),
    length_cycles=@pattern.Rational::from_int(1),
    layers=[
      @song.SectionLayer(id=layer, content=note_snapshot("selected:main", 60.0)),
    ],
  )
  let unrelated = try! @song.Section(
    id=sid("unrelated"),
    length_cycles=@pattern.Rational::from_int(1),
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
      start=@pattern.Rational::from_int(0),
      section=selected,
    ),
    try! @song.SongPart::at(
      id=oid("unrelated"),
      start=@pattern.Rational::from_int(0),
      section=unrelated,
    ),
  ])
  sched.queue_playback_snapshot(@scheduler.PlaybackSnapshot::song(song))
  sched.render_block(left, right)
  let outcome = song_effect(
    sched,
    @scheduler.SongVoiceScope::layer(sid("selected"), layer),
    @scheduler.ActiveVoiceEffect::Kill,
  )
  @debug.assert_eq(outcome.detached_note_count, 1)
  @debug.assert_eq(sched.active_note_count(), 1)
  sched.render_block(left, right)
  reference.render_block(expected_left, expected_right)
  assert_true(buffer_abs_sum(expected_left) > 0.0)
  for i in 0..<left.length() {
    @debug.assert_eq(left.get(i), expected_left.get(i))
    @debug.assert_eq(right.get(i), expected_right.get(i))
  }
}

///|
test "Retune preflights later voices before mutating the first voice" {
  let (pool, sched, left, right) = make_test_sched()
  let (reference_pool, reference, expected_left, expected_right) = make_test_sched()
  let root = pid("mixed-templates")
  for pair in [(pool, sched), (reference_pool, reference)] {
    let (p, s) = pair
    s.queue_playback_snapshot(
      @scheduler.PlaybackSnapshot::pattern(
        note_snapshot(root.value(), 60.0).playback(),
      ),
    )
    s.render_block(left, right)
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
      @scheduler.PlaybackSnapshot::pattern(quick.lower().playback()),
    )
    s.render_block(left, right)
  }
  @debug.assert_eq(sched.active_note_count(), 2)
  // The original voice takes the NaN gain; the new voice refuses it.
  let controls = @scheduler.VoiceControlBatch(
    instrument=0,
    (pool.slot(Gain).unwrap(), 0.0 / 0.0),
  )
  assert_true(
    sched.apply_pattern_voice_effect(
      @scheduler.PatternVoiceScope::node(root),
      @scheduler.ActiveVoiceEffect::Retune(controls),
      @scheduler.ActiveVoiceEffectOutcome(),
    )
    is Some(_),
  )
  sched.render_block(left, right)
  reference.render_block(expected_left, expected_right)
  for i in 0..<left.length() {
    @debug.assert_eq(left.get(i), expected_left.get(i))
    @debug.assert_eq(right.get(i), expected_right.get(i))
  }
}

///|
test "render_block: queued snapshot does not backfill past onsets" {
  let (pool, sched, left, right) = make_test_sched()
  sched.render_block(left, right)
  @debug.assert_eq(sched.sample_counter(), 128L)
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(
      note_snapshot("late_snapshot_note", 60.0).playback(),
    ),
  )
  sched.render_block(left, right)
  @debug.assert_eq(pool.active_voice_count(), 0)
  @debug.assert_eq(sched.active_note_count(), 0)
  @debug.assert_eq(sched.sample_counter(), 256L)
}

///|
test "render_block: silent edit lets active note ring" {
  let (pool, sched, left, right) = make_test_sched()
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(
      note_snapshot("ring_note", 60.0).playback(),
    ),
  )
  sched.render_block(left, right)
  @debug.assert_eq(pool.active_voice_count(), 1)
  @debug.assert_eq(sched.active_note_count(), 1)
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(
      silence_snapshot("ring_silence").playback(),
    ),
  )
  sched.render_block(left, right)
  @debug.assert_eq(pool.active_voice_count(), 1)
  @debug.assert_eq(sched.active_note_count(), 1)
}

///|
test "render_block: multiple pending snapshots keep the latest" {
  let (pool, sched, left, right) = make_test_sched()
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(
      note_snapshot("coalesced_note", 60.0).playback(),
    ),
  )
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(
      silence_snapshot("coalesced_silence").playback(),
    ),
  )
  sched.render_block(left, right)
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
  sched.render_block(left, right)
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
  sched.render_block(left, right)
  let edited_section = try! @song.Section(
    id=sid(section_id),
    length_cycles=@pattern.Rational::from_int(1),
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
  sched.render_block(left, right)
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
      start=@pattern.Rational::from_int(1),
      section~,
    ),
  ])
  sched.queue_playback_snapshot(@scheduler.PlaybackSnapshot::song(doc))
  sched.render_block(left, right)
  @debug.assert_eq(pool.active_voice_count(), 0)
  let edited = scheduler_song([@song.SongPart(id=main_id, section~)])
  sched.queue_playback_snapshot(@scheduler.PlaybackSnapshot::song(edited))
  sched.render_block(left, right)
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
  sched.render_block(left, right)
  @debug.assert_eq(pool.active_voice_count(), 1)
  @debug.assert_eq(sched.active_note_count(), 1)
  let edited = scheduler_song([
    try! @song.SongPart::at(
      id=main_id,
      start=@pattern.Rational::from_int(2),
      section~,
    ),
  ])
  sched.queue_playback_snapshot(@scheduler.PlaybackSnapshot::song(edited))
  sched.render_block(left, right)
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
      start=@pattern.Rational::from_int(2),
      section~,
    ),
  ])
  sched.queue_playback_snapshot(@scheduler.PlaybackSnapshot::song(first))
  sched.queue_playback_snapshot(@scheduler.PlaybackSnapshot::song(latest))
  sched.render_block(left, right)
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
      start=@pattern.Rational::from_int(2),
      section~,
    ),
  ])
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(pattern.playback()),
  )
  sched.queue_playback_snapshot(@scheduler.PlaybackSnapshot::song(song))
  assert_eq(sched.active_note_count(), 0)
  sched.render_block(left, right)
  @debug.assert_eq(pool.active_voice_count(), 0)
  @debug.assert_eq(sched.active_note_count(), 0)
  assert_eq(buffer_abs_sum(left) + buffer_abs_sum(right), 0.0)
  // The pattern queued next replaces the song: it enters at cycle 1, and the
  // song's occurrence stops at its own start, cycle 2, before it sounds.
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(pattern.playback()),
  )
  sched.render_block(left, right)
  @debug.assert_eq(sched.pending_material_change_count(), 2)
  // A cycle is 96,000 samples at 120 BPM, 750 blocks.
  for _ in 1..<751 {
    sched.render_block(left, right)
  }
  @debug.assert_eq(sched.pending_material_change_count(), 1)
  @debug.assert_eq(sched.active_note_count(), 1)
  for _ in 751..<1501 {
    sched.render_block(left, right)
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
    @scheduler.PlaybackSnapshot::pattern(snapshot.playback()),
  )
}

///|
/// Replace the playing material with silence at its next entry boundary.
fn stop(sched : @scheduler.PatternScheduler) -> Unit {
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(silence_snapshot("played").playback()),
  )
}

///|
test "render_block: empty pattern triggers no voices" {
  let (pool, sched, left, right) = make_test_sched()
  let pat : @pattern.PatternDoc[@score.ScoreEvent] = @pattern.PatternDoc::silence(
    id=pid("played"),
  )
  play(sched, pat)
  sched.render_block(left, right)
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
  sched.render_block(left, right)
  assert_true(pool.active_voice_count() >= 1)
  let mut voices_seen = pool.active_voice_count()
  for _i = 1; _i < 376; _i = _i + 1 {
    sched.render_block(left, right)
    if pool.active_voice_count() > voices_seen {
      voices_seen = pool.active_voice_count()
    }
  }
  assert_true(voices_seen >= 2)
}

///|
test "render_block: gate-off fires after note ends" {
  let (_, sched, left, right) = make_test_sched()
  let pat = note_doc(pid("played"), 60.0)
  play(sched, pat)
  sched.render_block(left, right)
  @debug.assert_eq(sched.active_note_count(), 1)
  for _i = 1; _i < 760; _i = _i + 1 {
    sched.render_block(left, right)
  }
  // After crossing cycle boundary, old note expired, new one triggered
  @debug.assert_eq(sched.active_note_count(), 1)
}

///|
test "render_block: gate-off is sent within the block containing the endpoint" {
  let (_, sched, left, right) = make_test_sched()
  let note_pat = note_doc(pid("played"), 60.0)
  play(sched, note_pat)
  sched.render_block(left, right)
  stop(sched)
  for _i = 0; _i < 750; _i = _i + 1 {
    sched.render_block(left, right)
  }
  @debug.assert_eq(sched.sample_counter(), 96128L)
  @debug.assert_eq(sched.active_note_count(), 0)
}

///|
test "render_block: gate fraction ends a note before its next onset" {
  let (_, sched, left, right) = make_test_sched()
  let pat = note_doc(pid("played:note"), 60.0).gate(
    id=pid("played"),
    factor=@pattern.GateFraction::new(@pattern.Rational(1L, 8L)).unwrap(),
  )
  play(sched, pat)
  sched.render_block(left, right)
  stop(sched)
  for _ in 0..<92 {
    sched.render_block(left, right)
  }
  @debug.assert_eq(sched.sample_counter(), 11904L)
  @debug.assert_eq(sched.active_note_count(), 1)
  sched.render_block(left, right)
  @debug.assert_eq(sched.sample_counter(), 12032L)
  @debug.assert_eq(sched.active_note_count(), 0)
}

///|
test "render_block: pan key applies per-voice pan" {
  let (pool, sched, left, right) = make_test_sched()
  let pat = @pattern.PatternDoc::pure(
    id=pid("played"),
    value=played(@pattern.ControlMap::single(Note, 60.0).set(Pan, -1.0)),
  )
  play(sched, pat)
  sched.render_block(left, right)
  @debug.assert_eq(pool.active_voice_count(), 1)
  @debug.assert_eq(sched.active_note_count(), 1)
}

///|
test "render_block: dense pattern fires multiple note-ons per block" {
  let (pool, sched, left, right) = make_test_sched()
  let pat = note_doc(pid("played:note"), 60.0).fast(
    id=pid("played"),
    factor=scale(1000),
  )
  play(sched, pat)
  sched.render_block(left, right)
  assert_true(pool.active_voice_count() >= 1)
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
      let sched = @scheduler.PatternScheduler(bpm=120.0, ctx~, pools=[pool], route=_ => {
        0
      })
      let pat = note_doc(pid("played:note"), 60.0).fast(
        id=pid("played"),
        factor=scale(2),
      )
      let left = @moondsp.AudioBuffer::filled(128)
      let right = @moondsp.AudioBuffer::filled(128)
      play(sched, pat)
      for _i = 0; _i < 800; _i = _i + 1 {
        sched.render_block(left, right)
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
    continue sum + (if v < 0.0 { -v } else { v })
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
  sched.render_block(left, right)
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
test "render_block note pattern produces non-zero output" {
  let (_, sched, left, right) = make_test_sched()
  let pat = note_doc(pid("played"), 60.0)
  // Process several blocks so the oscillator has time to produce output
  play(sched, pat)
  for _i = 0; _i < 4; _i = _i + 1 {
    sched.render_block(left, right)
  }
  let has_nonzero = for i in 0..<left.length() {
    if left.get(i) != 0.0 || right.get(i) != 0.0 {
      break true
    }
  } nobreak {
    false
  }
  inspect(has_nonzero, content="true")
}

///|
test "render_block: pan=-1 routes signal to left buffer only" {
  let (_, sched, left, right) = make_test_sched()
  let pat = @pattern.PatternDoc::pure(
    id=pid("played"),
    value=played(@pattern.ControlMap::single(Note, 60.0).set(Pan, -1.0)),
  )
  // Run 4 blocks so the ADSR attack accumulates audible energy; matches
  // the `render_block note pattern produces non-zero output` test shape.
  play(sched, pat)
  for _i = 0; _i < 4; _i = _i + 1 {
    sched.render_block(left, right)
  }
  let left_energy = buffer_abs_sum(left)
  let right_energy = buffer_abs_sum(right)
  // Strict assertion is on the silent side: pan_right_gain is exactly 0
  // for pan=-1, so right_energy is exactly 0 regardless of envelope phase.
  @debug.assert_eq(right_energy, 0.0)
  // Loose assertion on the active side: any non-zero proves routing fired.
  assert_true(left_energy > 0.0)
}

///|
test "render_block: pan=+1 routes signal to right buffer only" {
  let (_, sched, left, right) = make_test_sched()
  let pat = @pattern.PatternDoc::pure(
    id=pid("played"),
    value=played(@pattern.ControlMap::single(Note, 60.0).set(Pan, 1.0)),
  )
  play(sched, pat)
  for _i = 0; _i < 4; _i = _i + 1 {
    sched.render_block(left, right)
  }
  let left_energy = buffer_abs_sum(left)
  let right_energy = buffer_abs_sum(right)
  @debug.assert_eq(left_energy, 0.0)
  assert_true(right_energy > 0.0)
}

///|
test "render_block multi-block note expiry" {
  let (_, sched, left, right) = make_test_sched()
  let note_pat = note_doc(pid("played"), 60.0)
  // First block triggers the note
  play(sched, note_pat)
  sched.render_block(left, right)
  inspect(sched.active_note_count() > 0, content="true")
  // Now feed silence so no new notes are triggered.
  // Process enough blocks to cross the cycle boundary (750 blocks at 120 BPM)
  // so the original note expires via gate-off.
  stop(sched)
  for _i = 1; _i < 760; _i = _i + 1 {
    sched.render_block(left, right)
  }
  inspect(sched.active_note_count(), content="0")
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
    @scheduler.PlaybackSnapshot::pattern(snapshot.playback()),
  )
  dry_sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(snapshot.playback()),
  )
  let send_left = @moondsp.AudioBuffer::filled(left.length())
  let send_right = @moondsp.AudioBuffer::filled(right.length())
  for enabled in [true, false, true] {
    left.fill(1.0)
    right.fill(-1.0)
    if enabled {
      sched.render_block_with_send(left, right, send_left, send_right)
    } else {
      sched.render_block(left, right)
    }
    dry_sched.render_block(dry_left, dry_right)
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
test "Room scales each post-pan send channel and overwrites previous audio" {
  let (_, sched, left, right) = make_test_sched()
  let snapshot = @pattern.PatternDoc::pure(
    id=pid("room-send"),
    value=played(
      @pattern.ControlMap::single(Note, 60.0).set(Pan, -0.4).set(Room, 0.5),
    ),
  ).lower()
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(snapshot.playback()),
  )
  let send_left = @moondsp.AudioBuffer::filled(left.length(), init=1.0)
  let send_right = @moondsp.AudioBuffer::filled(right.length(), init=-1.0)
  sched.render_block_with_send(left, right, send_left, send_right)
  assert_true(buffer_abs_sum(left) > buffer_abs_sum(right))
  assert_true(buffer_abs_sum(right) > 0.0)
  for i in 0..<left.length() {
    assert_true((send_left.get(i) - left.get(i) * 0.5).abs() < 0.000001)
    assert_true((send_right.get(i) - right.get(i) * 0.5).abs() < 0.000001)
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
    @scheduler.PlaybackSnapshot::pattern(initial.lower().playback()),
  )
  sched.render_block(left, right)
  @debug.assert_eq(sched.active_note_count(), 2)
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(replacement.lower().playback()),
  )
  let old_outcome = pattern_effect(
    sched,
    @scheduler.PatternVoiceScope::node(selected),
    @scheduler.ActiveVoiceEffect::Kill,
  )
  @debug.assert_eq(old_outcome.detached_note_count, 1)
  @debug.assert_eq(sched.active_note_count(), 1)
  for _ in 0..<760 {
    sched.render_block(left, right)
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
    length_cycles=@pattern.Rational::from_int(4),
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
    length_cycles=@pattern.Rational::from_int(4),
    layers=[
      @song.SectionLayer(id=lead_id, content=edited_lead),
      @song.SectionLayer(id=pad_id, content=pad),
    ],
  )
  let replacement = scheduler_song([
    @song.SongPart(id=occurrence, section=replacement_section),
  ])
  sched.queue_playback_snapshot(@scheduler.PlaybackSnapshot::song(initial))
  sched.render_block(left, right)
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
    sched.render_block(left, right)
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
test "Retune changes only its instrument's voices" {
  let (synth, _, ctx) = make_test_pool()
  // The other graph binds no keys.
  let other = @moondsp.VoicePool(
    @moondsp.BoundTemplate::of(
      @moondsp.AnalyzedGraph::analyze(
        @moondsp.GraphDocument::of([
          ("osc", @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 220.0)),
          ("out", @moondsp.DspNode::output("osc")),
        ]),
      ),
      [],
    ),
    ctx,
    max_voices=4,
  )
  let sched = @scheduler.PatternScheduler(
    bpm=120.0,
    ctx~,
    pools=[other, synth],
    route=sound => if sound is Note(_, pitch~) && pitch == 62.0 { 0 } else { 1 },
  )
  let root = pid("two-instruments")
  let doc = @pattern.PatternDoc::stack(id=root, docs=[
    note_doc(pid("synth-note"), 60.0),
    note_doc(pid("other-note"), 62.0),
  ])
  sched.queue_playback_snapshot(
    @scheduler.PlaybackSnapshot::pattern(doc.lower().playback()),
  )
  let left = @moondsp.AudioBuffer::filled(128)
  let right = @moondsp.AudioBuffer::filled(128)
  sched.render_block(left, right)
  @debug.assert_eq(synth.active_voice_count(), 1)
  @debug.assert_eq(other.active_voice_count(), 1)
  let mute = @scheduler.VoiceControlBatch(
    instrument=1,
    (synth.slot(Gain).unwrap(), 0.0),
  )
  let outcome = pattern_effect(
    sched,
    @scheduler.PatternVoiceScope::node(root),
    @scheduler.ActiveVoiceEffect::Retune(mute),
  )
  @debug.assert_eq(outcome.retuned_voice_count, 1)
  // The synth is muted; the other instrument still sounds.
  sched.render_block(left, right)
  assert_true(buffer_abs_sum(left) > 0.0)
}

///|
/// The positive whole time scale `n`.
fn scale(n : Int32) -> @pattern.TimeScale {
  @pattern.TimeScale::new(@pattern.Rational::from_int(n)).unwrap()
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
