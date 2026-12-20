///|
test "Player::compile(@score.Pattern) matches @render.music bit-for-bit across combinators" {
  let bass = @sound.Catalog::standard().resolve_instrument("bass").unwrap()
  let pluck = @sound.Catalog::standard().resolve_instrument("pluck").unwrap()
  let sample = @sound.Catalog::standard().samples()[0]
  let melody = @score.sequence([
      @score.note(60.0, instrument=pluck),
      @score.rest(),
      @score.note(64.0, instrument=pluck),
      @score.note(67.0, instrument=pluck),
    ])
    .rev()
    .gain(0.8)
    .gain(0.5)
    .pan(-0.35)
    .room(0.2)
    .delay(0.15)
  let low = @score.sequence([@score.note(36.0, instrument=bass), @score.rest()])
    .slow(2)
    .duck(0.25)
  let drums = @score.sequence([
    @score.hit(Bd),
    @score.hit(Hh),
    @score.sample(sample),
    @score.sample(sample, pitch=sample.root_pitch().midi() + 5.0),
  ]).fast(2)
  let phrase = melody + low + drums

  let p = @render.player(sample_rate=48000, block_size=128)
  p.compile(phrase).start()
  let from_player = @render.capture(p, Frames(4096L))
  let from_offline = @render.music(
    phrase,
    sample_rate=48000,
    length=Frames(4096L),
  )
  assert_eq(from_player.frames(), from_offline.frames())
  assert_eq(from_player.samples(), from_offline.samples())
}

///|
test "Player::compile(@song.Song) and RepeatingSong match @render.music bit-for-bit" {
  let groove = @song.section(
    "groove",
    @score.sequence([@score.note(60.0), @score.note(67.0)]) +
    @score.sequence([@score.hit(Bd), @score.hit(Sd)]),
    cycles=1,
  )
  let fill = @song.section(
    "fill",
    @score.sequence([@score.hit(Sd), @score.hit(Cp)]),
    cycles=1,
  )
  let song = @song.arrange([groove, fill], bpm=144.0)

  // Finite song
  let p_song = @render.player(sample_rate=48000, block_size=128)
  p_song.compile(song).start()
  let cap_song = @render.capture(p_song, Frames(4096L))
  let ref_song = @render.music(song, sample_rate=48000, length=Frames(4096L))
  assert_eq(cap_song.samples(), ref_song.samples())

  // Repeating song
  let p_rep = @render.player(sample_rate=48000, block_size=128)
  p_rep.compile(song.repeat()).start()
  let cap_rep = @render.capture(p_rep, Frames(4096L))
  let ref_rep = @render.music(
    song.repeat(),
    sample_rate=48000,
    length=Frames(4096L),
  )
  assert_eq(cap_rep.samples(), ref_rep.samples())
}

///|
test "Player::compile(@score.Pattern).replace() changes live audio on next cycle" {
  let low = @score.note(48.0)
  let high = @score.note(72.0)

  let live = @render.player(sample_rate=48000, block_size=128)
  live.compile(low).start()
  let cycle1 = @render.capture(live, Cycles(1))
  live.compile(high).replace()
  let cycle2 = @render.capture(live, Cycles(1))

  let unchanged = @render.player(sample_rate=48000, block_size=128)
  unchanged.compile(low).start()
  let ref_cycle1 = @render.capture(unchanged, Cycles(1))
  let ref_cycle2 = @render.capture(unchanged, Cycles(1))

  // First cycle is identical; after live replace, second cycle diverges
  assert_eq(cycle1.samples(), ref_cycle1.samples())
  assert_true(cycle2.samples() != ref_cycle2.samples())
  assert_true(energy(cycle2.samples(), 0, cycle2.frames()) > 0.01)
}
