///|
/// `note` then `note + 1` over `period` cycles, as one entry addressed by the
/// document node `name`.
fn material(
  name : String,
  note : Int32,
  period : Int32,
) -> @pattern.PatternDoc[@score.ScoreEvent] raise {
  @pattern.PatternDoc::sequence(id=@identity.PatternNodeId::from_string(name), docs=[
    note_doc("\{name}:0", note.to_double()),
    note_doc("\{name}:1", (note + 1).to_double()),
  ]).slow(
    id=@identity.PatternNodeId::from_string("\{name}:slow"),
    factor=scale(period),
  )
}

///|
fn material_snapshot(
  name : String,
  note : Int32,
  period : Int32,
) -> @pattern.UntrackedPatternSnapshot[@score.ScoreEvent] raise {
  material(name, note, period).lower()
}

///|
fn playback_section(
  id : String,
  length : Int32,
  layer : String,
  content : @pattern.UntrackedPatternSnapshot[@score.ScoreEvent],
) -> @song.Section[@pattern.UntrackedPatternSnapshot[@score.ScoreEvent]] raise {
  @song.Section(
    id=@identity.SectionId::from_string(id),
    length_cycles=@time.Rational::from_int(length),
    layers=[
      @song.SectionLayer(
        id=@identity.SectionLayerId::from_string(layer),
        content~,
      ),
    ],
  )
}

///|
fn playback_song(
  parts : Array[
    @song.SongPart[@pattern.UntrackedPatternSnapshot[@score.ScoreEvent]],
  ],
) -> @song.Song[@pattern.UntrackedPatternSnapshot[@score.ScoreEvent]] raise {
  @song.Song(parts~)
}

///|
fn score(
  parts : Array[@pattern.PatternDoc[@score.ScoreEvent]],
) -> PlaybackSnapshot raise {
  let id = @identity.PatternNodeId::from_string("test")
  let doc = if parts.is_empty() {
    @pattern.PatternDoc::silence(id~)
  } else {
    @pattern.PatternDoc::stack(id~, docs=parts)
  }
  PlaybackSnapshot::pattern(doc.lower().looping().unwrap())
}

///|
fn accept(
  state : PlaybackState,
  parts : Array[@pattern.PatternDoc[@score.ScoreEvent]],
  at : Int32,
) -> Unit raise {
  state.queue(score(parts))
  state.commit_pending(at.to_int64(), 1L)
}

///|
fn notes(state : PlaybackState, begin : Int32, end_ : Int32) -> Array[Int32] {
  let arc = @pattern.TimeSpan(
    @time.Rational::from_int(begin),
    @time.Rational::from_int(end_),
  )
  let events = state
    .query_active_sourced_events(arc)
    .map(sourced => sourced.event())
    .filter(e => e.whole is Some(w) && arc.contains(w.begin))
  events.sort_by((a, b) => {
    a.whole.unwrap().begin.compare(b.whole.unwrap().begin)
  })
  events.map(e => pitch_of(e.value).unwrap().to_int())
}

///|
test "independent entries preserve the rest of each playing phrase" {
  let state = PlaybackState(grid=test_grid())
  accept(state, [material("three", 60, 3), material("four", 80, 4)], 0)
  accept(state, [material("three", 70, 3), material("four", 90, 4)], 1)
  assert_eq(notes(state, 1, 5), [61, 81, 70, 90, 71])
  assert_true(state.has_pending())
  state.commit_pending(5L, 1L)
  assert_false(state.has_pending())
}

///|
test "new content replaces a reservation without postponing its boundary" {
  let state = PlaybackState(grid=test_grid())
  accept(state, [material("a", 60, 3)], 0)
  accept(state, [material("a", 70, 3)], 1)
  accept(state, [material("a", 80, 3)], 2)
  assert_eq(notes(state, 2, 4), [80])
  // An available boundary exactly at admission is eligible.
  accept(state, [material("a", 90, 3)], 3)
  assert_eq(notes(state, 3, 4), [90])
}

///|
test "period edits start the new cycle at the reserved old entry" {
  let state = PlaybackState(grid=test_grid())
  accept(state, [material("a", 60, 3)], 0)
  accept(state, [material("a", 70, 4)], 1)
  assert_eq(notes(state, 1, 8), [61, 70, 71, 70])
  state.commit_pending(4L, 1L)
  assert_eq(notes(state, 4, 8), [71, 70])
}

