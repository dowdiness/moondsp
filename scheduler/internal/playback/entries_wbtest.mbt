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
) -> @pattern.PatternSnapshot[@score.ScoreEvent, Unit] raise {
  material(name, note, period).lower()
}

///|
fn playback_section(
  id : String,
  length : Int32,
  layer : String,
  content : @pattern.PatternSnapshot[@score.ScoreEvent, Unit],
) -> @song.Section[@pattern.PatternSnapshot[@score.ScoreEvent, Unit]] raise {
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
    @song.SongPart[@pattern.PatternSnapshot[@score.ScoreEvent, Unit]],
  ],
) -> @song.Song[@pattern.PatternSnapshot[@score.ScoreEvent, Unit]] raise {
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
fn notes(
  state : PlaybackState,
  begin : Int32,
  end_ : Int32,
) -> Array[Int32] raise {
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
test "content edits preserve the cycle count used by variation" {
  fn varying(note : Int32) -> @pattern.PatternDoc[@score.ScoreEvent] raise {
    let base = material("a", note, 3)
    base.every(
      id=@identity.PatternNodeId::from_string("a:every"),
      n=@time.CycleCount(2),
      transformed=base.rev(id=@identity.PatternNodeId::from_string("a:rev")),
    )
  }
  let state = PlaybackState()
  accept(state, [varying(60)], 0)
  accept(state, [varying(70)], 1)
  // Cycle 3 is odd. Restarting the source clock here would incorrectly select
  // the reversed cycle-zero variation, starting with note 71.
  assert_eq(notes(state, 3, 4), [70])
  let added = PlaybackState()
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
  let state = PlaybackState()
  accept(state, [combined(60)], 0)
  accept(state, [combined(70)], 1)
  assert_eq(notes(state, 1, 2), [70, 71, 70, 71])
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
  PlaybackSnapshot::song(from=p => p, playback_song(parts), repeat~)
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
  let state = PlaybackState()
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
  let state = PlaybackState()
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
  fn fall(t : @pattern.SignalTime) -> Double {
    1.0 - t.to_double().max(0.0).min(1.0)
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
) -> Array[(Int32, Double, Double)] raise {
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
    let half = match sourced.controls().trace(Gain) {
      Some(read) =>
        read
        .value_at(@time.Rational(cycle.to_int64() * 2L + 1L, 2L))
        .get()
        .unwrap_or(1.0)
      None => onset
    }
    (pitch_of(event.value).unwrap().to_int(), onset, half)
  })
}

///|
test "a live edit starts the replacement's fade at the decision tick" {
  let state = PlaybackState()
  let half = @time.Rational(15L, 2L)
  accept_layers(
    state,
    [faded_layer("a", 60, false)],
    @time.Rational::from_int(0),
  )
  accept_layers(state, [faded_layer("a", 60, true)], half)
  assert_eq(gains(state, 8), [(60, 0.875, 0.75)])
  let crossing = state.query_active_sourced_events(
    @pattern.TimeSpan(half, @time.Rational(33L, 4L)),
  )
  guard crossing is [old, next] && next.controls().trace(Gain) is Some(read) else {
    fail("expected a replacement with a gain signal")
  }
  assert_eq(old.event().part.end_, @time.Rational::from_int(8))
  assert_eq(next.event().part.begin, @time.Rational::from_int(8))
  assert_eq(read.value_at(@time.Rational(65L, 8L)).get(), Some(0.84375))
  state.commit_pending(33L, 4L)
  assert_false(state.has_pending())
  assert_eq(gains(state, 8), [(60, 0.875, 0.75)])
  assert_eq(gains(state, 10), [(60, 0.375, 0.25)])
  assert_eq(gains(state, 12), [(60, 0.0, 0.0)])
}

///|
test "a layer added while playing starts its fade where it enters" {
  let state = PlaybackState()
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
  assert_eq(gains(state, 6), [(60, 1.0, 1.0), (70, 0.875, 0.75)])
  assert_eq(gains(state, 8), [(60, 1.0, 1.0), (70, 0.375, 0.25)])
}

///|
/// The positive whole time scale `n`.
fn scale(n : Int32) -> @pattern.TimeScale {
  try! TimeScale(@time.Rational::from_int(n))
}

///|
fn PlaybackState::query_active_sourced_events(
  self : PlaybackState,
  arc : @pattern.TimeSpan,
) -> Array[PlaybackSourcedEvent] raise @pattern.QueryError {
  match self.running {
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
    let state = PlaybackState()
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
  let empty = PlaybackState()
  assert_true(empty.sounding_at(0L, 1L) is None)
  accept(empty, [], 0)
  assert_true(empty.sounding_at(0L, 1L) is None)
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
    from=p => p,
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
      let state = PlaybackState()
      let fresh = PlaybackState()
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
test "tracked events use the playback clock and keep their source frame on every lap" {
  let epoch = @identity.SourceEpoch(1L)
  let frame = @identity.SourceFrameId(epoch, 1L)
  let content = @pattern.PatternDoc::atom(
      id=@identity.PatternNodeId::from_string("tracked"),
      source_atom=@identity.SourceAtomId(epoch, 2L),
      value=@score.ScoreEvent(Note(@sound.Instrument::default(), pitch=60.0)),
    )
    .with_source_frame(frame~)
    .lower_tracked()
  let section = @song.Section(
    id=@identity.SectionId::from_string("section"),
    length_cycles=@time.Rational::from_int(1),
    rate=scale(2),
    layers=[
      @song.SectionLayer(
        id=@identity.SectionLayerId::from_string("layer"),
        content~,
      ),
    ],
  )
  let song = @song.Song(parts=[
    @song.SongPart::at(
      id=@identity.OccurrenceId::from_string("part"),
      start=@time.Rational::from_int(1),
      section~,
    ),
  ])
  let snapshot = PlaybackSnapshot::song(from=p => p, song, repeat=true)
  let run = snapshot.started(zero)
  let lap = @time.Rational::from_int(2)
  let events = run.query(@pattern.TimeSpan(lap, @time.Rational::from_int(4)))
  assert_eq(events.length(), 2)
  for i, item in events {
    let source = item.source().unwrap()
    assert_true(item.material_start() == lap)
    assert_true(
      item.event().whole.unwrap().begin == @time.Rational(6L + i.to_int64(), 2L),
    )
    assert_true(source.event().whole == item.event().whole)
    assert_true(source.event().part == item.event().part)
    assert_true(source.source_frame() == Some(frame))
    // Each atom starts at zero within its own source cycle.
    assert_eq(source.source_start(), 0.0)
  }
}

///|
test "source-frame phase survives sub-ulp offsets on a late cycle" {
  let epoch = @identity.SourceEpoch(1L)
  let content = @pattern.PatternDoc::atom(
      id=@identity.PatternNodeId::from_string("tracked"),
      source_atom=@identity.SourceAtomId(epoch, 2L),
      value=@score.ScoreEvent(Note(@sound.Instrument::default(), pitch=60.0)),
    )
    .fast(
      id=@identity.PatternNodeId::from_string("fast"),
      factor=scale(1000000000),
    )
    .with_source_frame(frame=@identity.SourceFrameId(epoch, 1L))
    .lower_tracked()
  let events = content.query(
    @pattern.TimeSpan(
      @time.Rational(100000000000000001L, 1000000000L),
      @time.Rational(100000000000000002L, 1000000000L),
    ),
  )
  assert_eq(events.length(), 1)
  assert_eq(events[0].source_start(), 0.000000001)
}

///|
test "repetition number and repetition end overflow both fail the entire query" {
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
    from=p => p,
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

  let ten_section = playback_section(
    "ten",
    10,
    "main",
    material_snapshot("ten", 60, 10),
  )
  let repeating_ten = PlaybackSnapshot::song(
    from=p => p,
    playback_song([
      @song.SongPart::at(
        id=@identity.OccurrenceId::from_string("occ10"),
        start=@time.Rational::from_int(0),
        section=ten_section,
      ),
    ]),
    repeat=true,
  )
  for snapshot in [repeating_half, repeating_ten] {
    let result = Ok(snapshot.query_events(near_max)) catch { e => Err(e) }
    assert_true(result is Err(TimeOverflow))
  }
}
