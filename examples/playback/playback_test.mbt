///|
test "pattern song plays via Player cue and renders to WAV without mini" {
  let song = @playback.build_pattern_song()
  let peak = @playback.play_cue(song, blocks=16)
  assert_true(peak > 0.01)
  let wav = @playback.render_wav(song)
  assert_true(wav.length() > 44)
  // RIFF header
  assert_eq(wav[0], b'R')
  assert_eq(wav[1], b'I')
  assert_eq(wav[2], b'F')
  assert_eq(wav[3], b'F')
}

///|
test "timeline song plays via Player cue, replaces cleanly, and renders to WAV" {
  let song = @playback.build_timeline_song()
  let peak = @playback.play_cue(song, blocks=16)
  assert_true(peak > 0.01)
  let wav = @playback.render_wav(song)
  assert_true(wav.length() > 44)
  // Verify hot-swapping between two songs of the same layout on one Player
  let player = @render.player()
  player.compile(song).start()
  assert_eq(player.process(), None)
  player.compile(@playback.build_timeline_song()).replace()
  assert_eq(player.process(), None)
  assert_true(player.state() is Playing)
}

///|
test "invalid mix configs fail with typed SongProblem before playback" {
  assert_true(
    (Ok(@song.DelayConfig(feedback=2.0)) catch { e => Err(e) })
    is Err(@song.SongProblem::Invalid(None, _)),
  )
  assert_true(
    (Ok(@song.DelayConfig(left_beats=0.0)) catch { e => Err(e) })
    is Err(@song.SongProblem::Invalid(None, _)),
  )
  assert_true(
    (Ok(@song.MasterConfig(drive=2.0)) catch { e => Err(e) })
    is Err(@song.SongProblem::Invalid(None, _)),
  )
}
