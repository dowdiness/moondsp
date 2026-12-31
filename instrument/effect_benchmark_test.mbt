///|
/// A block of a score with sounds after its phrases, beside the same without them.
test "bench/sounds after a phrase" (b : @bench.T) {
  let phrase = "note(\"c4 e4 g4 b4\").s(\"drop\")"
  let eight = Array::make(8, "\{phrase}.echo(0.3)").join(", ")
  let silent = Array::make(8, "note(\"~\").echo(0.3)").join(", ")
  for
    each in [
      ("notes", phrase),
      ("notes, one echo", "\{phrase}.echo(0.3)"),
      ("notes, an echo of a filter and a square", "\{phrase}.bend().echo(0.3)"),
      (
        "notes, an echo whose time moves",
        "\{phrase}.echo(sine.range(0.29, 0.3))",
      ),
      ("notes in a room, one echo", "\{phrase}.room(0.5).echo(0.3)"),
      ("notes in a delay, one echo", "\{phrase}.delay(0.5).echo(0.3)"),
      ("eight times the notes", "stack(\{Array::make(8, phrase).join(", ")})"),
      ("eight times the notes, each with an echo", "stack(\{eight})"),
      (
        "eight times the notes, each in a room, with an echo",
        "stack(\{Array::make(8, "\{phrase}.room(0.5).echo(0.3)").join(", ")})",
      ),
      ("notes, a square", "\{phrase}.bend()"),
      ("notes, a shape", "\{phrase}.struck()"),
      ("nothing", "s(\"~\")"),
      ("nothing, eight echoes asleep", "stack(\{silent})"),
    ] {
    let (name, score) = each
    let { score, sounds, .. } = @instrument.read(
      "\{sounds_of_the_tests}\n\{sounds_with_shapes}\{score}",
      @presets.standard(),
    )
    let player = @render.player(sample_rate=48000, block_size=128, sounds~)
    player
    .compile(
      @mini.PlaybackInput::text(score, catalog=sounds.catalog()).to_song(),
    )
    .start()
    for _ in 0..<750 {
      ignore(player.process())
    }
    b.bench(name~, fn() { ignore(player.process()) })
  }
}
