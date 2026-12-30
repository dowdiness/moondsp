///|
fn piano(pitch : Double) -> @score.Pattern raise {
  @score.sound("piano_c4", pitch~)
}

///|
fn compose() -> @timeline.Timeline[@score.Pattern] raise {
  let rest = @score.rest()
  let phrase = @score.sequence([
      piano(62) + piano(69),
      rest,
      piano(72),
      piano(76),
      piano(77),
      rest,
      piano(76),
      piano(72),
    ])
    .room(0.26)
    .pan(-0.24)
  let answer = @score.sequence([
      piano(58) + piano(65),
      piano(69),
      piano(72),
      rest,
      piano(74),
      rest,
      piano(69),
      piano(65),
    ])
    .room(0.26)
    .pan(-0.24)
  let echo = @score.sequence([
      rest,
      @score.sound("kalimba_g5", pitch=81),
      rest,
      @score.sound("kalimba_g5", pitch=84),
    ])
    .pan(0.48)
    .delay(0.24)
    .gain(0.46)
  let pulse = @score.sequence([
      @score.sound("bd"),
      @score.sound("sd").gain(0.42),
      @score.sequence([rest, @score.sound("bd")]),
      @score.sound("sd").gain(0.50),
    ]) +
    @score.sound("hh").fast(8).pan(0.20).gain(0.17)
  let verse = @timeline.section("呼びかけ", phrase + pulse)
  let reply = @timeline.section("応答", answer + pulse + echo)
  let reprise = @timeline.section("重なり", phrase + pulse + echo.reverse())
  let closing = @timeline.section(
    "余韻",
    @score.sequence([
      piano(60) + piano(67),
      piano(69),
      piano(62) + piano(65) + piano(69) + piano(76),
      rest,
    ]).room(0.42),
  )
  @timeline.arrange([verse, reply, reprise, closing], bpm=96)
}

///|
async fn main {
  let output = @env.args().get(1).unwrap_or("phrase.wav")
  let song = compose()
  let audio = @render.audio(@song.from_timeline(song))
  @fs.write_binary(output, audio.wav())
  println(
    "Wrote \{audio.frames()} stereo frames at \{audio.sample_rate} Hz to \{output}",
  )
}
