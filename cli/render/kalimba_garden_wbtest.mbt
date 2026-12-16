///|
async test "Kalimba Garden's rewind is audible in the first Euclidean step" {
  let source = @fs.read_text("examples/kalimba-garden.mini")
  let player = player_with(sample_store(@bank.files()))
  let accepted = match @check.check(source, player) {
    Accepted(accepted) => accepted
    Refused(refusal) => fail(refusal.message())
  }
  let info = accepted.cue.score().info
  guard info.layout() is Song(_, ..) else {
    fail("expected Kalimba Garden to be a song")
  }
  guard info.solos().iter().find_first(solo => solo.name() == Some("rewind"))
    is Some(rewind) else {
    fail("expected the rewind solo in Kalimba Garden")
  }
  guard info
    .outline()
    .iter()
    .find_first(part => rewind.used_in(section=part.section))
    is Some(part) else {
    fail("expected a part that plays rewind in Kalimba Garden")
  }
  let cue = accepted.cue.solo(rewind, part=(part.id, 1L)).unwrap()
  let start = player.sample_at(cue.score(), part.span.begin).unwrap()
  let end = player
    .sample_at(cue.score(), part.span.begin + @time.Rational(1, 8))
    .unwrap()
  let (performance, skipped) = cue.start_skipping_leading_silence(
    max_skip_frames=start.to_int().reinterpret_as_uint(),
  )
  let mut energy = 0.0
  for block = skipped; block < end; block = block + BLOCK.to_int64() {
    assert_eq(performance.process(), None)
    for i in 0..<BLOCK {
      let frame = block + i.to_int64()
      guard frame >= start && frame < end else { continue }
      let left = performance.output().left()[i].to_double()
      let right = performance.output().right()[i].to_double()
      energy += left * left + right * right
    }
  }
  let rms = (energy / (2.0 * (end - start).to_double())).sqrt()
  guard rms > 0.001 else {
    fail(
      "rewind's first step is too quiet: RMS \{rms} FS (expected above -60 dBFS)",
    )
  }
}
