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

///|
test "OfflineRenderer preserves simultaneous onset order across block sizes" {
  fn render_chord(read_size : Int32) -> (Array[Float], Array[Float]) raise {
    let ctx = try! @moondsp.DspContext(
      sample_rate=try! @moondsp.SampleRate(48000),
      block_size=128,
    )
    let pools = @scheduler.VoicePools()
    let id = pools.add(offline_test_pool(ctx, max_voices=2))
    let renderer = try! @scheduler.OfflineRenderer(
      tempo=try! @transport.Tempo(120.0),
      ctx~,
      pools~,
      route=_ => id,
    )
    let chord = @score.stack([
      @score.note(48),
      @score.note(55),
      @score.note(60),
      @score.note(64),
      @score.note(67),
      @score.note(72),
    ])
    renderer.play(chord)
    let block = ctx.make_stereo_buffer()
    let left : Array[Float] = []
    let right : Array[Float] = []
    let mut rendered = 0
    while rendered < 128 {
      let n = read_size.min(128 - rendered)
      assert_true(renderer.render(output=block.mut_view(end=n)) is Completed)
      for i in 0..<n {
        left.push(block.left().get(i))
        right.push(block.right().get(i))
      }
      rendered += n
    }
    (left, right)
  }

  let (l128, r128) = render_chord(128)
  let (l64, r64) = render_chord(64)
  assert_eq(l64, l128)
  assert_eq(r64, r128)
}

///|
test "OfflineRenderer voice stealing overwrites active note slot without stale note_off" {
  let ctx = try! @moondsp.DspContext(
    sample_rate=try! @moondsp.SampleRate(48000),
    block_size=128,
  )
  let pool = offline_test_pool(ctx, max_voices=1)
  let pools = @scheduler.VoicePools()
  let id = pools.add(pool)
  let renderer = try! @scheduler.OfflineRenderer(
    tempo=try! @transport.Tempo(120.0),
    ctx~,
    pools~,
    route=_ => id,
  )
  // Two overlapping held notes in a 1-voice pool: note 1 starts at frame 0
  // (release at ~192 frames: 0.002s hold + 0.002s attack), and note 2 starts
  // at frame 64, stealing slot 0 before note 1's release deadline arrives.
  let held = note_with_controls([(Attack, 0.002), (Hold, 0.002)])
  let music = @score.sequence([held, held]).fast(750)
  renderer.play(music)
  let block = ctx.make_stereo_buffer()
  assert_true(renderer.render(output=block.mut_view(end=128)) is Completed)
  assert_eq(renderer.active_note_count(), 1)
  assert_true(pool.last_rejection() is None)
  // Advance past frame 192 (the stolen note's original release deadline).
  assert_true(renderer.render(output=block.mut_view(end=128)) is Completed)
  assert_eq(renderer.active_note_count(), 1)
  assert_true(pool.last_rejection() is None)
}
