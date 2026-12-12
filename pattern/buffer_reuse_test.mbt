///|
fn[O] assert_playback_onsets_filter(
  pb : @pattern.PlaybackPattern[@pattern.ControlMap, O],
  at : @pattern.Placement,
  sustaining_arc : @pattern.TimeSpan,
  onset_arc : @pattern.TimeSpan,
) -> Unit raise {
  let all_sustaining : Array[@pattern.Event[@pattern.ControlMap]] = []
  pb.query_for_entry_into(
    0,
    sustaining_arc,
    at~,
    (ev, _, _, _) => ev,
    all_sustaining,
  )
  let expected_sustaining = pb.query_for_entry(0, sustaining_arc, at~, (
    ev,
    _,
    _,
    _,
  ) => ev)
  assert_eq(all_sustaining.length(), 1)
  assert_eq(expected_sustaining.length(), 1)
  assert_eq(all_sustaining[0].whole, expected_sustaining[0].whole)
  assert_eq(all_sustaining[0].part, expected_sustaining[0].part)
  assert_eq(all_sustaining[0].value, expected_sustaining[0].value)

  let onsets_sustaining : Array[@pattern.Event[@pattern.ControlMap]] = []
  pb.query_for_entry_into(
    0,
    sustaining_arc,
    at~,
    onsets_only=true,
    (ev, _, _, _) => ev,
    onsets_sustaining,
  )
  assert_eq(onsets_sustaining.length(), 0)

  // A caller may retain the onset in the original block when the entry
  // clips the query itself to the sustaining part.
  let original_block = @pattern.TimeSpan(
    @time.Rational::from_int(0),
    sustaining_arc.end_,
  )
  pb.query_for_entry_into(
    0,
    sustaining_arc,
    at~,
    onsets_only=true,
    onset_arc=original_block,
    (ev, _, _, _) => ev,
    onsets_sustaining,
  )
  assert_eq(onsets_sustaining.map(ev => ev.whole.unwrap().begin), [
    original_block.begin,
  ])

  let onsets_crossing : Array[@pattern.Event[@pattern.ControlMap]] = []
  pb.query_for_entry_into(
    0,
    onset_arc,
    at~,
    onsets_only=true,
    (ev, _, _, _) => ev,
    onsets_crossing,
  )
  assert_eq(onsets_crossing.length(), 1)
  assert_eq(
    onsets_crossing[0].whole,
    Some(@pattern.TimeSpan(@time.Rational(1L, 2L), @time.Rational(1L, 1L))),
  )
}

///|
fn[O] assert_doc_playback_matches(
  pb : @pattern.PlaybackPattern[@pattern.ControlMap, O],
  arcs : Array[@pattern.TimeSpan],
  at : @pattern.Placement,
) -> Unit raise {
  let entry_count = pb.entries().length()
  assert_true(entry_count >= 2)
  let out : Array[@pattern.Event[@pattern.ControlMap]] = []
  for arc in arcs {
    for idx in 0..<entry_count {
      out.clear()
      pb.query_for_entry_into(idx, arc, at~, (ev, _, _, _) => ev, out)
      let expected = pb.query_for_entry(idx, arc, at~, (ev, _, _, _) => ev)
      assert_events_eq(out, expected)
    }
  }
}

///|
fn[O] assert_reentrant_playback(
  pb : @pattern.PlaybackPattern[@pattern.ControlMap, O],
  arc : @pattern.TimeSpan,
  at : @pattern.Placement,
) -> Unit raise {
  let expected_outer = pb.query_for_entry(0, arc, at~, (ev, _, _, _) => ev)
  let expected_inner = pb.query_for_entry(1, arc, at~, (ev, _, _, _) => ev)
  assert_eq(expected_outer.length(), 3)
  assert_eq(expected_inner.length(), 2)
  let outer_out : Array[@pattern.Event[@pattern.ControlMap]] = []
  let inner_counts : Array[Int32] = []
  let inner_buf : Array[@pattern.Event[@pattern.ControlMap]] = []
  pb.query_for_entry_into(
    0,
    arc,
    at~,
    (ev, _, _, _) => {
      inner_buf.clear()
      pb.query_for_entry_into(1, arc, at~, (iev, _, _, _) => iev, inner_buf)
      inner_counts.push(inner_buf.length())
      ev
    },
    outer_out,
  )
  assert_events_eq(outer_out, expected_outer)
  assert_eq(inner_counts, [2, 2, 2])
}

