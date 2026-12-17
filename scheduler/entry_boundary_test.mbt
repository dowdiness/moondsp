///|
test "a queued entry switch is audible at its rounded sample inside the block" {
  let (sched, _, output) = transport_fixture()
  let left = output.left()
  // One source cycle lasts 128.5 samples. The edit arrives at sample 128.
  let period = @time.Rational(257L, 192000L)
  let note = @pattern.PatternDoc::pure(
    id=@identity.PatternNodeId::from_string("entry:value"),
    value=played(@pattern.ControlMap::empty()),
  )
  let old = note
    .slow(
      id=@identity.PatternNodeId::from_string("entry:slow"),
      factor=try! TimeScale(period),
    )
    .filter_map(id=@identity.PatternNodeId::from_string("entry"), f=_ => None)
    .lower()
  let next = note
    .slow(
      id=@identity.PatternNodeId::from_string("entry"),
      factor=try! TimeScale(period),
    )
    .lower()
  sched.queue(old)
  assert_true(sched.render(output=output.mut_view()) is Completed)
  sched.queue(next)
  assert_true(sched.render(output=output.mut_view()) is Completed)
  assert_eq(left.get(0), 0.0)
  assert_true(left.get(1) > 0.0)
  assert_eq(sched.active_note_count(), 1)
}

///|
fn[O] one_cycle_song(
  pattern : @pattern.PatternSnapshot[@score.ScoreEvent, O],
) -> @song.Song[@pattern.PatternSnapshot[@score.ScoreEvent, O]] raise {
  let section = @song.Section(
    id=@identity.SectionId::from_string("intro"),
    length_cycles=@time.Rational::from_int(1),
    layers=[
      @song.SectionLayer(
        id=@identity.SectionLayerId::from_string("lead"),
        content=pattern,
      ),
    ],
  )
  @song.Song(parts=[
    @song.SongPart(id=@identity.OccurrenceId::from_string("first"), section~),
  ])
}

///|
test "playback preserves audio and reports only tracked onsets" {
  // At 128 Hz and 120 BPM a cycle lasts two blocks. The third block
  // distinguishes a loop from a song that ends after one cycle.
  let (renderer, _, output) = transport_fixture(sample_rate=128.0)
  let atom = @identity.SourceAtomId(@identity.SourceEpoch(1L), 42L)
  let doc = @pattern.PatternDoc::atom(
    id=pid("lead"),
    source_atom=atom,
    value=played(@pattern.ControlMap::empty()),
  )
  let hits = []
  renderer.observe_onsets(
    Some((sample, event) => hits.push((sample, event.origin().atom()))),
  )
  fn render_block() -> Array[Float] raise {
    assert_true(renderer.render(output=output.mut_view()) is Completed)
    Array::makei(128, i => output.left().get(i))
  }
  let reference = []
  fn check(
    sounding_cycles : Int32,
    reported_samples : Array[Int64],
  ) -> Unit raise {
    assert_eq(renderer.sample_counter(), 0L)
    let first = render_block()
    if reference.is_empty() {
      assert_true(first.any(value => value > 0.0))
      reference.append(first)
    }
    assert_eq(first, reference)
    ignore(render_block())
    let next = render_block()
    assert_eq(next.any(value => value > 0.0), sounding_cycles == 2)
    @debug.assert_eq(hits, reported_samples.map(sample => (sample, atom)))
    hits.clear()
  }
  let pattern = doc.lower_tracked()
  let song = one_cycle_song(pattern)
  renderer.play(pattern)
  check(2, [0L, 256L])
  renderer.play(song.repeat())
  check(2, [0L, 256L])
  renderer.play(song)
  check(1, [0L])
  for plain in [doc.lower(), pattern.without_origins()] {
    let untracked = one_cycle_song(plain)
    renderer.play(plain)
    check(2, [])
    renderer.play(untracked.repeat())
    check(2, [])
    renderer.play(untracked)
    check(1, [])
  }
}