///|
test "reordering named entries preserves pending targets and deletion finishes the interval" {
  let state = PlaybackState(grid=test_grid())
  accept(state, [material("a", 60, 3), material("b", 80, 4)], 0)
  accept(state, [material("b", 80, 4), material("a", 70, 3)], 1)
  accept(state, [material("b", 80, 4)], 2)
  assert_eq(notes(state, 2, 5), [81, 80])
  state.commit_pending(4L, 1L)
  assert_eq(notes(state, 4, 5), [80])
  assert_false(state.has_pending())
}

///|
test "finite phrase keeps its current content until a new playback" {
  fn finite(note : Int32) -> PlaybackSnapshot raise {
    let section = playback_section(
      "section",
      2,
      "body",
      material_snapshot("a", note, 3),
    )
    PlaybackSnapshot::song(
      playback_song([
        @song.SongPart::at(
          id=@identity.OccurrenceId::from_string("once"),
          start=@time.Rational::from_int(0),
          section~,
        ),
      ]),
    )
  }
  let state = PlaybackState(grid=test_grid())
  state.queue(finite(60))
  state.commit_pending(0L, 1L)
  state.queue(finite(70))
  state.commit_pending(1L, 1L)
  assert_eq(notes(state, 1, 3), [61])
  state.reset()
  state.queue(finite(70))
  state.commit_pending(0L, 1L)
  assert_eq(notes(state, 0, 2), [70, 71])
}

///|
test "settling after an old finite end retains its already entered replacement" {
  fn finite(note : Int32, length : Int32) -> PlaybackSnapshot raise {
    let section = playback_section(
      "section",
      length,
      "body",
      material_snapshot("a", note, 3),
    )
    PlaybackSnapshot::song(
      playback_song([
        @song.SongPart::at(
          id=@identity.OccurrenceId::from_string("once"),
          start=@time.Rational::from_int(0),
          section~,
        ),
      ]),
    )
  }
  let state = PlaybackState(grid=test_grid())
  state.queue(finite(60, 5))
  state.commit_pending(0L, 1L)
  state.queue(finite(70, 10))
  state.commit_pending(1L, 1L)
  assert_eq(notes(state, 1, 6), [61, 70, 71])
  state.commit_pending(6L, 1L)
  assert_eq(notes(state, 6, 8), [70, 71])
}

///|
test "reverting cancels a reservation while a new material waits for its entry" {
  let state = PlaybackState(grid=test_grid())
  accept(state, [material("a", 60, 3)], 0)
  accept(state, [material("a", 70, 3)], 1)
  accept(state, [material("a", 60, 3), material("b", 80, 4)], 2)
  assert_eq(state.skipped_entry_count(), 0)
  assert_true(state.has_pending())
  assert_eq(notes(state, 2, 5), [60, 80, 61])
  state.commit_pending(5L, 1L)
  assert_false(state.has_pending())
}

///|
test "content edits preserve the cycle count used by variation" {
  fn varying(note : Int32) -> @pattern.PatternDoc[@score.ScoreEvent] raise {
    let base = material("a", note, 3)
    base.every(
      id=@identity.PatternNodeId::from_string("a:every"),
      n=@time.CycleCount(2),
      transformed=base.rev(id=@identity.PatternNodeId::from_string("a:rev")),
    )
  }
  let state = PlaybackState(grid=test_grid())
  accept(state, [varying(60)], 0)
  accept(state, [varying(70)], 1)
  // Cycle 3 is odd. Restarting the source clock here would incorrectly select
  // the reversed cycle-zero variation, starting with note 71.
  assert_eq(notes(state, 3, 4), [70])
  let added = PlaybackState(grid=test_grid())
  accept(added, [], 0)
  accept(added, [varying(70)], 1)
  assert_eq(notes(added, 3, 4), [70])
}

///|
test "combined custom content without signatures is conservatively replaced" {
  fn combined(note : Int32) -> @pattern.PatternDoc[@score.ScoreEvent] raise {
    // The map is a callback, so the combined content has no signature.
    let stack_doc = @pattern.PatternDoc::stack(
      id=@identity.PatternNodeId::from_string("a:stack"),
      docs=[
        note_doc("a:0", note.to_double()),
        note_doc("a:1", (note + 1).to_double()),
      ],
    )
    stack_doc
    .jux(
      id=@identity.PatternNodeId::from_string("a:jux"),
      transformed=stack_doc.rev(
        id=@identity.PatternNodeId::from_string("a:rev"),
      ),
    )
    .filter_map(id=@identity.PatternNodeId::from_string("a"), f=event => {
      Some(event)
    })
  }
  let state = PlaybackState(grid=test_grid())
  accept(state, [combined(60)], 0)
  accept(state, [combined(70)], 1)
  assert_eq(notes(state, 1, 2), [70, 71, 70, 71])
}