///|
test "PlaybackPattern::query_for_entry_into matches query_for_entry and filters onsets_only" {
  let epoch = @identity.SourceEpoch::SourceEpoch(1L)
  let a = @pattern.PatternDoc::control_atom(
    id=@identity.PatternNodeId::from_string("a"),
    source_atom=@identity.SourceAtomId::SourceAtomId(epoch, 1L),
    key=@control.Control::Gain,
    value=0.8,
  )
  let b = @pattern.PatternDoc::control_atom(
    id=@identity.PatternNodeId::from_string("b"),
    source_atom=@identity.SourceAtomId::SourceAtomId(epoch, 2L),
    key=@control.Control::Gain,
    value=0.4,
  )
  let seq = @pattern.PatternDoc::sequence(
    id=@identity.PatternNodeId::from_string("seq"),
    docs=[a, b],
  )
  let tracked = seq.lower_tracked()
  let untracked = tracked.as_snapshot()
  let at = @pattern.Placement()
  // Mid-event arc [1/8, 1/4): event `a` is sustaining (whole = [0, 1/2)), no onset.
  let sustaining_arc = @pattern.TimeSpan(
    @time.Rational(1L, 8L),
    @time.Rational(1L, 4L),
  )
  // Onset arc [3/8, 5/8): `a` is sustaining, `b` has onset at 1/2.
  let onset_arc = @pattern.TimeSpan(
    @time.Rational(3L, 8L),
    @time.Rational(5L, 8L),
  )
  let tracked_pb = tracked.playback()
  assert_playback_onsets_filter(tracked_pb, at, sustaining_arc, onset_arc)
  assert_playback_onsets_filter(
    untracked.playback(),
    at,
    sustaining_arc,
    onset_arc,
  )
  // Tracked query_tracked_for_entry_into delivers EventWithOrigin directly (no Option).
  let tracked_onsets : Array[@pattern.EventWithOrigin[@pattern.ControlMap]] = []
  tracked_pb.query_tracked_for_entry_into(
    0,
    onset_arc,
    at~,
    onsets_only=true,
    (_, _, _, src) => src,
    tracked_onsets,
  )
  assert_eq(tracked_onsets.length(), 1)
  assert_eq(
    tracked_onsets[0].origin().atom(),
    @identity.SourceAtomId::SourceAtomId(epoch, 2L),
  )
}

///|
test "Rational::compare_fraction handles Int64 extremes without overflow" {
  let min_i64 = -9223372036854775808L
  let max_i64 = 9223372036854775807L
  assert_eq(@time.Rational(min_i64, 1L).compare_fraction(min_i64, 1L), 0)
  assert_eq(@time.Rational(min_i64, 1L).compare_fraction(min_i64, 2L), -1)
  assert_eq(@time.Rational(min_i64, 2L).compare_fraction(min_i64, 1L), 1)
  assert_eq(@time.Rational(min_i64, 3L).compare_fraction(min_i64, 5L), -1)
  assert_eq(@time.Rational(min_i64, max_i64).compare_fraction(-1L, 1L), -1)
  assert_eq(
    @time.Rational(min_i64, max_i64).compare_fraction(
      min_i64 + 1L,
      max_i64 - 1L,
    ),
    1,
  )
  assert_eq(@time.Rational(max_i64, 1L).compare_fraction(max_i64, 1L), 0)
  assert_eq(@time.Rational(max_i64, max_i64 - 1L).compare_fraction(1L, 1L), 1)
}

///|
test "panic Rational::compare_fraction rejects zero denominator" {
  ignore(@time.Rational(1L, 2L).compare_fraction(1L, 0L))
}

///|
test "panic Rational::compare_fraction rejects negative denominator" {
  ignore(@time.Rational(1L, 2L).compare_fraction(1L, -2L))
}

///|
fn assert_events_eq(
  actual : Array[@pattern.Event[@pattern.ControlMap]],
  expected : Array[@pattern.Event[@pattern.ControlMap]],
) -> Unit raise {
  assert_eq(actual.length(), expected.length())
  for i in 0..<expected.length() {
    assert_eq(actual[i].whole, expected[i].whole)
    assert_eq(actual[i].part, expected[i].part)
    assert_eq(actual[i].value, expected[i].value)
  }
}

