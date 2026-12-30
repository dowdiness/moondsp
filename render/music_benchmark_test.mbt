///|
/// One request through the public API, including synthesis setup and PCM.
test "first stereo block" (b : @bench.T) {
  let melody = @score.note(60.0) + @score.sound("bd")
  b.bench(name="MoonBit", () => {
    let audio = try! @render.audio(
      @song.from_pattern(melody),
      length=Frames(128L),
    )
    b.keep(audio.samples[100])
  })
  b.bench(name="Mini", () => {
    let audio = try! @render.audio(
      @mini.compile("note(\"C4\") + s(\"bd\")"),
      length=Frames(128L),
    )
    b.keep(audio.samples[100])
  })
  b.bench(name="Mini piano", () => {
    let audio = try! @render.audio(
      @mini.compile("s(\"piano_c4\")"),
      length=Frames(128L),
    )
    b.keep(audio.samples[100])
  })
}