///|
test "pending additions retain valid boundaries and cancel immediately" {
  let replaced = PlaybackState(grid=test_grid())
  accept(replaced, [], 0)
  accept(replaced, [material("a", 60, 3)], 1)
  accept(replaced, [material("a", 70, 4)], 2)
  assert_eq(notes(replaced, 2, 8), [70, 71, 70])
  replaced.commit_pending(3L, 1L)
  assert_eq(notes(replaced, 3, 8), [70, 71, 70])
  assert_false(replaced.has_pending())
  let cancelled = PlaybackState(grid=test_grid())
  accept(cancelled, [], 0)
  accept(cancelled, [material("a", 60, 3)], 1)
  accept(cancelled, [], 2)
  assert_eq(notes(cancelled, 2, 5), [])
  assert_false(cancelled.has_pending())
  cancelled.commit_pending(3L, 1L)
  assert_eq(notes(cancelled, 3, 5), [])
  assert_false(cancelled.has_pending())
}

///|
test "silence cancels a waiting addition without starting its old material" {
  let state = PlaybackState(grid=test_grid())
  accept(state, [], 0)
  accept(state, [material("a", 60, 3)], 1)
  let silence : @pattern.PatternDoc[@score.ScoreEvent] = @pattern.PatternDoc::silence(
    id=@identity.PatternNodeId::from_string("a"),
  ).slow(id=@identity.PatternNodeId::from_string("a:slow"), factor=scale(3))
  accept(state, [silence], 2)
  assert_false(state.has_pending())
  assert_eq(notes(state, 2, 5), [])
  accept(state, [material("a", 70, 3)], 2)
  assert_eq(notes(state, 2, 5), [70, 71])
}

///|
fn finite_occurrence_score(
  lead_start : Int32?,
  repeat~ : Bool = false,
) -> PlaybackSnapshot raise {
  let base = playback_section(
    "base-section",
    8,
    "base-layer",
    material_snapshot("base", 40, 1),
  )
  let parts = [
    @song.SongPart(
      id=@identity.OccurrenceId::from_string("base-occurrence"),
      section=base,
    ),
  ]
  if lead_start is Some(start) {
    let lead = playback_section(
      "lead-section",
      8 - start,
      "lead-layer",
      material_snapshot("lead", 80, 1),
    )
    parts.push(
      @song.SongPart::at(
        id=@identity.OccurrenceId::from_string("lead-occurrence"),
        start=@time.Rational::from_int(start),
        section=lead,
      ),
    )
  }
  PlaybackSnapshot::song(playback_song(parts), repeat~)
}

///|
test "finite occurrence added midway is skipped until a new Play" {
  let state = PlaybackState(grid=test_grid())
  state.queue(finite_occurrence_score(None))
  state.commit_pending(0L, 1L)
  state.queue(finite_occurrence_score(Some(2)))
  state.commit_pending(3L, 1L)

  assert_eq(state.skipped_entry_count(), 1)
  assert_false(state.has_pending())
  assert_false(notes(state, 3, 6).any(note => note == 80 || note == 81))
  state.commit_pending(5L, 1L)
  assert_eq(state.skipped_entry_count(), 1)
  assert_false(notes(state, 5, 6).any(note => note == 80 || note == 81))

  state.reset()
  state.queue(finite_occurrence_score(Some(2)))
  state.commit_pending(0L, 1L)
  assert_eq(state.skipped_entry_count(), 0)
  assert_true(notes(state, 2, 3).any(note => note == 80 || note == 81))
}

///|
test "moving a waiting finite occurrence invalidates its reserved entry" {
  let state = PlaybackState(grid=test_grid())
  state.queue(finite_occurrence_score(None))
  state.commit_pending(0L, 1L)
  state.queue(finite_occurrence_score(Some(6)))
  state.commit_pending(3L, 1L)
  assert_true(state.has_pending())

  state.queue(finite_occurrence_score(Some(2)))
  state.commit_pending(4L, 1L)
  assert_false(state.has_pending())
  assert_eq(state.skipped_entry_count(), 1)
  assert_false(notes(state, 6, 8).any(note => note == 80 || note == 81))
}

