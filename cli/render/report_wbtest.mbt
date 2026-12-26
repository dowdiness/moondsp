///|
fn row(rendering : Rendering, name : String) -> Array[String] {
  rendering
  .to_lines()
  .iter()
  .map(line => line.split(" ").filter(cell => cell != "").collect())
  .map(cells => cells.map(StringView::to_owned))
  .find_first(cells => cells is [_, second, ..] && second == name)
  .unwrap_or([])
}

///|
test "averages leave out the ring, and the peak covers it" {
  // The pad swells after the score has stopped.
  let ring = rendered(
    "bpm(480); note(\"C4\").s(\"pad\").attack(1.5).hold(3).gain(0.5)",
  )
  let cut = rendered(
    "bpm(480); note(\"C4\").s(\"pad\").attack(1.5).hold(3).gain(0.5)",
    cycles=1,
  )
  assert_eq(ring.stats, cut.stats)
  assert_true(ring.whole.peak > ring.stats.level.peak * 1.5)
  assert_eq(ring.whole.frames * 2, ring.samples.length())
  // The ring is the loudest, so it is what the WAV is scaled by.
  let wav = @wav.decode(ring.encode_wav(target_peak=PeakTarget(0.0)).bytes)
  let loudest = wav
    .samples()
    .iter()
    .map(x => x.abs())
    .fold(init=0.0, Double::max)
  assert_true((loudest - 1.0).abs() < 1.0e-6)
  assert_eq(
    ring.whole.peak,
    ring.samples
    .iter()
    .map(x => x.to_double().abs())
    .fold(init=0.0, Double::max),
  )
}

///|
test "a layer is averaged over the parts that use it, counting an overlap once" {
  let r = rendered(
    (
      #|let hat = s("hh*4").gain(0.3);
      #|let kick = s("bd");
      #|song(bpm(240),
      #|  section("a", 1, hat), section("b", 2, kick),
      #|  part("one", "a", 0), part("two", "a", 0), part("three", "a", 1/2),
      #|  part("rest", "b", 2))
    ),
    layers=true,
  )
  let hat = r.layers[0].level.unwrap()
  // From 0 to 3/2 cycles, of one second each.
  assert_eq(hat.frames, RATE * 3 / 2)
  assert_eq(hat.onsets, 12)
  assert_eq(r.layers[0].sections.map(level => level is Some(_)), [
    true, true, true, false,
  ])
  let kick = r.layers[1].level.unwrap()
  assert_eq((kick.frames, kick.onsets), (RATE * 2, 2))
}

///|
test "each branch of a pattern is a layer, shown by its line and code" {
  let r = rendered(
    (
      #|bpm(240);
      #|let bass = note("C2").s("bass").gain(0.2);
      #|
      #|$: s("bd*4").gain(0.95)
      #|$: stack(bass, s("hh*2")
      #|     .gain(0.5))
      #|bass
    ),
    layers=true,
  )
  assert_eq(r.layers.map(layer => layer.level.unwrap().onsets), [2, 4, 3, 1])
  assert_eq(row(r, "bass")[0], "2")
  assert_eq(row(r, "s(\"bd*4\").gain(0.95)")[0], "4")
  let lines = r.to_lines()
  assert_true(
    lines
    .iter()
    .any(line => line.contains("   5  stack(bass, s(\"hh*2\") .gain…  ")),
    msg=lines.join("\n"),
  )
  // The lines and the `let`s cover every note, so nothing is left over.
  assert_false(lines.iter().any(line => line.contains("(rest)")))
}

///|
test "a line that is the only use of a let is that let" {
  let names = (source : String) => {
    rendered(
      "bpm(480); let kick = s(\"bd\"); let hat = s(\"hh\");\n\{source}",
      layers=true,
    ).layers.map(layer => layer.name)
  }
  assert_eq(names("$: kick\n$: (hat)"), ["kick", "hat"])
  assert_eq(names("$: kick\n$: kick"), ["kick", "kick", "kick"])
  assert_eq(names("$: kick\n$: hat + kick"), [
    "kick", "hat", "kick", "hat + kick",
  ])
}

///|
test "the report gives cycles, and names a score's faults only when it has them" {
  let faulty = rendered(
    (
      #|song(bpm(240),
      #|  section("late", 1, s("~ bd")), section("loud", 3/2, s("bd*2").gain(40)),
      #|  part("x", "late"), part("y", "loud"))
    ),
  ).to_lines()
  let text = faulty.join("\n")
  assert_true(text.contains("\nx  late       0..1 "), msg=text)
  assert_true(text.contains("\ny  loud     1..5/2 "), msg=text)
  assert_true(text.contains(" samples, during y.\n"), msg=text)
  assert_true(
    text.contains("\nParts that start with silence: x (0.5 s).\n"),
    msg=text,
  )
  let clean = rendered("bpm(480); s(\"hh\")").to_lines().join("\n")
  assert_true(clean.contains(" dB and never clips.\n"), msg=clean)
  assert_false(clean.contains("silence"), msg=clean)
  let silent = rendered("bpm(480); silence()").to_lines()
  assert_true(silent.contains("There is no sound."))
}

///|
test "one score gives one report" {
  let source = "bpm(480); let a = s(\"bd\"); let b = s(\"hh*3\"); a + b"
  assert_eq(
    rendered(source, layers=true).to_lines(),
    rendered(source, layers=true).to_lines(),
  )
}

///|
test "a part lists its level only when it differs from another" {
  let r = rendered(
    (
      #|let hat = s("hh*4").gain(0.3).room(0.25);
      #|let kick = s("bd");
      #|song(bpm(240),
      #|  section("a", 1, hat), section("b", 1, hat.gain(0.1) + kick),
      #|  part("p", "a"), part("q", "a"), part("r", "b"))
    ),
    layers=true,
  )
  assert_true(row(r, "kick") is [.., "r"])
  let hat = r.to_lines().iter().find_first(l => l.contains("  hat ")).unwrap()
  assert_true(hat.contains("  0.25      -  p (-"), msg=hat)
  assert_true(hat.contains("), q (-") && hat.contains("), r (-"), msg=hat)
}

///|
test "a report names the figures of a normalized WAV apart from the sound's" {
  let r = rendered("bpm(480); s(\"bd\")")
  let lines = r.to_lines(wav=r.encode_wav(target_peak=PeakTarget(-1.0)))
  let plain = r.to_lines(wav=r.encode_wav())
  assert_eq(plain, r.to_lines())
  assert_eq(lines.filter(line => !plain.contains(line)).length(), 1)
  assert_true(
    lines
    .iter()
    .any(line => {
      line.has_prefix("The WAV is changed by ") &&
      line.contains(" to peak at -1.00 dB.")
    }),
  )
}
