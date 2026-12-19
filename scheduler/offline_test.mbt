///|
fn offline_test_pool(
  ctx : @moondsp.DspContext,
  max_voices~ : Int32 = 4,
) -> @moondsp.VoicePool[@control.Control] {
  let patch : @moondsp.Patch[@control.Control] = try! @moondsp.Patch::build(b => {
    let freq = b.param(Note, default=440.0, unit=MidiToHz)
    let osc = b.oscillator(freq, waveform=Saw)
    let env = b.adsr(
      gate=b.gate(Gate),
      attack=b.bind(Attack, default=0.005),
      decay=b.bind(Decay, default=0.05),
      sustain=b.bind(Sustain, default=0.5),
      release=b.bind(Release, default=0.05),
    )
    osc.shaped_by(env, level=1.0)
  })
  try! @moondsp.VoicePool(patch, ctx, max_voices~, gate_key=Gate)
}

///|
fn offline_test_renderer(
  bpm~ : Double = 120.0,
) -> (@moondsp.DspContext, @scheduler.OfflineRenderer) {
  let ctx = try! @moondsp.DspContext(
    sample_rate=try! @moondsp.SampleRate(48000),
    block_size=128,
  )
  let pools = @scheduler.VoicePools()
  let id = pools.add(offline_test_pool(ctx))
  let renderer = try! @scheduler.OfflineRenderer(
    tempo=try! @transport.Tempo(bpm),
    ctx~,
    pools~,
    route=_ => id,
  )
  (ctx, renderer)
}

///|
fn note_with_controls(
  controls : Array[(@control.Control, Double)],
) -> @score.Pattern {
  let mut map = @pattern.ControlMap::empty()
  for pair in controls {
    map = map.set(pair.0, pair.1)
  }
  let event : @score.ScoreEvent = {
    sound: @sound.Sound::Note(@sound.Instrument::default(), pitch=60.0),
    controls: map,
  }
  @score.Pattern::from_snapshot(@pattern.PatternSnapshot::atom(event))
}

///|
test "PlaybackSnapshot metadata and queries for patterns and songs" {
  let pat = @score.note(60)
  let pat_snap = @scheduler.PlaybackSnapshot(pat)
  assert_eq(pat_snap.bpm(), None)
  assert_false(pat_snap.is_song())
  assert_eq(pat_snap.song_duration(), None)
  assert_eq(pat_snap.finite_end(), None)
  let events = pat_snap.query(
    @pattern.TimeSpan(@time.Rational::from_int(0), @time.Rational::from_int(1)),
  )
  assert_eq(events.length(), 1)

  let verse = @song.section("verse", @score.note(60))
  let tune = @song.arrange([verse], bpm=90)
  let song_snap = @scheduler.PlaybackSnapshot(tune)
  assert_eq(song_snap.bpm(), Some(90.0))
  assert_true(song_snap.is_song())
  assert_eq(song_snap.song_duration(), Some(@time.Rational::from_int(1)))
  assert_eq(song_snap.finite_end(), Some(@time.Rational::from_int(1)))

  let rep_snap = @scheduler.PlaybackSnapshot(tune.repeat())
  assert_eq(rep_snap.song_duration(), Some(@time.Rational::from_int(1)))
  assert_eq(rep_snap.finite_end(), None)
}

///|
test "OfflineRenderer gate ratio skip, reject, and hold" {
  let (ctx, renderer) = offline_test_renderer()
  let block = ctx.make_stereo_buffer()

  // gate(0) without hold skips silently without rejecting
  renderer.play(note_with_controls([(GateRatio, 0.0)]))
  assert_true(renderer.render(output=block.mut_view()) is Completed)
  assert_eq(renderer.active_note_count(), 0)
  assert_eq(renderer.rejected_note_count(), 0)

  // invalid gate ratio (> 1.0) rejects
  renderer.play(note_with_controls([(GateRatio, 1.5)]))
  assert_true(renderer.render(output=block.mut_view()) is Completed)
  assert_eq(renderer.active_note_count(), 0)
  assert_eq(renderer.rejected_note_count(), 1)

  // gate(0) with hold still plays for attack + hold duration
  renderer.play(note_with_controls([(GateRatio, 0.0), (Hold, 0.05)]))
  assert_true(renderer.render(output=block.mut_view()) is Completed)
  assert_eq(renderer.active_note_count(), 1)
  assert_true(block.view().left().any(v => v != 0.0))
}

///|
test "OfflineRenderer tempo retiming and reset" {
  let (ctx, renderer) = offline_test_renderer(bpm=120.0)
  let block = ctx.make_stereo_buffer()
  renderer.play(@score.note(60))
  assert_true(renderer.render(output=block.mut_view()) is Completed)
  assert_eq(renderer.sample_counter(), 128L)
  assert_eq(renderer.active_note_count(), 1)

  renderer.set_tempo(@transport.Tempo(60.0))
  assert_eq(renderer.bpm(), 60.0)
  assert_true(renderer.render(output=block.mut_view()) is Completed)
  assert_eq(renderer.sample_counter(), 256L)

  renderer.reset_transport()
  assert_eq(renderer.sample_counter(), 0L)
  assert_eq(renderer.active_note_count(), 0)
  assert_eq(renderer.rejected_note_count(), 0)
}
