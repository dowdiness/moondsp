///|
/// Reading a text with sounds that nothing uses, and then getting its score ready to play.
test "bench/sounds that nothing uses" (b : @bench.T) {
  let kinds = [
    (
      "for a note",
      i => {
        "sound u\{i}(pitch, open = 900) { output 0.4 * saw(pitch).lpf(open) * decay(0.4); }\n"
      },
    ),
    (
      "for a sound",
      i => "sound u\{i}(signal, x) { output 0.5 * signal.lpf(x) * decay(1); }\n",
    ),
  ]
  let score = "stack(s(\"bd*4\"), note(\"c4 e4 g4\"))"
  let bank = @presets.standard()
  for kind in kinds {
    let (use_, sound) = kind
    for count in [0, 1, 32] {
      let text = Array::makei(count, sound).join("") + score
      b.bench(name="read, \{count} \{use_}", fn() {
        b.keep(@instrument.read(text, bank) catch { _ => abort("refused") })
      })
      let { score, sounds, .. } = @instrument.read(text, bank)
      b.bench(name="player, \{count} \{use_}", fn() {
        b.keep(
          @render.player(sample_rate=48000, block_size=128, sounds~) catch {
            _ => abort("refused")
          },
        )
      })
      let player = @render.player(sample_rate=48000, block_size=128, sounds~)
      let song = @mini.PlaybackInput::text(score, catalog=sounds.catalog()).to_song()
      b.bench(name="prepare, \{count} \{use_}", fn() {
        b.keep(player.compile(song) catch { _ => abort("refused") })
      })
    }
  }
}
