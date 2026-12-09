///|
test "planning derives repeated diagnostics and clipped limits from values alone" {
  let source =
    #|let quiet = s("~");
    #|let loud = s("bd");
    #|song(bpm(480),
    #|  section("a", 1/4, quiet), section("b", 1/2, loud),
    #|  part("head", "a"), part("tail", "b")
    #|).repeat()
  let window = @pattern.QueryWindow::from_span(@time.Rational(1L, 16L)).unwrap()
  let playable = @mini.Draft(source).check_playback_within(window).unwrap()
  let tempo = @transport.Tempo(480.0)
  let cycles = @limits.Cycles(1)
  let tail = @limits.Tail(1.0 / 16.0)
  for rate in [24000, 48000] {
    let quarter = rate / 8
    let tail_frames = quarter.to_int64() / 2L
    let spec = RenderSpec(
      playable,
      tempo,
      @transport.SampleRate(rate.to_double()),
      None,
      cycles~,
      tail~,
      layers=true,
    )
    assert_eq(spec.frames.count(), 4 * quarter + tail_frames.to_int())
    assert_eq(spec.first_pass.map(run => (run.window.start, run.window.end)), [
      (0, quarter),
      (quarter, 3 * quarter),
    ])
    let quiet = spec
      .probes_for(spec.solos[0])
      .map(probe => {
        let run = probe.run
        (run.part.name, run.repetition, run.window.start, run.window.end)
      })
      .collect()
    let loud = spec
      .probes_for(spec.solos[1])
      .map(probe => {
        let run = probe.run
        (run.part.name, run.repetition)
      })
      .collect()
    assert_eq(quiet, [
      ("head", 1L, 0, quarter),
      ("head", 2L, 3 * quarter, 4 * quarter),
    ])
    assert_eq(loud, [("tail", 1L)])
  }
}