///|
fn finite_single_score(
  start : Int32,
  note : Int32,
  repeat~ : Bool = false,
) -> PlaybackSnapshot raise {
  let section = playback_section(
    "moving-section",
    8 - start,
    "moving-layer",
    material_snapshot("moving", note, 3),
  )
  PlaybackSnapshot::song(
    playback_song([
      @song.SongPart::at(
        id=@identity.OccurrenceId::from_string("moving-occurrence"),
        start=@time.Rational::from_int(start),
        section~,
      ),
    ]),
    repeat~,
  )
}

///|
test "moving current material finishes old content and skips incoming occurrence" {
  let state = PlaybackState(grid=test_grid())
  state.queue(finite_single_score(0, 60))
  state.commit_pending(0L, 1L)
  state.queue(finite_single_score(2, 80))
  state.commit_pending(4L, 1L)

  assert_true(state.has_pending())
  assert_eq(state.skipped_entry_count(), 1)
  assert_false(notes(state, 4, 6).any(note => note == 80 || note == 81))

  state.commit_pending(6L, 1L)
  assert_false(state.has_pending())
  assert_eq(state.skipped_entry_count(), 1)
  assert_false(notes(state, 6, 8).any(note => note == 80 || note == 81))
}

///|
test "repeating updates preserve old phrase and rebuild within a queried block" {
  let state = PlaybackState(grid=test_grid())
  state.queue(finite_single_score(0, 60, repeat=true))
  state.commit_pending(0L, 1L)
  state.queue(finite_single_score(0, 70, repeat=true))
  state.commit_pending(1L, 1L)
  assert_eq(notes(state, 1, 10), [61, 70, 71, 70, 71, 70, 71])
  state.commit_pending(9L, 1L)
  assert_eq(notes(state, 9, 12), [71, 70])
  assert_false(state.has_pending())
}

///|
test "skipped occurrence enters next repetition including a boundary-crossing query" {
  let state = PlaybackState(grid=test_grid())
  state.queue(finite_occurrence_score(None, repeat=true))
  state.commit_pending(0L, 1L)
  state.queue(finite_occurrence_score(Some(2), repeat=true))
  state.commit_pending(3L, 1L)
  assert_eq(state.skipped_entry_count(), 1)
  assert_false(notes(state, 3, 8).any(note => note == 80 || note == 81))
  assert_true(notes(state, 7, 11).any(note => note == 80))
  state.commit_pending(9L, 1L)
  assert_eq(state.skipped_entry_count(), 0)
  assert_true(notes(state, 10, 11).any(note => note == 80))
}

///|
test "another update cannot drop material awaiting removal" {
  let state = PlaybackState(grid=test_grid())
  accept(state, [material("a", 60, 4)], 0)
  accept(state, [], 1)
  accept(state, [], 2)
  assert_eq(notes(state, 2, 5), [61])
  accept(state, [material("a", 60, 4)], 3)
  assert_false(state.has_pending())
  assert_eq(notes(state, 4, 5), [60])
}

///|
test "retained entry budget preserves music and recovers at removal boundaries" {
  let state = PlaybackState(grid=test_grid())
  accept(state, [material("a", 60, 1000), material("b", 80, 1000)], 0)
  let next = score([material("c", 90, 1000)])
  assert_true(
    state.prepare_acceptance(
      next,
      @time.Rational::from_int(1),
      material_limit=2,
    )
    is None,
  )
  assert_eq(notes(state, 0, 1000), [60, 80, 61, 81])
  assert_false(state.has_pending())
  let removing = state
    .prepare_acceptance(
      score([]),
      @time.Rational::from_int(1),
      material_limit=2,
    )
    .unwrap()
  state.install_acceptance(removing)
  assert_true(state.has_pending())
  assert_eq(notes(state, 1, 1000), [61, 81])
  let recovered = state
    .prepare_acceptance(next, @time.Rational::from_int(1000), material_limit=2)
    .unwrap()
  state.install_acceptance(recovered)
  assert_eq(notes(state, 1000, 1001), [90])
  assert_false(state.has_pending())
}

