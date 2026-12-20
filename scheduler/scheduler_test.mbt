///|
test "OfflineRenderer constructor initializes with zero position" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  let sched = poolless_scheduler(ctx)
  @debug.assert_eq(sched.sample_counter(), 0L)
  @debug.assert_eq(sched.active_note_count(), 0)
}

///|
test "OfflineRenderer::bpm round-trips construction and set_tempo" {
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
  @moondsp.VoicePool[@control.Control],
  @moondsp.Patch[@moondsp.Control],
  @moondsp.DspContext,
) raise {
  let template : @moondsp.Patch[@moondsp.Control] = @moondsp.Patch::build(p => {
    let osc = p.oscillator(
      p.param(Note, default=440.0, unit=MidiToHz),
      waveform=Sine,
    )
    let env = p.adsr(
      attack=0.00001,
      decay=0.0001,
      sustain=0.7,
      release=0.0003,
      gate=p.gate(Gate),
    )
    osc.shaped_by(env, level=1.0)
  })
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  let pool = Ok(
    @moondsp.VoicePool(
      template,
      ctx,
      max_voices=4,
      gate_key=Gate,
      mix=@moondsp.VoiceMixKeys(gain=Gain, pan=Pan, reverb_send=ReverbSend),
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
  @moondsp.VoicePool[@control.Control],
  @scheduler.OfflineRenderer,
  @moondsp.StereoBuffer,
) raise {
  let (pool, _, sched, output) = routed_test_sched()
  (pool, sched, output)
}

///|
/// `make_test_sched`, with the id its scheduler plays the pool by.
fn routed_test_sched() -> (
  @moondsp.VoicePool[@control.Control],
  @scheduler.PoolId,
  @scheduler.OfflineRenderer,
  @moondsp.StereoBuffer,
) raise {
  let (pool, _, ctx) = make_test_pool()
  let pools = @scheduler.VoicePools::VoicePools()
  let id = pools.add(pool)
  let sched = @scheduler.OfflineRenderer::OfflineRenderer(
    tempo=tempo(120.0),
    ctx~,
    pools~,
    route=_ => id,
  )
  (pool, id, sched, @moondsp.StereoBuffer::filled(128))
}

///|
fn tempo(bpm : Double) -> @transport.Tempo raise {
  @transport.Tempo(bpm)
}

///|
/// A scheduler at `bpm` whose only pool, `pool`, plays every sound.
fn scheduler_on(
  pool : @moondsp.VoicePool[@control.Control],
  ctx : @moondsp.DspContext,
  bpm~ : Double = 120.0,
) -> @scheduler.OfflineRenderer raise {
  let pools = @scheduler.VoicePools::VoicePools()
  let id = pools.add(pool)
  @scheduler.OfflineRenderer::OfflineRenderer(tempo=tempo(bpm), ctx~, pools~, route=_ =>
    id)
}

///|
/// A scheduler at 120 BPM with no pools, given no sound to play.
fn poolless_scheduler(
  ctx : @moondsp.DspContext,
) -> @scheduler.OfflineRenderer raise {
  @scheduler.OfflineRenderer::OfflineRenderer(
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
  let sched = @scheduler.OfflineRenderer::OfflineRenderer(
    tempo=tempo(120.0),
    ctx~,
    pools~,
    route=sound => if sound is Hit(_) { drums } else { synths },
  )
  let doc = @pattern.PatternDoc::stack(id=pid("routed-events"), docs=[
    hit_doc(pid("routed-drum"), drum_named("bd")),
    note_doc(pid("routed-synth"), 60.0),
  ])
  sched.queue(doc.lower())
  let output = @moondsp.StereoBuffer::filled(128)
  assert_true(sched.render(output=output.mut_view()) is Completed)
  @debug.assert_eq(drum.active_voice_count(), 1)
  @debug.assert_eq(synth.active_voice_count(), 1)
  @debug.assert_eq(sched.active_note_count(), 2)
}

///|
/// A pool of one voice whose graph plays a constant 3.0e38 from its onset.
fn loud_pool(
  ctx : @moondsp.DspContext,
) -> @moondsp.VoicePool[@control.Control] raise {
  let template : @moondsp.Patch[@moondsp.Control] = @moondsp.Patch::build(p => {
    let env = p.adsr(
      attack=0.0,
      decay=0.0,
      sustain=1.0,
      release=0.01,
      gate=p.gate(Gate),
    )
    p.constant(3.0e38).shaped_by(env, level=1.0)
  })
  @moondsp.VoicePool(
    template,
    ctx,
    max_voices=1,
    gate_key=Gate,
    mix=@moondsp.VoiceMixKeys(gain=Gain, pan=Pan, reverb_send=ReverbSend),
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
  let sched = @scheduler.OfflineRenderer::OfflineRenderer(
    tempo=tempo(120.0),
    ctx~,
    pools~,
    route=sound => if sound is Hit(_) { drums } else { synths },
  )
  let doc = @pattern.PatternDoc::stack(id=pid("loud-events"), docs=[
    hit_doc(pid("loud-drum"), drum_named("bd")),
    note_doc(pid("loud-synth"), 60.0),
  ])
  sched.queue(doc.lower())
  let output = @moondsp.StereoBuffer::filled(128)
  let left = output.left()
  let right = output.right()
  assert_eq(sched.last_sanitized_count(), 0)
  assert_true(sched.render(output=output.mut_view()) is Completed)
  assert_eq(drum.last_sanitized_count(), 0)
  assert_eq(synth.last_sanitized_count(), 0)
  assert_eq(sched.last_sanitized_count(), 256)
  assert_eq(buffer_abs_sum(left) + buffer_abs_sum(right), 0.0)
}

///|
fn assert_nothing_playing(sched : @scheduler.OfflineRenderer) -> Unit raise {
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
) -> @pattern.PatternSnapshot[@score.ScoreEvent, Unit] {
  note_doc(pid(id_value), note_value).lower() catch {
    _ => abort("expected pattern snapshot")
  }
}

///|
fn silence_snapshot(
  id_value : String,
) -> @pattern.PatternSnapshot[@score.ScoreEvent, Unit] {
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
) -> @song.Section[@pattern.PatternSnapshot[@score.ScoreEvent, Unit]] {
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
    @song.SongPart[@pattern.PatternSnapshot[@score.ScoreEvent, Unit]],
  ],
) -> @song.Song[@pattern.PatternSnapshot[@score.ScoreEvent, Unit]] {
  @song.Song(parts~) catch {
    _ => abort("expected song")
  }
}

///|
test "render_block: pending snapshot commits at block boundary" {
  let (pool, sched, output) = make_test_sched()
  sched.queue(note_snapshot("snapshot_note", 60.0))
  assert_nothing_playing(sched)
  @debug.assert_eq(pool.active_voice_count(), 0)
  assert_true(sched.render(output=output.mut_view()) is Completed)
  @debug.assert_eq(pool.active_voice_count(), 1)
  @debug.assert_eq(sched.active_note_count(), 1)
  @debug.assert_eq(sched.sample_counter(), 128L)
}

///|
test "Release detaches the note while its tail finishes sounding" {
  let (_, sched, output) = make_test_sched()
  let left = output.left()
  let right = output.right()
  let root = pid("release")
  sched.queue(note_snapshot(root.value(), 60.0))
  assert_true(sched.render(output=output.mut_view()) is Completed)
  let outcome = pattern_effect(
    sched,
    @scheduler.PatternVoiceScope::node(root),
    @scheduler.ActiveVoiceEffect::Release,
  )
  @debug.assert_eq(outcome.detached_note_count, 1)
  @debug.assert_eq(sched.active_note_count(), 0)
  assert_true(sched.render(output=output.mut_view()) is Completed)
  assert_true(buffer_abs_sum(left) > 0.0)
  assert_true(sched.render(output=output.mut_view()) is Completed)
  @debug.assert_eq(buffer_abs_sum(left) + buffer_abs_sum(right), 0.0)
}

///|
test "Rejected retune preserves audio and the previously queued snapshot" {
  let (pool, id, sched, output) = routed_test_sched()
  let left = output.left()
  let right = output.right()
  let (_, reference, expected_output) = make_test_sched()
  let expected_left = expected_output.left()
  let expected_right = expected_output.right()
  let root = pid("rejected-retune")
  let playing = note_snapshot(root.value(), 60.0)
  sched.queue(playing)
  reference.queue(playing)
  assert_true(sched.render(output=output.mut_view()) is Completed)
  assert_true(reference.render(output=expected_output.mut_view()) is Completed)
  let pending = silence_snapshot("already-queued")
  sched.queue(pending)
  reference.queue(pending)
  // A valid mutation followed by an invalid one must not partially apply:
  // no frequency is NaN.
  let invalid = @scheduler.RetuneBatch(pool=id, capacity=2)
  invalid
  ..set(pool.control(Gain).unwrap(), 0.0)
  .set(pool.control(Note).unwrap(), 0.0 / 0.0)
  assert_true(
    sched.queue_pattern_edit(
      note_snapshot("rejected-replacement", 72.0),
      @scheduler.PatternVoiceScope::node(root),
      @scheduler.ActiveVoiceEffect::Retune(invalid),
      @scheduler.ActiveVoiceEffectOutcome(),
    )
    is PatchRejected,
  )
  assert_true(sched.render(output=output.mut_view()) is Completed)
  assert_true(reference.render(output=expected_output.mut_view()) is Completed)
  for i in 0..<left.length() {
    @debug.assert_eq(left.get(i), expected_left.get(i))
    @debug.assert_eq(right.get(i), expected_right.get(i))
  }
  // Cross the next cycle onset and the old note's release tail.
  for _ in 0..<760 {
    assert_true(sched.render(output=output.mut_view()) is Completed)
  }
  @debug.assert_eq(sched.active_note_count(), 0)
  @debug.assert_eq(buffer_abs_sum(left) + buffer_abs_sum(right), 0.0)
}

///|
test "Song layer selection does not cross section boundaries" {
  let (_, sched, output) = make_test_sched()
  let left = output.left()
  let right = output.right()
  let (_, reference, expected_output) = make_test_sched()
  let expected_left = expected_output.left()
  let expected_right = expected_output.right()
  reference.queue(note_snapshot("unrelated", 72.0))
  assert_true(reference.render(output=expected_output.mut_view()) is Completed)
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
  sched.queue(song)
  assert_true(sched.render(output=output.mut_view()) is Completed)
  let outcome = song_effect(
    sched,
    @scheduler.SongVoiceScope::layer(sid("selected"), layer),
    @scheduler.ActiveVoiceEffect::Silence,
  )
  @debug.assert_eq(outcome.detached_note_count, 1)
  @debug.assert_eq(sched.active_note_count(), 1)
  assert_true(sched.render(output=output.mut_view()) is Completed)
  assert_true(reference.render(output=expected_output.mut_view()) is Completed)
  assert_true(buffer_abs_sum(expected_left) > 0.0)
  for i in 0..<left.length() {
    @debug.assert_eq(left.get(i), expected_left.get(i))
    @debug.assert_eq(right.get(i), expected_right.get(i))
  }
}

///|
test "Retune preflights later voices before mutating the first voice" {
  let (pool, id, sched, output) = routed_test_sched()
  let left = output.left()
  let right = output.right()
  let (reference_pool, reference, expected_output) = make_test_sched()
  let expected_left = expected_output.left()
  let expected_right = expected_output.right()
  let root = pid("mixed-templates")
  for (p, s) in [(pool, sched), (reference_pool, reference)] {
    s.queue(note_snapshot(root.value(), 60.0))
    assert_true(s.render(output=output.mut_view()) is Completed)
    // Old voices have an ADSR named `env`; new voices name theirs `gate`.
    // Old voices bind Gain to their voice frame, which takes every value;
    // new voices bind it to their envelope depth, which takes no NaN.
    p.set_patch(
      @moondsp.Patch::build(b => {
        let env = b.adsr(
          attack=0.00001,
          decay=0.0001,
          sustain=0.7,
          release=0.0003,
          gate=b.gate(Gate),
        )
        let osc = b.oscillator(b.param(Note, default=440.0), waveform=Sine)
        osc.shaped_by(env, level=b.bind(Gain, default=1.0))
      }),
    )
    // A distinct entry starts while the retiring original voice is still held.
    let quick = @pattern.PatternDoc::stack(id=root, docs=[
      note_doc(pid("mixed-templates-new:note"), 60.0).fast(
        id=pid("mixed-templates-new"),
        factor=scale(400),
      ),
    ])
    s.queue(quick.lower())
    assert_true(s.render(output=output.mut_view()) is Completed)
  }
  @debug.assert_eq(sched.active_note_count(), 2)
  // The original voice takes the NaN gain; the new voice refuses it.
  let controls = @scheduler.RetuneBatch(pool=id, capacity=1)
  controls.set(pool.control(Gain).unwrap(), 0.0 / 0.0)
  assert_true(
    sched.apply_pattern_voice_effect(
      @scheduler.PatternVoiceScope::node(root),
      @scheduler.ActiveVoiceEffect::Retune(controls),
      @scheduler.ActiveVoiceEffectOutcome(),
    )
    is PatchRejected,
  )
  assert_true(sched.render(output=output.mut_view()) is Completed)
  assert_true(reference.render(output=expected_output.mut_view()) is Completed)
  for i in 0..<left.length() {
    @debug.assert_eq(left.get(i), expected_left.get(i))
    @debug.assert_eq(right.get(i), expected_right.get(i))
  }
}

///|
test "a voice control batch of negative capacity is refused" {
  let (pool, id, _, _) = routed_test_sched()
  let refused = try @scheduler.RetuneBatch(pool=id, capacity=-1) catch {
    error => Some(error)
  } noraise {
    _ => None
  }
  @debug.assert_eq(
    refused,
    Some(@moondsp.ControlBatchError::NegativeCapacity(-1)),
  )
  let gain = pool.control(Gain).unwrap()
  let batch = @scheduler.RetuneBatch(pool=id, capacity=1)
  @debug.assert_eq(batch.capacity(), 1)
  @debug.assert_eq(batch.length(), 0)
  assert_false(batch.is_full())
  assert_false(batch.is_overflowed())
  batch..set(gain, 0.5).set(gain, 0.25)
  assert_true(batch.is_full())
  assert_true(batch.is_overflowed())
  batch..clear().set(gain, 0.5)
  assert_false(batch.is_overflowed())
  @debug.assert_eq(batch.length(), 1)
}

///|
test "render_block: queued snapshot does not backfill past onsets" {
  let (pool, sched, output) = make_test_sched()
  assert_true(sched.render(output=output.mut_view()) is Completed)
  @debug.assert_eq(sched.sample_counter(), 128L)
  sched.queue(note_snapshot("late_snapshot_note", 60.0))
  assert_true(sched.render(output=output.mut_view()) is Completed)
  @debug.assert_eq(pool.active_voice_count(), 0)
  @debug.assert_eq(sched.active_note_count(), 0)
  @debug.assert_eq(sched.sample_counter(), 256L)
}

///|
test "render_block: silent edit lets active note ring" {
  let (pool, sched, output) = make_test_sched()
  sched.queue(note_snapshot("ring_note", 60.0))
  assert_true(sched.render(output=output.mut_view()) is Completed)
  @debug.assert_eq(pool.active_voice_count(), 1)
  @debug.assert_eq(sched.active_note_count(), 1)
  sched.queue(silence_snapshot("ring_silence"))
  assert_true(sched.render(output=output.mut_view()) is Completed)
  @debug.assert_eq(pool.active_voice_count(), 1)
  @debug.assert_eq(sched.active_note_count(), 1)
}

///|
test "render_block: multiple pending snapshots keep the latest" {
  let (pool, sched, output) = make_test_sched()
  sched.queue(note_snapshot("coalesced_note", 60.0))
  sched.queue(silence_snapshot("coalesced_silence"))
  assert_true(sched.render(output=output.mut_view()) is Completed)
  @debug.assert_eq(pool.active_voice_count(), 0)
  @debug.assert_eq(sched.active_note_count(), 0)
}

///|
test "render_block: pending song snapshot commits at block boundary" {
  let (_, sched, output) = make_test_sched()
  let main_id = oid("song-snapshot:main")
  let section = scheduler_section("section:song-snapshot", 60.0)
  let song = scheduler_song([@song.SongPart(id=main_id, section~)])
  sched.queue(song)
  assert_nothing_playing(sched)
  assert_true(sched.render(output=output.mut_view()) is Completed)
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
  let (_, sched, output) = make_test_sched()
  let main_id = oid("song-snapshot:same-layout")
  let section_id = "section:same-layout"
  let layer_id = lid("\{section_id}:main")
  let section = scheduler_section(section_id, 60.0)
  let doc = scheduler_song([@song.SongPart(id=main_id, section~)])
  sched.queue(doc)
  assert_true(sched.render(output=output.mut_view()) is Completed)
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
  sched.queue(edited)
  assert_true(sched.render(output=output.mut_view()) is Completed)
  @debug.assert_eq(sched.sample_counter(), 256L)
}

///|
test "render_block: earlier song onset does not backfill past events" {
  let (pool, sched, output) = make_test_sched()
  let main_id = oid("song-snapshot:no-backfill")
  let section = scheduler_section("section:no-backfill", 60.0)
  let doc = scheduler_song([
    try! @song.SongPart::at(
      id=main_id,
      start=@time.Rational::from_int(1),
      section~,
    ),
  ])
  sched.queue(doc)
  assert_true(sched.render(output=output.mut_view()) is Completed)
  @debug.assert_eq(pool.active_voice_count(), 0)
  let edited = scheduler_song([@song.SongPart(id=main_id, section~)])
  sched.queue(edited)
  assert_true(sched.render(output=output.mut_view()) is Completed)
  @debug.assert_eq(pool.active_voice_count(), 0)
  @debug.assert_eq(sched.active_note_count(), 0)
  @debug.assert_eq(sched.sample_counter(), 256L)
}

///|
test "render_block: moving a song occurrence lets an active note ring" {
  let (pool, sched, output) = make_test_sched()
  let main_id = oid("song-snapshot:ring")
  let section = scheduler_section("section:ring", 60.0)
  let doc = scheduler_song([@song.SongPart(id=main_id, section~)])
  sched.queue(doc)
  assert_true(sched.render(output=output.mut_view()) is Completed)
  @debug.assert_eq(pool.active_voice_count(), 1)
  @debug.assert_eq(sched.active_note_count(), 1)
  let edited = scheduler_song([
    try! @song.SongPart::at(
      id=main_id,
      start=@time.Rational::from_int(2),
      section~,
    ),
  ])
  sched.queue(edited)
  assert_true(sched.render(output=output.mut_view()) is Completed)
  @debug.assert_eq(pool.active_voice_count(), 1)
  @debug.assert_eq(sched.active_note_count(), 1)
}

///|
test "render_block: multiple pending song snapshots keep the latest" {
  let (pool, sched, output) = make_test_sched()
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
  sched.queue(first)
  sched.queue(latest)
  assert_true(sched.render(output=output.mut_view()) is Completed)
  @debug.assert_eq(pool.active_voice_count(), 0)
  @debug.assert_eq(sched.active_note_count(), 0)
}

///|
test "a later queued snapshot replaces an earlier one in the one pending slot" {
  // The pattern would sound at once; the song queued after it starts at cycle 2.
  let (pool, sched, output) = make_test_sched()
  let left = output.left()
  let right = output.right()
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
  sched.queue(pattern)
  sched.queue(song)
  assert_eq(sched.active_note_count(), 0)
  assert_true(sched.render(output=output.mut_view()) is Completed)
  @debug.assert_eq(pool.active_voice_count(), 0)
  @debug.assert_eq(sched.active_note_count(), 0)
  assert_eq(buffer_abs_sum(left) + buffer_abs_sum(right), 0.0)
  // The pattern queued next replaces the song at once, and enters at cycle 1.
  sched.queue(pattern)
  assert_true(sched.render(output=output.mut_view()) is Completed)
  // A cycle is 96,000 samples at 120 BPM, 750 blocks.
  for _ in 1..<751 {
    assert_true(sched.render(output=output.mut_view()) is Completed)
  }
  @debug.assert_eq(sched.active_note_count(), 1)
  for _ in 751..<1501 {
    assert_true(sched.render(output=output.mut_view()) is Completed)
  }
  // Only the pattern's cycle-2 note sounds; the song never started.
  @debug.assert_eq(sched.active_note_count(), 1)
}

///|
test "render_block: empty pattern triggers no voices" {
  let (pool, sched, output) = make_test_sched()
  let pat : @pattern.PatternDoc[@score.ScoreEvent] = @pattern.PatternDoc::silence(
    id=pid("played"),
  )
  sched.play(pat.lower())
  assert_true(sched.render(output=output.mut_view()) is Completed)
  @debug.assert_eq(pool.active_voice_count(), 0)
  @debug.assert_eq(sched.active_note_count(), 0)
}

///|
test "render_block: fast(2) triggers two voices per cycle" {
  let (pool, sched, output) = make_test_sched()
  let pat = note_doc(pid("played:note"), 60.0).fast(
    id=pid("played"),
    factor=scale(2),
  )
  sched.play(pat.lower())
  assert_true(sched.render(output=output.mut_view()) is Completed)
  assert_true(pool.active_voice_count() >= 1)
  let mut voices_seen = pool.active_voice_count()
  for _i = 1; _i < 376; _i = _i + 1 {
    assert_true(sched.render(output=output.mut_view()) is Completed)
    if pool.active_voice_count() > voices_seen {
      voices_seen = pool.active_voice_count()
    }
  }
  assert_true(voices_seen >= 2)
}

///|
test "render_block: gate-off is sent within the block containing the endpoint" {
  let (_, sched, output) = make_test_sched()
  let note_pat = note_doc(pid("played"), 60.0)
  sched.play(note_pat.lower())
  assert_true(sched.render(output=output.mut_view()) is Completed)
  sched.queue(silence_snapshot("played"))
  for _i = 0; _i < 750; _i = _i + 1 {
    assert_true(sched.render(output=output.mut_view()) is Completed)
  }
  @debug.assert_eq(sched.sample_counter(), 96128L)
  @debug.assert_eq(sched.active_note_count(), 0)
}

///|
#derive(Debug)
priv enum GateRenderScenario {
  OpenUnit(Double, Double)
  ZeroSkip(Double, Bool)
  ZeroWithHold(Double, Double)
  OutOfRange(Double, Double)
}

///|
impl @cqc.Arbitrary for GateRenderScenario with fn arbitrary(size, rs) {
  let gen_pitch = @cqc.int_range(36, 95, inclusive=true).map(p => p.to_double())
  let gen_open = @cqc.frequency([
    (1, @cqc.int_range(1, 7, inclusive=true).map(k => k.to_double() / 16.0)),
    (1, @cqc.int_range(5, 94, inclusive=true).map(p => p.to_double() / 100.0)),
  ]).zip_with(gen_pitch, (r, p) => GateRenderScenario::OpenUnit(r, p))
  let gen_zero = gen_pitch.zip_with(@cqc.spawn(), (p, neg) => {
    GateRenderScenario::ZeroSkip(p, neg)
  })
  let gen_hold = gen_pitch.zip_with(
    @cqc.int_range(1, 50, inclusive=true).map(cs => cs.to_double() / 100.0),
    (p, h) => GateRenderScenario::ZeroWithHold(p, h),
  )
  let gen_bad = @cqc.frequency([
    (
      2,
      @cqc.int_range(1, 499, inclusive=true).map(k => -(k.to_double() / 100.0)),
    ),
    (
      2,
      @cqc.int_range(1, 499, inclusive=true).map(k => {
        1.0 + k.to_double() / 100.0
      }),
    ),
    (1, @cqc.pure(1.0 / 0.0)),
    (1, @cqc.pure(-1.0 / 0.0)),
  ]).zip_with(gen_pitch, (bad, p) => GateRenderScenario::OutOfRange(bad, p))
  @cqc.frequency([(2, gen_open), (2, gen_zero), (2, gen_hold), (3, gen_bad)]).run(
    size, rs,
  )
}

///|
impl @cqc.Shrink for GateRenderScenario with fn shrink(self) {
  match self {
    OpenUnit(r, p) =>
      @cqc.Shrink::shrink(p - 36.0)
      .filter(d => d >= 0.0)
      .map(d => OpenUnit(r, 36.0 + d))
    ZeroSkip(p, neg) =>
      @cqc.Shrink::shrink(p - 36.0)
      .filter(d => d >= 0.0)
      .map(d => ZeroSkip(36.0 + d, neg))
    ZeroWithHold(p, h) =>
      @cqc.Shrink::shrink(p - 36.0)
      .filter(d => d >= 0.0)
      .map(d => ZeroWithHold(36.0 + d, h))
    OutOfRange(bad, p) =>
      @cqc.Shrink::shrink(p - 36.0)
      .filter(d => d >= 0.0)
      .map(d => OutOfRange(bad, 36.0 + d))
  }
}

///|
test "render_block: gate ratio policy governs voice trigger, rejection, and release" {
  @cqc.check(
    (scenario : GateRenderScenario) => {
      let (pool, sched, output) = make_test_sched()
      match scenario {
        OpenUnit(ratio, pitch) => {
          let pat = @pattern.PatternDoc::merge_control(
            id=pid("played"),
            left=note_doc(pid("played:note"), pitch),
            right=@pattern.PatternDoc::pure(
              id=pid("played:gate"),
              value=@pattern.ControlMap::single(GateRatio, ratio),
            ),
          )
          sched.play(pat.lower())
          assert_true(sched.render(output=output.mut_view()) is Completed)
          sched.queue(silence_snapshot("played"))
          let expected_end = (96000.0 * ratio).to_int64()
          let release_block = ((expected_end + 127L) / 128L).to_int()
          for _ in 1..<(release_block - 1) {
            assert_true(sched.render(output=output.mut_view()) is Completed)
          }
          @debug.assert_eq(
            sched.sample_counter(),
            (release_block - 1).to_int64() * 128L,
          )
          @debug.assert_eq(sched.active_note_count(), 1)
          assert_true(sched.render(output=output.mut_view()) is Completed)
          @debug.assert_eq(
            sched.sample_counter(),
            release_block.to_int64() * 128L,
          )
          @debug.assert_eq(sched.active_note_count(), 0)
        }
        ZeroSkip(pitch, neg_zero) => {
          let zero = if neg_zero { -0.0 } else { 0.0 }
          let pat = @pattern.PatternDoc::merge_control(
            id=pid("played"),
            left=note_doc(pid("played:note"), pitch),
            right=@pattern.PatternDoc::pure(
              id=pid("played:gate"),
              value=@pattern.ControlMap::single(GateRatio, zero),
            ),
          )
          sched.play(pat.lower())
          assert_true(sched.render(output=output.mut_view()) is Completed)
          @debug.assert_eq(sched.active_note_count(), 0)
          @debug.assert_eq(pool.active_voice_count(), 0)
        }
        ZeroWithHold(pitch, hold_s) => {
          let pat = @pattern.PatternDoc::merge_control(
            id=pid("played"),
            left=@pattern.PatternDoc::merge_control(
              id=pid("played:with_gate"),
              left=note_doc(pid("played:note"), pitch),
              right=@pattern.PatternDoc::pure(
                id=pid("played:gate"),
                value=@pattern.ControlMap::single(GateRatio, 0.0),
              ),
            ),
            right=@pattern.PatternDoc::pure(
              id=pid("played:hold"),
              value=@pattern.ControlMap::single(Hold, hold_s),
            ),
          )
          sched.play(pat.lower())
          assert_true(sched.render(output=output.mut_view()) is Completed)
          @debug.assert_eq(sched.rejected_note_count(), 0)
          @debug.assert_eq(sched.active_note_count(), 1)
          @debug.assert_eq(pool.active_voice_count(), 1)
        }
        OutOfRange(bad_ratio, pitch) => {
          let pat = @pattern.PatternDoc::merge_control(
            id=pid("played"),
            left=note_doc(pid("played:note"), pitch),
            right=@pattern.PatternDoc::pure(
              id=pid("played:gate"),
              value=@pattern.ControlMap::single(GateRatio, bad_ratio),
            ),
          )
          sched.play(pat.lower())
          assert_true(sched.render(output=output.mut_view()) is Completed)
          @debug.assert_eq(sched.rejected_note_count(), 1)
          @debug.assert_eq(sched.active_note_count(), 0)
          @debug.assert_eq(pool.active_voice_count(), 0)
        }
      }
      true
    },
    observe=scenario => {
      [
        @cqc.classify(scenario is OpenUnit(_, _), "open-unit release"),
        @cqc.classify(scenario is ZeroSkip(_, _), "zero skip"),
        @cqc.classify(scenario is ZeroWithHold(_, _), "zero + hold override"),
        @cqc.classify(scenario is OutOfRange(_, _), "out-of-range reject"),
      ]
    },
    count=32,
  )
}

///|
#derive(Debug)
priv struct TempoRetimingCase {
  new_bpm : Double
  sample_at_0 : Int64
  spc : Int64
  ratio : Double
}

///|
impl @feat.Enumerable for TempoRetimingCase with fn enumerate() {
  let cases : Array[TempoRetimingCase] = []
  for
    triple in [
      (240.0, 64L, 48000L),
      (480.0, 96L, 24000L),
      (960.0, 112L, 12000L),
    ] {
    let (new_bpm, sample_at_0, spc) = triple
    for num in 1..<8 {
      cases.push(TempoRetimingCase::{
        new_bpm,
        sample_at_0,
        spc,
        ratio: num.to_double() / 8.0,
      })
    }
  }
  @feat.finite(@list.List(cases))
}

///|
test "render_block: scaled gate ratio retimes proportionally on tempo change" {
  @feat.small_check_error(
    (c : TempoRetimingCase) => {
      let (_, sched, output) = make_test_sched()
      let pat = @pattern.PatternDoc::merge_control(
        id=pid("played"),
        left=note_doc(pid("played:note"), 60.0),
        right=@pattern.PatternDoc::pure(
          id=pid("played:gate"),
          value=@pattern.ControlMap::single(GateRatio, c.ratio),
        ),
      )
      sched.play(pat.lower())
      assert_true(sched.render(output=output.mut_view()) is Completed)
      sched.queue(silence_snapshot("played"))
      @debug.assert_eq(sched.sample_counter(), 128L)
      @debug.assert_eq(sched.active_note_count(), 1)
      sched.set_tempo(@transport.Tempo(c.new_bpm))
      let expected_end = c.sample_at_0 +
        (c.spc.to_double() * c.ratio).to_int64()
      let release_block = ((expected_end + 127L) / 128L).to_int()
      for _ in 1..<(release_block - 1) {
        assert_true(sched.render(output=output.mut_view()) is Completed)
      }
      @debug.assert_eq(
        sched.sample_counter(),
        (release_block - 1).to_int64() * 128L,
      )
      @debug.assert_eq(sched.active_note_count(), 1)
      assert_true(sched.render(output=output.mut_view()) is Completed)
      @debug.assert_eq(sched.sample_counter(), release_block.to_int64() * 128L)
      @debug.assert_eq(sched.active_note_count(), 0)
    },
    max_size=21,
  )
}

///|
test "render_block: dense pattern fires multiple note-ons per block" {
  let (pool, sched, output) = make_test_sched()
  let pat = note_doc(pid("played:note"), 60.0).fast(
    id=pid("played"),
    factor=scale(1000),
  )
  sched.play(pat.lower())
  assert_true(sched.render(output=output.mut_view()) is Completed)
  // Onsets at samples 0 and 96: the first note has ended and still rings.
  @debug.assert_eq(pool.active_voice_count(), 2)
  @debug.assert_eq(sched.active_note_count(), 1)
}

///|
test "render_block: stolen voice gate-off is harmless" {
  let template : @moondsp.Patch[@moondsp.Control] = @moondsp.Patch::build(p => {
    let osc = p.oscillator(p.param(Note, default=440.0), waveform=Sine)
    let env = p.adsr(
      attack=0.00001,
      decay=0.0001,
      sustain=0.7,
      release=0.0003,
      gate=p.gate(Gate),
    )
    osc.shaped_by(env, level=1.0)
  })
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  let pool = Ok(@moondsp.VoicePool(template, ctx, max_voices=1, gate_key=Gate)) catch {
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
      let output = @moondsp.StereoBuffer::filled(128)
      sched.play(pat.lower())
      for _i = 0; _i < 800; _i = _i + 1 {
        assert_true(sched.render(output=output.mut_view()) is Completed)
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
  let (_, sched, output) = make_test_sched()
  let left = output.left()
  let right = output.right()
  let pat : @pattern.PatternDoc[@score.ScoreEvent] = @pattern.PatternDoc::silence(
    id=pid("played"),
  )
  sched.play(pat.lower())
  assert_true(sched.render(output=output.mut_view()) is Completed)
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
  let (_, sched, output) = make_test_sched()
  let left = output.left()
  let right = output.right()
  let (_, dry_sched, dry_output) = make_test_sched()
  let dry_left = dry_output.left()
  let dry_right = dry_output.right()
  let snapshot = @pattern.PatternDoc::pure(
    id=pid("send-toggle"),
    value=played(@pattern.ControlMap::single(Note, 60.0).set(ReverbSend, 0.5)),
  ).lower()
  sched.queue(snapshot)
  dry_sched.queue(snapshot)
  let reverb_send = @moondsp.StereoBuffer::filled(output.length())
  let send_left = reverb_send.left()
  let send_right = reverb_send.right()
  for enabled in [true, false, true] {
    left.fill(1.0)
    right.fill(-1.0)
    if enabled {
      assert_true(
        sched.render(
          output=output.mut_view(),
          reverb_send=reverb_send.mut_view(),
        )
        is Completed,
      )
    } else {
      assert_true(sched.render(output=output.mut_view()) is Completed)
    }
    assert_true(dry_sched.render(output=dry_output.mut_view()) is Completed)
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
  let (_, sched, output) = make_test_sched()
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
  sched.queue(initial.lower())
  assert_true(sched.render(output=output.mut_view()) is Completed)
  @debug.assert_eq(sched.active_note_count(), 2)
  sched.queue(replacement.lower())
  let old_outcome = pattern_effect(
    sched,
    @scheduler.PatternVoiceScope::node(selected),
    @scheduler.ActiveVoiceEffect::Silence,
  )
  @debug.assert_eq(old_outcome.detached_note_count, 1)
  @debug.assert_eq(sched.active_note_count(), 1)
  for _ in 0..<760 {
    assert_true(sched.render(output=output.mut_view()) is Completed)
  }
  let new_outcome = pattern_effect(
    sched,
    @scheduler.PatternVoiceScope::node(selected),
    @scheduler.ActiveVoiceEffect::Silence,
  )
  @debug.assert_eq(new_outcome.detached_note_count, 1)
  // The sibling remains audible after both selected generations are killed.
  @debug.assert_eq(sched.active_note_count(), 1)
}

///|
test "deferred song replacement preserves selected layer provenance" {
  let (_, sched, output) = make_test_sched()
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
  sched.queue(initial)
  assert_true(sched.render(output=output.mut_view()) is Completed)
  @debug.assert_eq(sched.active_note_count(), 2)
  sched.queue(replacement)
  let old_outcome = song_effect(
    sched,
    @scheduler.SongVoiceScope::layer(section_id, lead_id),
    @scheduler.ActiveVoiceEffect::Silence,
  )
  @debug.assert_eq(old_outcome.detached_note_count, 1)
  @debug.assert_eq(sched.active_note_count(), 1)
  for _ in 0..<760 {
    assert_true(sched.render(output=output.mut_view()) is Completed)
  }
  let new_outcome = song_effect(
    sched,
    @scheduler.SongVoiceScope::layer(section_id, lead_id),
    @scheduler.ActiveVoiceEffect::Silence,
  )
  @debug.assert_eq(new_outcome.detached_note_count, 1)
  // The unchanged pad layer remains tracked after both lead generations stop.
  @debug.assert_eq(sched.active_note_count(), 1)
}

///|
/// The positive whole time scale `n`.
fn scale(n : Int32) -> @pattern.TimeScale {
  try! TimeScale(@time.Rational::from_int(n))
}

///|
/// Apply `effect` to the pattern voices `scope` selects, failing when it is
/// refused.
fn pattern_effect(
  sched : @scheduler.OfflineRenderer,
  scope : @scheduler.PatternVoiceScope,
  effect : @scheduler.ActiveVoiceEffect,
) -> @scheduler.ActiveVoiceEffectOutcome raise {
  let outcome = @scheduler.ActiveVoiceEffectOutcome()
  let status = sched.apply_pattern_voice_effect(scope, effect, outcome)
  if !(status is Applied) {
    fail("pattern effect refused: \{status}")
  }
  outcome
}

///|
/// Apply `effect` to the song voices `scope` selects, failing when it is
/// refused.
fn song_effect(
  sched : @scheduler.OfflineRenderer,
  scope : @scheduler.SongVoiceScope,
  effect : @scheduler.ActiveVoiceEffect,
) -> @scheduler.ActiveVoiceEffectOutcome raise {
  let outcome = @scheduler.ActiveVoiceEffectOutcome()
  let status = sched.apply_song_voice_effect(scope, effect, outcome)
  if !(status is Applied) {
    fail("song effect refused: \{status}")
  }
  outcome
}

///|
test "OfflineRenderer::process_with_sends renders room and delay sends" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=16,
  )
  let template : @moondsp.Patch[@control.Control] = @moondsp.Patch::build(p => {
    p.constant(0.5)
  })
  let pools = @scheduler.VoicePools::VoicePools()
  let pool_id = pools.add(
    @moondsp.VoicePool(
      template,
      ctx,
      max_voices=4,
      gate_key=Gate,
      mix=@moondsp.VoiceMixKeys(
        gain=Gain,
        pan=Pan,
        reverb_send=ReverbSend,
        delay_send=DelaySend,
      ),
    ),
  )
  let sched = @scheduler.OfflineRenderer(
    tempo=@transport.Tempo(120.0),
    ctx~,
    pools~,
    route=_ => pool_id,
  )
  let snapshot = @pattern.PatternDoc::pure(
    id=pid("delay-sends"),
    value=played(
      @pattern.ControlMap::single(Note, 60.0)
      .set(ReverbSend, 0.25)
      .set(DelaySend, 0.5),
    ),
  ).lower()
  sched.queue(snapshot)
  let output = ctx.make_stereo_buffer()
  let left = output.left()
  let reverb_send = ctx.make_stereo_buffer()
  let send_left = reverb_send.left()
  let delay_send = ctx.make_stereo_buffer()
  let delay_left = delay_send.left()
  assert_true(
    sched.render(
      output=output.mut_view(),
      reverb_send=reverb_send.mut_view(),
      delay_send=delay_send.mut_view(),
    )
    is Completed,
  )
  assert_true(left.any(s => s != 0.0))
  for i in 0..<16 {
    let l = left.get(i).to_double()
    assert_true((send_left.get(i).to_double() - l * 0.25).abs() < 1.0e-5)
    assert_true((delay_left.get(i).to_double() - l * 0.5).abs() < 1.0e-5)
  }
}

///|
test "OfflineRenderer::process writes delay_send when reverb_send is omitted" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=16,
  )
  let template : @moondsp.Patch[@control.Control] = @moondsp.Patch::build(p => {
    p.constant(0.5)
  })
  let pool = @moondsp.VoicePool(
    template,
    ctx,
    max_voices=4,
    gate_key=Gate,
    mix=@moondsp.VoiceMixKeys(gain=Gain, pan=Pan, delay_send=DelaySend),
  )
  let pools = @scheduler.VoicePools()
  let pool_id = pools.add(pool)
  let sched = @scheduler.OfflineRenderer(
    tempo=@transport.Tempo(120.0),
    ctx~,
    pools~,
    route=_ => pool_id,
  )
  let snapshot = @pattern.PatternDoc::pure(
    id=pid("delay-only-send"),
    value=played(@pattern.ControlMap::single(Note, 60.0).set(DelaySend, 0.5)),
  ).lower()
  sched.queue(snapshot)
  let output = ctx.make_stereo_buffer()
  let delay_send = ctx.make_stereo_buffer()
  assert_true(
    sched.render(output=output.mut_view(), delay_send=delay_send.mut_view())
    is Completed,
  )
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
