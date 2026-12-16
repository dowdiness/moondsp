///|
test "a prepared entry switch is audible at its rounded sample inside the block" {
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
  sched.queue_playback_snapshot(@scheduler.PlaybackSnapshot::pattern(old))
  assert_true(sched.render(output=output.mut_view()) is Completed)
  sched.queue_playback_snapshot(@scheduler.PlaybackSnapshot::pattern(next))
  assert_true(sched.render(output=output.mut_view()) is Completed)
  assert_eq(left.get(0), 0.0)
  assert_true(left.get(1) > 0.0)
  assert_eq(sched.active_note_count(), 1)
}

///|
/// The same caller can prepare a pattern or arrange it as a song without
/// knowing whether it carries source information.
fn[O] prepare_versions(
  pattern : @pattern.PatternSnapshot[@score.ScoreEvent, O],
) -> (
  @scheduler.PlaybackSnapshot,
  @scheduler.PlaybackSnapshot,
  @scheduler.PlaybackSnapshot,
) raise {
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
  let song = @song.Song(parts=[
    @song.SongPart(id=@identity.OccurrenceId::from_string("first"), section~),
  ])
  (
    @scheduler.PlaybackSnapshot::pattern(pattern),
    @scheduler.PlaybackSnapshot::song(song),
    @scheduler.PlaybackSnapshot::song(song, repeat=true),
  )
}

///|
test "preparation preserves audio and reports only tracked onsets" {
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
  let tracked = doc.lower_tracked()
  let reference = []
  for
    (versions, reports) in [
      (prepare_versions(tracked), true),
      (prepare_versions(doc.lower()), false),
      (prepare_versions(tracked.without_origins()), false),
    ] {
    let (pattern, once, repeated) = versions
    assert_false(pattern.is_song())
    assert_true(once.is_song() && repeated.is_song())
    assert_eq(once.finite_end(), Some(@time.Rational::from_int(1)))
    for (version, loops) in [(pattern, true), (once, false), (repeated, true)] {
      hits.clear()
      renderer.play(version)
      let first = render_block()
      if reference.is_empty() {
        assert_true(first.any(value => value > 0.0))
        reference.append(first)
      }
      assert_eq(first, reference)
      ignore(render_block())
      let next = render_block()
      assert_eq(next.any(value => value > 0.0), loops)
      let expected = if !reports {
        []
      } else if loops {
        [(0L, atom), (256L, atom)]
      } else {
        [(0L, atom)]
      }
      @debug.assert_eq(hits, expected)
    }
  }
}

///|
test "loop preparation checks each entry against the period limit" {
  let at_limit = @time.Rational(@pattern.MAX_PERIOD, 1L)
  let accepted = transport_content(
    "at-limit",
    @pattern.ControlMap::empty(),
    at_limit,
  )
  ignore(@scheduler.PlaybackSnapshot::pattern(accepted))
  let too_long = transport_content(
    "too-long",
    @pattern.ControlMap::empty(),
    @time.Rational(@pattern.MAX_PERIOD + 1L, 1L),
  )
  let result = Ok(@scheduler.PlaybackSnapshot::pattern(too_long)) catch {
    e => Err(e)
  }
  assert_true(result is Err(@scheduler.InvalidLoopPeriod))
}