///|
test "exact pattern origins survive admission and active queries" {
  let epoch = @identity.SourceEpoch::SourceEpoch(1L)
  let doc = @pattern.PatternDoc::atom(
    id=@identity.PatternNodeId::from_string("exact-origin"),
    source_atom=@identity.SourceAtomId::SourceAtomId(epoch, 1L),
    value=@score.ScoreEvent(Note(@sound.Instrument::default(), pitch=60.0)),
  )
  let snapshot = PlaybackSnapshot::pattern(
    doc.lower_tracked().looping().unwrap(),
  )
  let state = PlaybackState(grid=test_grid())
  state.queue(snapshot)
  state.commit_pending(0L, 1L)
  let events = state.query_active_sourced_events(
    @pattern.TimeSpan(@time.Rational::from_int(0), @time.Rational::from_int(1)),
  )
  guard events[0].source() is Some(source) else {
    fail("tracked source origin was erased during admission")
  }
  let origin = source.origin()
  assert_true(origin.atom() == @identity.SourceAtomId::SourceAtomId(epoch, 1L))
}

///|
test "origin-only edits update retained material provenance" {
  fn exact(serial : Int64) -> PlaybackSnapshot raise {
    let epoch = @identity.SourceEpoch::SourceEpoch(1L)
    let doc = @pattern.PatternDoc::atom(
      id=@identity.PatternNodeId::from_string("same-material"),
      source_atom=@identity.SourceAtomId::SourceAtomId(epoch, serial),
      value=@score.ScoreEvent(Note(@sound.Instrument::default(), pitch=60.0)),
    )
    PlaybackSnapshot::pattern(doc.lower_tracked().looping().unwrap())
  }
  let epoch = @identity.SourceEpoch::SourceEpoch(1L)
  let state = PlaybackState(grid=test_grid())
  state.queue(exact(1L))
  state.commit_pending(0L, 1L)
  state.queue(exact(2L))
  state.commit_pending(0L, 1L)
  let events = state.query_active_sourced_events(
    @pattern.TimeSpan(@time.Rational::from_int(0), @time.Rational::from_int(1)),
  )
  guard events[0].source() is Some(source) else {
    fail("retained tracked material lost its source origin")
  }
  let origin = source.origin()
  assert_true(origin.atom() == @identity.SourceAtomId::SourceAtomId(epoch, 2L))
}

///|
test "pending material retains old exact origins until its musical boundary" {
  let epoch = @identity.SourceEpoch::SourceEpoch(1L)
  fn exact(serial : Int64, note : Double) -> PlaybackSnapshot raise {
    let doc = @pattern.PatternDoc::atom(
      id=@identity.PatternNodeId::from_string("tone"),
      source_atom=@identity.SourceAtomId::SourceAtomId(epoch, serial),
      value=@score.ScoreEvent(Note(@sound.Instrument::default(), pitch=note)),
    ).slow(id=@identity.PatternNodeId::from_string("phrase"), factor=scale(3))
    PlaybackSnapshot::pattern(doc.lower_tracked().looping().unwrap())
  }
  let state = PlaybackState(grid=test_grid())
  state.queue(exact(1L, 60.0))
  state.commit_pending(0L, 1L)
  state.queue(exact(2L, 72.0))
  state.commit_pending(1L, 1L)
  assert_true(state.has_pending())
  let events = state.query_active_sourced_events(
    @pattern.TimeSpan(@time.Rational::from_int(1), @time.Rational::from_int(4)),
  )
  guard events is [old, next] &&
    old.source() is Some(old_source) &&
    next.source() is Some(next_source) else {
    fail("expected old and pending tracked material")
  }
  let old_origin = old_source.origin()
  let next_origin = next_source.origin()
  assert_eq(pitch_of(old.event().value), Some(60.0))
  assert_eq(pitch_of(next.event().value), Some(72.0))
  assert_eq(old_origin.atom(), @identity.SourceAtomId::SourceAtomId(epoch, 1L))
  assert_eq(next_origin.atom(), @identity.SourceAtomId::SourceAtomId(epoch, 2L))
  assert_eq(next.event().whole.unwrap().begin, @time.Rational::from_int(3))
}