///|
test "inspect the same music that will play without moving the clock" {
  let (renderer, _, output) = transport_fixture(sample_rate=128.0)
  let one = @time.Rational::from_int(1)
  let pattern = transport_content("note", @pattern.ControlMap::empty(), one)
  let song = one_cycle_song(pattern)
  renderer.play(pattern)
  assert_true(renderer.render(output=output.mut_view()) is Completed)
  let arc = @pattern.TimeSpan(@time.Rational::from_int(0), one + one)
  let looped = @scheduler.PlaybackSnapshot(pattern)
  let repeat = @scheduler.PlaybackSnapshot(song.repeat())
  let once = @scheduler.PlaybackSnapshot(song)
  assert_false(looped.is_song())
  assert_true(once.is_song() && repeat.is_song())
  assert_eq(looped.query(arc).length(), 2)
  assert_eq(repeat.query(arc).length(), 2)
  assert_eq(repeat.finite_end(), None)
  assert_eq(once.query(arc).length(), 1)
  assert_eq(once.finite_end(), Some(one))
  assert_eq(renderer.sample_counter(), 128L)
  renderer.play(once)
  assert_eq(renderer.sample_counter(), 0L)
  for _ in 0..<2 {
    assert_true(renderer.render(output=output.mut_view()) is Completed)
  }
  assert_true(renderer.song_end() is Reached(256L, end_) && end_ == one)
}

///|
test "playback checks each entry against the period limit" {
  let at_limit = @time.Rational(@pattern.MAX_PERIOD, 1L)
  let accepted = transport_content(
    "at-limit",
    @pattern.ControlMap::empty(),
    at_limit,
  )
  let (renderer, _, _) = transport_fixture()
  renderer.play(accepted)
  let too_long = transport_content(
    "too-long",
    @pattern.ControlMap::empty(),
    @time.Rational(@pattern.MAX_PERIOD + 1L, 1L),
  )
  let snapshot = @scheduler.PlaybackSnapshot(too_long)
  let first_cycle = @pattern.TimeSpan(
    @time.Rational::from_int(0),
    @time.Rational::from_int(1),
  )
  assert_eq(snapshot.query(first_cycle).length(), 1)
  try renderer.play(snapshot) catch {
    InvalidLoopPeriod => ()
    error => raise error
  } noraise {
    _ => fail("an interval query gives no proof the pattern can loop")
  }
}

///|
test "an invalid pattern leaves the current voices, clock and queued song intact" {
  let (renderer, _, output) = transport_fixture(sample_rate=128.0)
  let one = @time.Rational::from_int(1)
  let song = one_cycle_song(
    transport_content("note", @pattern.ControlMap::empty(), one),
  )
  renderer.play(song.repeat())
  assert_true(renderer.render(output=output.mut_view()) is Completed)
  assert_eq(renderer.active_note_count(), 1)
  renderer.queue(song)
  let invalid = transport_content(
    "too-long",
    @pattern.ControlMap::empty(),
    @time.Rational(@pattern.MAX_PERIOD + 1L, 1L),
  )
  let tempo = @transport.Tempo(60.0)
  let play = Ok(renderer.play(invalid, tempo~)) catch { e => Err(e) }
  assert_true(play is Err(InvalidLoopPeriod))
  let change = Ok(renderer.replace(invalid, tempo~)) catch { e => Err(e) }
  assert_true(change is Err(Unfit(InvalidLoopPeriod)))
  let queue = Ok(renderer.queue(invalid)) catch { e => Err(e) }
  assert_true(queue is Err(InvalidLoopPeriod))
  let intro = @scheduler.SongVoiceScope::section(
    @identity.SectionId::from_string("intro"),
  )
  let edit = Ok(
    renderer.queue_song_edit(
      invalid,
      intro,
      Silence,
      @scheduler.ActiveVoiceEffectOutcome(),
    ),
  ) catch {
    e => Err(e)
  }
  assert_true(edit is Err(InvalidLoopPeriod))
  assert_eq(renderer.bpm(), 120.0)
  assert_eq(renderer.sample_counter(), 128L)
  assert_eq(renderer.active_note_count(), 1)
  assert_true(renderer.render(output=output.mut_view()) is Completed)
  assert_true(output.left().get(0) > 0.0)
  assert_true(renderer.song_end() is Reached(256L, end_) && end_ == one)
}
