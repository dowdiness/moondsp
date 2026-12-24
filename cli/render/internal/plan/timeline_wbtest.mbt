///|
/// The complete runs of the parts that use the layer at `index`.
fn used_runs(spec : RenderSpec, index : Int32) -> Iter[PartRun] {
  let layer = spec.layers[index]
  spec.complete_runs().filter(run => layer.used_in(section=run.part.section))
}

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
  for rate in [24000, 48000] {
    let quarter = rate / 8
    let sample_rate = @transport.SampleRate(rate.to_double())
    let spec = RenderSpec(
      playable,
      tempo,
      sample_rate,
      cycles~,
      ending=LetRing(Cycles(1)),
      layers=true,
    )
    assert_eq(spec.window.frames, 8 * quarter)
    assert_eq(spec.window.onsets_until, 4 * quarter)
    assert_eq(spec.first_pass.map(run => (run.window.start, run.window.end)), [
      (0, quarter),
      (quarter, 3 * quarter),
    ])
    let quiet = used_runs(spec, 0)
      .map(run => {
        (run.part.name, run.repetition, run.window.start, run.window.end)
      })
      .collect()
    let loud = used_runs(spec, 1)
      .map(run => (run.part.name, run.repetition))
      .collect()
    assert_eq(quiet, [
      ("head", 1L, 0, quarter),
      ("head", 2L, 3 * quarter, 4 * quarter),
    ])
    assert_eq(loud, [("tail", 1L)])
    let continued = RenderSpec(
      playable,
      tempo,
      sample_rate,
      cycles~,
      ending=KeepPlaying(Cycles(1)),
      layers=true,
    )
    assert_eq(continued.window.frames, spec.window.frames)
    let checks = used_runs(continued, 0)
    assert_eq(checks.map(run => run.repetition).collect(), [1L, 2L, 3L])
  }
}

///|
test "the render plan distinguishes an invalid ending from an oversized recording" {
  let block = @pattern.QueryWindow::from_span(@time.Rational(1L, 16L)).unwrap()
  let info = @mini.Draft("silence()").check_playback_within(block).unwrap()
  let tempo = @transport.Tempo(120)
  let rate = @transport.SampleRate(48000)
  let cycles = @limits.Cycles(1)
  try
    RenderSpec(
      info,
      tempo,
      rate,
      cycles=Cycles(2147483647),
      ending=Cut,
      layers=false,
    )
  catch {
    PastTransport(value) =>
      assert_eq(value, @time.Rational::from_int(2147483647))
    e => raise e
  } noraise {
    _ => fail("duration exceeds the transport horizon")
  }
  try
    RenderSpec(
      info,
      tempo,
      rate,
      cycles=Cycles(11185),
      ending=Cut,
      layers=false,
    )
  catch {
    TooLong => ()
    e => raise e
  } noraise {
    _ => fail("reachable duration exceeds one stereo array")
  }
  try
    RenderSpec(
      info,
      tempo,
      rate,
      cycles~,
      ending=LetRing(Frames(-1)),
      layers=false,
    )
  catch {
    InvalidEnding(LetRing(Frames(-1))) => ()
    e => raise e
  } noraise {
    _ => fail("negative extension")
  }
  let last = @offline.MAX_FRAMES - 96000L
  let spec = RenderSpec(
    info,
    tempo,
    rate,
    cycles~,
    ending=LetRing(Frames(last)),
    layers=false,
  )
  assert_eq(spec.window.frames.to_int64(), @offline.MAX_FRAMES)
  try
    RenderSpec(
      info,
      tempo,
      rate,
      cycles~,
      ending=KeepPlaying(Frames(last + 1L)),
      layers=false,
    )
  catch {
    TooLong => ()
    e => raise e
  } noraise {
    _ => fail("total output exceeds the stereo array bound")
  }
}

///|
test "a part with no first-pass frames can have complete later runs" {
  let source =
    #|let quiet = s("~");
    #|song(bpm(480),
    #|  section("pad", 24003/96000, s("hh")),
    #|  section("quiet", 1/96000, quiet),
    #|  part("pad", "pad", 0), part("short", "quiet", 1/96000)
    #|).repeat()
  let window = @pattern.QueryWindow::from_span(@time.Rational(1L, 16L)).unwrap()
  let playable = @mini.Draft(source).check_playback_within(window).unwrap()
  let spec = RenderSpec(
    playable,
    @transport.Tempo(480.0),
    @transport.SampleRate(48000.0),
    cycles=@limits.Cycles(2),
    ending=Cut,
    layers=true,
  )
  assert_eq(spec.first_pass.map(run => run.part.name), ["pad"])
  let runs = used_runs(spec, 0)
    .take(2)
    .map(complete => {
      let { part, repetition, window, .. } = complete
      (part.id.value(), repetition, window.start, window.end)
    })
    .collect()
  assert_eq(runs, [("short", 2L, 6001, 6002), ("short", 6L, 30004, 30005)])
  // Sounds outside every `let` are judged like any layer.
  assert_eq(
    used_runs(spec, 1)
    .take(2)
    .map(run => (run.part.name, run.repetition))
    .collect(),
    [("pad", 1L), ("pad", 2L)],
  )
}