///|
/// One note per cycle on layer `layer`; with `fade`, its gain falls from 1
/// to 0 over four cycles after the material enters.
fn faded_layer(
  layer : String,
  note : Int32,
  fade : Bool,
) -> @pattern.PatternDoc[@score.ScoreEvent] raise {
  fn id(name : String) -> @identity.PatternNodeId raise {
    @identity.PatternNodeId::from_string("\{layer}:\{name}")
  }
  let sound = @sound.Sound::Note(
    @sound.Instrument::default(),
    pitch=note.to_double(),
  )
  let atom = @pattern.PatternDoc::atom(
    id=id("note"),
    value=@score.ScoreEvent(sound),
    content=sound.content(),
  )
  guard fade else { return atom }
  fn fall(t : Double, _before : Bool) -> Double {
    1.0 - t.max(0.0).min(1.0)
  }
  @pattern.PatternDoc::merge_control(
    id=id("merge"),
    left=atom,
    right=@pattern.PatternDoc::once(
      id=id("ramp"),
      key=Gain,
      f=fall,
      signature="fall",
    ).slow(id=id("slow"), factor=scale(4)),
  )
}

///|
fn accept_layers(
  state : PlaybackState,
  layers : Array[@pattern.PatternDoc[@score.ScoreEvent]],
  at : @time.Rational,
) -> Unit raise {
  let doc = if layers.length() == 1 {
    layers[0]
  } else {
    @pattern.PatternDoc::stack(
      id=@identity.PatternNodeId::from_string("layers"),
      docs=layers,
    )
  }
  state.queue(PlaybackSnapshot::pattern(doc.lower().looping().unwrap()))
  state.commit_pending(at.num, at.den)
}

///|
/// `(note, gain at the onset, gain read half a cycle in)` for each onset in
/// cycle `cycle`.
fn gains(
  state : PlaybackState,
  cycle : Int32,
) -> Array[(Int32, Double, Double)] {
  let arc = @pattern.TimeSpan(
    @time.Rational::from_int(cycle),
    @time.Rational::from_int(cycle + 1),
  )
  let events = state.query_active_sourced_events(arc)
  events.sort_by((a, b) => {
    pitch_of(a.event().value).compare(pitch_of(b.event().value))
  })
  events.map(sourced => {
    let event = sourced.event()
    let onset = event.value.controls.get(Gain).unwrap_or(1.0)
    let half = match sourced.controls().reader(Gain) {
      Some(read) => read(cycle.to_int64() * 2L + 1L, 2L).get().unwrap_or(1.0)
      None => onset
    }
    (pitch_of(event.value).unwrap().to_int(), onset, half)
  })
}

///|
test "a live edit starts the replacement's fade at its boundary" {
  let state = PlaybackState(grid=test_grid())
  let half = @time.Rational(15L, 2L)
  accept_layers(
    state,
    [faded_layer("a", 60, false)],
    @time.Rational::from_int(0),
  )
  accept_layers(state, [faded_layer("a", 60, true)], half)
  // The replacement enters at cycle 8; its four-cycle fade starts there,
  // not at the material's first cycle, while the cycle count continues.
  assert_eq(gains(state, 8), [(60, 1.0, 0.875)])
  assert_eq(gains(state, 10), [(60, 0.5, 0.375)])
  assert_eq(gains(state, 12), [(60, 0.0, 0.0)])
}

///|
test "a layer added while playing starts its fade where it enters" {
  let state = PlaybackState(grid=test_grid())
  accept_layers(
    state,
    [faded_layer("a", 60, false)],
    @time.Rational::from_int(0),
  )
  accept_layers(
    state,
    [faded_layer("a", 60, false), faded_layer("b", 70, true)],
    @time.Rational(11L, 2L),
  )
  assert_eq(gains(state, 5), [(60, 1.0, 1.0)])
  assert_eq(gains(state, 6), [(60, 1.0, 1.0), (70, 1.0, 0.875)])
  assert_eq(gains(state, 8), [(60, 1.0, 1.0), (70, 0.5, 0.375)])
}

///|
/// The positive whole time scale `n`.
fn scale(n : Int32) -> @pattern.TimeScale {
  @pattern.TimeScale::new(@time.Rational::from_int(n)).unwrap()
}

///|
fn PlaybackState::query_active_sourced_events(
  self : PlaybackState,
  arc : @pattern.TimeSpan,
) -> Array[PlaybackSourcedEvent] {
  match self.progress.run() {
    Some(run) => run.query(arc)
    None => []
  }
}