///|
test "Pat::query_into matches Pat::query across complex nested combinators and buffer reuse" {
  let fast2 = @pattern.TimeScale::new(@time.Rational(2L, 1L)).unwrap()
  let slow3 = @pattern.TimeScale::new(@time.Rational(3L, 1L)).unwrap()
  let euclid38 = @pattern.EuclidRhythm::new(pulses=3, steps=8, rotation=1).unwrap()
  let deg35 = @pattern.Probability::new(0.35).unwrap()
  let every2 = @time.CycleCount(2)
  let weighted_slots = @pattern.WeightedSlots::new([
    (@pattern.control(@control.Control::Note, 60.0), 1),
    (@pattern.control(@control.Control::Note, 64.0), 2),
    (@pattern.control(@control.Control::Note, 67.0), 1),
  ]).unwrap()

  let melody = @pattern.sequence_weighted(weighted_slots).jux(p => p.rev())
  let pulse = @pattern.control(@control.Control::Note, 36.0)
    .euclid(euclid38)
    .degrade_by(deg35, seed=7)
    .fast(fast2)
  let modulated = @pattern.every(
    every2,
    p => p.fast(fast2),
    @pattern.sequence([
      @pattern.control(@control.Control::Note, 72.0),
      @pattern.control(@control.Control::Note, 76.0),
    ]),
  ).slow(slow3)
  let filtered = @pattern.sequence([
    @pattern.control(@control.Control::Gain, 0.2),
    @pattern.control(@control.Control::Gain, 0.8),
  ]).filter_map(cm => {
    match cm.get(@control.Control::Gain) {
      Some(g) if g >= 0.5 => Some(cm.set(@control.Control::Pan, 0.25))
      _ => None
    }
  })
  let selected = @pattern.stack([
    @pattern.control(@control.Control::Note, 48.0),
    @pattern.control(@control.Control::Gain, 0.9),
  ]).select_control(@control.Control::Note, value=48.0)
  let cont = @pattern.continuous(@control.Control::LowpassCutoff, t => {
    200.0 + t * 100.0
  })

  let complex = @pattern.stack([
    melody, pulse, modulated, filtered, selected, cont,
  ])

  let arcs : Array[@pattern.TimeSpan] = [
    @pattern.TimeSpan(@time.Rational(0L, 1L), @time.Rational(1L, 1L)),
    @pattern.TimeSpan(@time.Rational(1L, 8L), @time.Rational(3L, 8L)),
    @pattern.TimeSpan(@time.Rational(5L, 6L), @time.Rational(7L, 3L)),
    @pattern.TimeSpan(@time.Rational(-3L, 2L), @time.Rational(1L, 2L)),
    @pattern.TimeSpan(@time.Rational(2L, 1L), @time.Rational(2L, 1L)),
  ]

  // 1. Reuse a single cleared output buffer across all arcs.
  let reused : Array[@pattern.Event[@pattern.ControlMap]] = []
  for arc in arcs {
    reused.clear()
    complex.query_into(arc, reused)
    let expected = complex.query(arc)
    assert_events_eq(reused, expected)
  }

  // 2. Append onto a non-empty buffer to verify in-place compaction preserves prefix.
  let sentinel = @pattern.control(@control.Control::Gain, 0.123).query(
      @pattern.TimeSpan(@time.Rational(-99L, 1L), @time.Rational(-98L, 1L)),
    )[0]
  for arc in arcs {
    reused.clear()
    reused.push(sentinel)
    complex.query_into(arc, reused)
    let expected = complex.query(arc)
    assert_eq(reused.length(), expected.length() + 1)
    assert_eq(reused[0].whole, sentinel.whole)
    assert_eq(reused[0].part, sentinel.part)
    assert_eq(reused[0].value, sentinel.value)
    for i in 0..<expected.length() {
      assert_eq(reused[i + 1].whole, expected[i].whole)
      assert_eq(reused[i + 1].part, expected[i].part)
      assert_eq(reused[i + 1].value, expected[i].value)
    }
  }
}

