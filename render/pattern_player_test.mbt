///|
test "Player::compile(@score.Pattern) matches @render.music bit-for-bit across combinators" {
  let bass = @palette.Catalog::standard().find("bass").unwrap()
  let pluck = @palette.Catalog::standard().find("pluck").unwrap()
  let sample = @palette.Catalog::standard().samples()[0].sound
  let melody = @score.sequence([
      @score.play(pluck, pitch=60.0),
      @score.rest(),
      @score.play(pluck, pitch=64.0),
      @score.play(pluck, pitch=67.0),
    ])
    .reverse()
    .gain(0.8)
    .gain(0.5)
    .pan(-0.35)
    .room(0.2)
    .delay(0.15)
  let low = @score.sequence([@score.play(bass, pitch=36.0), @score.rest()])
    .slow(2)
    .duck(0.25)
  let drums = @score.sequence([
    @score.sound("bd"),
    @score.sound("hh"),
    @score.play(sample),
    @score.play(sample, pitch=sample.root.midi + 5.0),
  ]).fast(2)
  let phrase = melody + low + drums

  let p = @render.player(sample_rate=48000, block_size=128)
  p.compile(@song.from_pattern(phrase)).start()
  let from_player = @render.capture(p, Frames(4096L))
  let from_offline = @render.audio(
    @song.from_pattern(phrase),
    sample_rate=48000,
    length=Frames(4096L),
  )
  assert_eq(from_player.frames(), from_offline.frames())
  assert_eq(from_player.samples, from_offline.samples)
}

///|
test "Player::compile(@timeline.Timeline) and RepeatingSong match @render.music across sections" {
  let groove = @timeline.section(
    "groove",
    @score.sequence([@score.note(60.0), @score.note(67.0)]) +
    @score.sequence([@score.sound("bd"), @score.sound("sd")]),
    cycles=1,
  )
  let fill = @timeline.section(
    "fill",
    @score.sequence([@score.sound("sd"), @score.sound("cp")]),
    cycles=1,
  )
  let song = @timeline.arrange([groove, fill], bpm=144.0)

  // Finite song across both sections (160,000 frames at 144 BPM = 2 full cycles)
  let p_song = @render.player(sample_rate=48000, block_size=128)
  p_song.compile(@song.from_timeline(song)).start()
  let cap_song = @render.capture(p_song, Cycles(2))
  let ref_song = @render.audio(
    @song.from_timeline(song),
    sample_rate=48000,
    length=Cycles(2),
  )
  assert_eq(cap_song.samples, ref_song.samples)

  // Repeating song across wrap-around into cycle 3
  let p_rep = @render.player(sample_rate=48000, block_size=128)
  p_rep.compile(@song.from_timeline(song.repeat().0, repeat=true)).start()
  let cap_rep = @render.capture(p_rep, Cycles(3))
  let ref_rep = @render.audio(
    @song.from_timeline(song.repeat().0, repeat=true),
    sample_rate=48000,
    length=Cycles(3),
  )
  assert_eq(cap_rep.samples, ref_rep.samples)
}

///|
test "same-named distinct sections preserve their own audio in Player::compile" {
  let song = @timeline.arrange(
    [
      @timeline.section("A", @score.rest()),
      @timeline.section("A", @score.note(72.0)),
    ],
    bpm=144.0,
  )
  let p = @render.player(sample_rate=48000, block_size=128)
  p.compile(@song.from_timeline(song)).start()
  let cap = @render.capture(p, Cycles(2))
  let offline = @render.audio(
    @song.from_timeline(song),
    sample_rate=48000,
    length=Cycles(2),
  )
  assert_eq(cap.samples, offline.samples)
  // Section 2 begins at frame 80,000 (1 cycle at 144 BPM, 48 kHz) and must be audible
  assert_true(energy(cap.samples, 80000, 84096) > 0.1)
}

///|
test "single-element sequence audio matches @render.music across cycles" {
  let phrase = @score.sequence([@score.note(60.0).slow(2)])
  let p = @render.player(sample_rate=48000, block_size=128)
  p.compile(@song.from_pattern(phrase)).start()
  let cap = @render.capture(p, Cycles(2))
  let offline = @render.audio(
    @song.from_pattern(phrase),
    sample_rate=48000,
    length=Cycles(2),
  )
  assert_eq(cap.samples, offline.samples)
}

///|
test "Player::compile(@score.Pattern).replace() changes live audio on next cycle" {
  let low = @score.note(48.0)
  let high = @score.note(72.0)

  let live = @render.player(sample_rate=48000, block_size=128)
  live.compile(@song.from_pattern(low)).start()
  let cycle1 = @render.capture(live, Cycles(1))
  live.compile(@song.from_pattern(high)).replace()
  let cycle2 = @render.capture(live, Cycles(1))

  let unchanged = @render.player(sample_rate=48000, block_size=128)
  unchanged.compile(@song.from_pattern(low)).start()
  let ref_cycle1 = @render.capture(unchanged, Cycles(1))
  let ref_cycle2 = @render.capture(unchanged, Cycles(1))

  // First cycle is identical; after live replace, second cycle diverges
  assert_eq(cycle1.samples, ref_cycle1.samples)
  assert_true(cycle2.samples != ref_cycle2.samples)
  assert_true(energy(cycle2.samples, 0, cycle2.frames()) > 0.01)
}