///|
test "playback sounds until a finite song ends, and nothing after" {
  @qc.quick_check_fn_error((values : (Int32?, Bool, UInt32, UInt32, UInt32)) => {
    let (lead, repeat, edit, later, span) = values
    let lead = lead.map(start => start.abs() % 8)
    let edit = (edit % 12U).reinterpret_as_int()
    let now = edit + (later % 12U).reinterpret_as_int()
    let state = PlaybackState(grid=test_grid())
    state.queue(finite_occurrence_score(None, repeat~))
    state.commit_pending(0L, 1L)
    state.queue(finite_occurrence_score(lead, repeat~))
    state.commit_pending(edit.to_int64(), 1L)
    match state.sounding_at(now.to_int64(), 1L) {
      Some(run) => {
        assert_false(!repeat && now >= 8)
        let arc = @pattern.TimeSpan(
          @time.Rational::from_int(now),
          @time.Rational::from_int(now + 1),
        )
        assert_true(run.query(arc).length() > 0)
      }
      None => {
        assert_true(!repeat && now >= 8)
        let end_ = now + 1 + (span % 20U).reinterpret_as_int()
        assert_eq(notes(state, now, end_), [])
        assert_true(state.sounding_at(end_.to_int64(), 1L) is None)
      }
    }
    true
  })
  let empty = PlaybackState(grid=test_grid())
  assert_true(empty.sounding_at(0L, 1L) is None)
  accept(empty, [], 0)
  assert_true(empty.sounding_at(0L, 1L) is None)
}

///|
fn test_grid() -> @transport.TickGrid {
  let clock = @transport.Clock::at_start(
    @transport.Tempo(120.0) catch {
      _ => abort("120 BPM is a tempo")
    },
    @transport.SampleRate(48000.0) catch {
      _ => abort("48 kHz is a rate")
    },
  )
  clock.grid()
}

///|
fn delays_stay_whole_periods(
  grid : @transport.TickGrid,
  edits : Array[(Int32, Int32, Int32)],
) -> Bool raise {
  let state = PlaybackState(grid~)
  let mut now = @time.Rational::from_int(0)
  for edit in edits {
    let (cycles, steps, wait) = edit
    let period = @pattern.TimeScale::new(
      @time.Rational(cycles.to_int64(), steps.to_int64()),
    ).unwrap()
    state.queue(
      score([
        material("a", 60 + cycles, 1).slow(
          id=@identity.PatternNodeId::from_string("a:period"),
          factor=period,
        ),
      ]),
    )
    state.commit_pending(now.num, now.den)
    now = grid
      .at_or_after(now + @time.Rational(wait.to_int64(), 1000L))
      .unwrap().0.0
    guard state.sounding_at(now.num, now.den) is Some(run) else { return false }
    guard run.playing is Loops(_, entries) else { return false }
    let whole_periods = (spec : LoopEntry) => {
      let periods = spec.delay / spec.period.cycles()
      periods == @time.Rational(periods.floor(), 1L)
    }
    guard entries.all(entry => whole_periods(entry.material())) else {
      return false
    }
  }
  true
}

///|
test "prop: live edits that change a material's period keep a loop's entry delay a whole number of periods" {
  let grid = test_grid()
  let gen_edit = @cqc.int_range(1, 40, inclusive=false).flat_map(cycles => {
    @cqc.int_range(1, 40, inclusive=false).flat_map(steps => {
      @cqc.int_range(0, 3000, inclusive=false).map(wait => (cycles, steps, wait))
    })
  })
  let gen = @cqc.int_range(1, 25, inclusive=false).flat_map(n => {
    gen_edit.array_with_size(n)
  })
  @qc.quick_check(
    @qc.forall(gen, edits => {
      delays_stay_whole_periods(grid, edits) catch {
        _ => false
      }
    }),
    max_success=200,
  )
}

///|
/// At 384 kHz the clock's last tick is cycle 100079991 and a fraction, so a
/// one-cycle loop edited after it has no boundary any clock reaches: the edit
/// cannot enter during this Play.
test "an edit whose boundary no clock reaches is skipped, not pending" {
  let grid = @transport.Clock::at_start(
    @transport.Tempo(120.0),
    @transport.SampleRate(384000.0),
  ).grid()
  let now = @time.Rational(200159983L, 2L)
  assert_true(grid.at_or_after(now) is Some(_))
  assert_true(grid.at_or_after(@time.Rational(100079992L, 1L)) is None)
  let state = PlaybackState(grid~)
  accept(state, [material("a", 60, 1)], 0)
  state.queue(score([material("a", 70, 2)]))
  state.commit_pending(now.num, now.den)
  assert_false(state.has_pending())
  assert_eq(state.skipped_entry_count(), 1)
}