///|
test "Pat::query_into and PlaybackPattern::query_for_entry_into match query across PatternDoc with buses and merges" {
  let epoch = @identity.SourceEpoch::SourceEpoch(3L)
  let pid = s => @identity.PatternNodeId::from_string(s)
  let atom = (s : String, serial : Int64, key : @control.Control, val : Double) => {
    @pattern.PatternDoc::control_atom(
      id=pid(s),
      source_atom=@identity.SourceAtomId::SourceAtomId(epoch, serial),
      key~,
      value=val,
    )
  }

  let seq = @pattern.PatternDoc::sequence(id=pid("seq"), docs=[
    atom("n1", 1L, @control.Control::Note, 60.0),
    atom("n2", 2L, @control.Control::Note, 64.0),
    atom("n3", 3L, @control.Control::Note, 67.0),
  ])
  let degraded = seq
    .euclid(
      id=pid("euc"),
      rhythm=@pattern.EuclidRhythm::new(pulses=3, steps=4).unwrap(),
    )
    .degrade_by(
      id=pid("deg"),
      p=@pattern.Probability::new(0.25).unwrap(),
      seed=11,
    )
  let euclid = degraded.every(
    id=pid("ev"),
    n=@time.CycleCount(2),
    transformed=degraded.rev(id=pid("ev_rev")),
  )

  // Continuous and one-shot control buses merged via MergeControl.
  let lpf_bus = @pattern.PatternDoc::continuous(
    id=pid("lpf"),
    key=@control.Control::LowpassCutoff,
    f=(t, _before) => 400.0 + (t - t.floor()) * 2000.0,
    signature="ramp_lpf",
    period=Some(@pattern.Period::one()),
    source=Some(@identity.SourceAtomId::SourceAtomId(epoch, 10L)),
  )
  let gain_bus = @pattern.PatternDoc::once(
    id=pid("gain_once"),
    key=@control.Control::Gain,
    f=(t, _before) => if t < 1.0 { 0.2 + 0.6 * t } else { 0.8 },
    signature="fade_in",
    source=Some(@identity.SourceAtomId::SourceAtomId(epoch, 11L)),
  )
  let with_lpf = @pattern.PatternDoc::merge_control(
    id=pid("mc1"),
    left=euclid,
    right=lpf_bus,
  )
  let mc2 = @pattern.PatternDoc::merge_control(
    id=pid("mc2"),
    left=with_lpf,
    right=gain_bus,
  )
  let with_buses = mc2.jux(
    id=pid("jux"),
    transformed=mc2.rev(id=pid("jux_rev")),
  )

  // Time-varying MergeValues (exercises merge_at_onset_kernel + onset_scratch).
  let vel_provider = @pattern.PatternDoc::sequence(id=pid("vel_seq"), docs=[
    atom("v1", 20L, @control.Control::Gain, 0.3),
    atom("v2", 21L, @control.Control::Gain, 0.9),
  ])
  let merged_vals = @pattern.PatternDoc::merge_values(
    id=pid("mv"),
    left=atom("base", 22L, @control.Control::Note, 48.0).slow(
      id=pid("slow2"),
      factor=@pattern.TimeScale::new(@time.Rational(2L, 1L)).unwrap(),
    ),
    right=vel_provider,
    apply=(a, b) => a.merge(b),
  )

  let root = @pattern.PatternDoc::stack(id=pid("root"), docs=[
    with_buses, merged_vals,
  ])
  let tracked = root.lower_tracked()
  let untracked = root.lower()

  let arcs : Array[@pattern.TimeSpan] = [
    @pattern.TimeSpan(@time.Rational(0L, 1L), @time.Rational(1L, 4L)),
    // Mid-event arc where onset < arc.begin for merged_vals (slow 2).
    @pattern.TimeSpan(@time.Rational(1L, 4L), @time.Rational(3L, 4L)),
    @pattern.TimeSpan(@time.Rational(3L, 4L), @time.Rational(5L, 4L)),
    @pattern.TimeSpan(@time.Rational(7L, 4L), @time.Rational(9L, 4L)),
  ]

  let buf : Array[@pattern.Event[@pattern.ControlMap]] = []
  for pat in [tracked.pat(), untracked.pat()] {
    for arc in arcs {
      buf.clear()
      pat.query_into(arc, buf)
      assert_events_eq(buf, pat.query(arc))
    }
  }

  let at = @pattern.Placement()
  assert_doc_playback_matches(tracked.playback(), arcs, at)
  assert_doc_playback_matches(untracked.playback(), arcs, at)
}

