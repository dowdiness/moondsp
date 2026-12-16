///|
async test "Kalimba Garden's rewind is audible in the first Euclidean step" {
  let source = @fs.read_text("examples/kalimba-garden.mini")
  let player = player_with(sample_store(@bank.files()))
  let accepted = match @check.check(source, player) {
    Accepted(accepted) => accepted
    Refused(refusal) => fail(refusal.message())
  }
  let playable = accepted.playable
  guard playable.material() is Song(song, _) else {
    fail("expected Kalimba Garden to be a song")
  }
  guard playable.solos().iter().find_first(solo => solo.name == Some("rewind"))
    is Some(rewind) else {
    fail("expected the rewind solo in Kalimba Garden")
  }
  guard playable
    .outline()
    .iter()
    .find_first(part => rewind.used_in(section=part.section))
    is Some(part) &&
    song
    .occurrences()
    .iter()
    .find_first(occurrence => occurrence.id().value() == part.id.value())
    is Some(occurrence) else {
    fail("expected a part that plays rewind in Kalimba Garden")
  }
  // Move the part to the origin and exclude everything except rewind.
  let at_start = occurrence
    .checked_shift(@time.Rational(0, 1) - occurrence.start())
    .unwrap()
  let solo = at_start
    .alone()
    .map(content => content.select_origins(rewind.selection))
  let score = @player.Content::song(solo, tempo=accepted.cue.score().tempo())
  // At this tempo, measure only [0, 1/8 cycle), before any later step.
  let cue = player.cue(score)
  let step_end = player.sample_at(cue.score(), @time.Rational(1, 8)).unwrap()
  let pcm = @offline.render(cue, @offline.Frames(step_end))
  let mut energy = 0.0
  for sample in pcm {
    let amplitude = sample.to_double()
    energy += amplitude * amplitude
  }
  let rms = (energy / pcm.length().to_double()).sqrt()
  guard rms > 0.001 else {
    fail(
      "rewind's first step is too quiet: RMS \{rms} FS (expected above -60 dBFS)",
    )
  }
}