///|
fn moving_song(start : Int32, period : Int32) -> PlaybackSnapshot raise {
  let section = playback_section(
    "moving-section",
    20 - start,
    "moving-layer",
    material_snapshot("moving", 60, period),
  )
  PlaybackSnapshot::song(
    playback_song([
      @song.SongPart::at(
        id=@identity.OccurrenceId::from_string("moving-occurrence"),
        start=@time.Rational::from_int(start),
        section~,
      ),
    ]),
  )
}

///|
test "prop: an occurrence moved after any earlier edit plays from its new start as a fresh one does" {
  let gen = @cqc.int_range(1, 4, inclusive=false).flat_map(before => {
    @cqc.int_range(1, 4, inclusive=false).flat_map(after => {
      @cqc.int_range(1, 16, inclusive=false).flat_map(edit => {
        @cqc.int_range(0, 16, inclusive=false).flat_map(wait => {
          @cqc.int_range(0, 3, inclusive=false).map(later => {
            (before, after, edit, wait, later)
          })
        })
      })
    })
  })
  @qc.quick_check(
    @qc.forall(gen, values => {
      let (before, after, edit, wait, later) = values
      let at = (quarters : Int32) => @time.Rational(quarters.to_int64(), 4L)
      let moved_at = at(edit + wait)
      let start = moved_at.floor().to_int() + 5 + later
      let state = PlaybackState(grid=test_grid())
      let fresh = PlaybackState(grid=test_grid())
      try {
        state.queue(moving_song(0, before))
        state.commit_pending(0L, 1L)
        state.queue(moving_song(0, after))
        state.commit_pending(edit.to_int64(), 4L)
        state.queue(moving_song(start, after))
        state.commit_pending(moved_at.num, moved_at.den)
        fresh.queue(moving_song(start, after))
        fresh.commit_pending(0L, 1L)
        notes(state, start, 20) == notes(fresh, start, 20)
      } catch {
        _ => false
      }
    }),
    max_success=300,
  )
}

///|
test "next_boundary returns None instead of wrapping when Rational arithmetic overflows" {
  let max_val = 9223372036854775807L
  let period = @pattern.Period::new(@time.Rational(1000L, 1L)).unwrap()
  let origin = @time.Rational(max_val - 10L, 1L)
  let now = @time.Rational(max_val - 5L, 1L)
  assert_eq(next_boundary(zero, origin, period, now), None)
  // Overflow when computing relative = (now - origin) / period with coprime large denominators
  let frac_period = @pattern.Period::new(@time.Rational(1L, 4294967291L)).unwrap()
  let frac_now = @time.Rational(4294967279L, 1L)
  assert_eq(next_boundary(zero, zero, frac_period, frac_now), None)
}

///|
test "PlaybackRun::query terminates without hanging or panicking when repeating song overflows near Int64::max_value" {
  let max_val = 9223372036854775807L
  let half_section = @song.Section(
    id=@identity.SectionId::from_string("half"),
    length_cycles=@time.Rational(1L, 2L),
    layers=[
      @song.SectionLayer(
        id=@identity.SectionLayerId::from_string("main"),
        content=material_snapshot("half", 60, 1),
      ),
    ],
  )
  let repeating_half = PlaybackSnapshot::song(
    playback_song([
      @song.SongPart::at(
        id=@identity.OccurrenceId::from_string("occ"),
        start=@time.Rational::from_int(0),
        section=half_section,
      ),
    ]),
    repeat=true,
  )
  let near_max = @pattern.TimeSpan(
    @time.Rational(max_val - 1L, 1L),
    @time.Rational(max_val, 1L),
  )
  assert_eq(repeating_half.query_events(near_max).length(), 0)

  let ten_section = playback_section(
    "ten",
    10,
    "main",
    material_snapshot("ten", 60, 10),
  )
  let repeating_ten = PlaybackSnapshot::song(
    playback_song([
      @song.SongPart::at(
        id=@identity.OccurrenceId::from_string("occ10"),
        start=@time.Rational::from_int(0),
        section=ten_section,
      ),
    ]),
    repeat=true,
  )
  assert_eq(repeating_ten.query_events(near_max).length(), 0)
}