///|
test "Shared DAG nodes and re-entrant queries preserve per-node scratch frames" {
  // 1. Shared DAG reuse across stack, fast, every, and jux (merge_control_kernel).
  let fast2 = @pattern.TimeScale::new(@time.Rational(2L, 1L)).unwrap()
  let every2 = @time.CycleCount(2)
  let shared = @pattern.sequence([
    @pattern.control(@control.Control::Note, 60.0),
    @pattern.control(@control.Control::Note, 64.0),
  ]).jux(q => q.rev())
  let dag = @pattern.stack([
    shared,
    shared,
    shared.fast(fast2),
    @pattern.every(every2, q => q.rev(), shared),
  ])
  let arcs : Array[@pattern.TimeSpan] = [
    @pattern.TimeSpan(@time.Rational(0L, 1L), @time.Rational(1L, 1L)),
    @pattern.TimeSpan(@time.Rational(1L, 4L), @time.Rational(5L, 4L)),
    @pattern.TimeSpan(@time.Rational(1L, 1L), @time.Rational(3L, 1L)),
  ]
  let buf : Array[@pattern.Event[@pattern.ControlMap]] = []
  for arc in arcs {
    buf.clear()
    dag.query_into(arc, buf)
    assert_events_eq(buf, dag.query(arc))
  }

  // 2. True re-entrancy into PlaybackPattern::query_for_entry_into (Untracked & Tracked):
  // `each` queries another entry on the SAME PlaybackPattern while iterating `scratch`.
  let epoch = @identity.SourceEpoch::SourceEpoch(9L)
  let pid = s => @identity.PatternNodeId::from_string(s)
  let atom = (s : String, serial : Int64, key : @control.Control, val : Double) => {
    @pattern.PatternDoc::control_atom(
      id=pid(s),
      source_atom=@identity.SourceAtomId::SourceAtomId(epoch, serial),
      key~,
      value=val,
    )
  }
  let entry0 = @pattern.PatternDoc::sequence(id=pid("e0"), docs=[
    atom("a0", 1L, @control.Control::Note, 60.0),
    atom("a1", 2L, @control.Control::Note, 64.0),
    atom("a2", 3L, @control.Control::Note, 67.0),
  ])
  let entry1 = @pattern.PatternDoc::sequence(id=pid("e1"), docs=[
    atom("b0", 4L, @control.Control::Note, 72.0),
    atom("b1", 5L, @control.Control::Note, 76.0),
  ])
  let root = @pattern.PatternDoc::stack(id=pid("reentrant_root"), docs=[
    entry0, entry1,
  ])
  let arc = @pattern.TimeSpan(@time.Rational(0L, 1L), @time.Rational(1L, 1L))
  let at = @pattern.Placement()
  assert_reentrant_playback(root.lower().playback(), arc, at)
  assert_reentrant_playback(root.lower_tracked().playback(), arc, at)

  // 3. True re-entrancy into merge_control_kernel (via Pat::from_query).
  let outer_ref : Ref[@pattern.Pat[@pattern.ControlMap]?] = { val: None, }
  let half = @time.Rational(1L, 2L)
  let base_note = @pattern.control(@control.Control::Note, 60.0)
  let recursive_leaf = @pattern.Pat::from_query(arc => {
    let evs = base_note.query(arc)
    // Re-enter the enclosing `jux` pattern once when querying the full cycle.
    if arc.begin == @time.Rational(0L, 1L) && arc.end_ == @time.Rational(1L, 1L) {
      if outer_ref.val is Some(outer_pat) {
        let nested = outer_pat.query(
          @pattern.TimeSpan(@time.Rational(0L, 1L), half),
        )
        for nev in nested {
          evs.push(nev)
        }
      }
    }
    evs
  })
  let wrapped = recursive_leaf.jux(q => q)
  outer_ref.val = Some(wrapped)
  let out : Array[@pattern.Event[@pattern.ControlMap]] = []
  wrapped.query_into(
    @pattern.TimeSpan(@time.Rational(0L, 1L), @time.Rational(1L, 1L)),
    out,
  )
  // Left + right each emit 1 own event + 2 nested events from the re-entrant query.
  assert_eq(out.length(), 6)
  // Both left (pan -1.0) and right (pan 1.0) outer events must preserve their pan values.
  let mut saw_left = false
  let mut saw_right = false
  for ev in out {
    if ev.part ==
      @pattern.TimeSpan(@time.Rational(0L, 1L), @time.Rational(1L, 1L)) {
      if ev.value.get(@control.Control::Pan) == Some(-1.0) {
        saw_left = true
      }
      if ev.value.get(@control.Control::Pan) == Some(1.0) {
        saw_right = true
      }
    }
  }
  assert_true(saw_left)
  assert_true(saw_right)
}
