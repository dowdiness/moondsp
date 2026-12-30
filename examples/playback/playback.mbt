///|
/// Build a single-pattern song programmatically without Mini notation.
pub fn build_pattern_song() -> @song.Song raise {
  let c4 = @pitch.MidiNote::parse("C4").unwrap().number.to_double()
  let e4 = @pitch.MidiNote::parse("E4").unwrap().number.to_double()
  let g4 = @pitch.MidiNote::parse("G4").unwrap().number.to_double()
  let melody = @score.sequence([
    @score.play(@palette.pluck, pitch=c4),
    @score.play(@palette.pluck, pitch=e4),
    @score.play(@palette.pluck, pitch=g4),
    @score.rest(),
  ]).gain(0.6)
  let beat = @score.sequence([@score.sound("bd"), @score.sound("sd")])
  @song.from_pattern(melody + beat, bpm=120.0)
}

///|
/// Build a two-section timeline song programmatically without Mini notation.
pub fn build_timeline_song() -> @song.Song raise {
  let c4 = @pitch.MidiNote::parse("C4").unwrap().number.to_double()
  let g4 = @pitch.MidiNote::parse("G4").unwrap().number.to_double()
  let intro = @timeline.section(
    "intro",
    @score.sequence([@score.play(@palette.pluck, pitch=c4), @score.sound("bd")]),
    cycles=1,
  )
  let lift = @timeline.section(
    "lift",
    @score.sequence([
      @score.play(@palette.pluck, pitch=g4),
      @score.sound("sd"),
    ]),
    cycles=1,
  )
  let arranged = @timeline.arrange([intro, lift], bpm=110.0)
  @song.from_timeline(arranged)
}

///|
/// Compile a song on a Player, start its cue, render `blocks` blocks, and
/// return the peak stereo amplitude.
pub fn play_cue(song : @song.Song, blocks~ : Int32 = 16) -> Double raise {
  let player : @player.Player = @render.player()
  let cue = player.compile(song)
  cue.start()
  let mut peak = 0.0
  for _ in 0..<blocks {
    guard player.process() is None else { fail("unexpected player fault") }
    let out = player.output()
    for i in 0..<out.length() {
      let l = out.left[i].to_double().abs()
      let r = out.right[i].to_double().abs()
      if l > peak {
        peak = l
      }
      if r > peak {
        peak = r
      }
    }
  }
  peak
}

///|
/// Render one cycle of `song` to WAV bytes without Mini notation.
pub fn render_wav(song : @song.Song) -> Bytes raise {
  @render.audio(song, length=Cycles(1)).wav()
}
