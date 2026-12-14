///|
fn iter_cycle_span(cycle : Int32) -> @pattern.TimeSpan {
  @pattern.TimeSpan(
    @time.Rational::from_int(cycle),
    @time.Rational::from_int(cycle + 1),
  )
}

///|
fn iter_sound_name(value : @score.ScoreEvent) -> String {
  match value.sound {
    Hit(drum) => drum.name()
    Note(instrument, ..) => instrument.name()
    Play(sample, ..) => sample.name()
  }
}

///|
fn iter_sixteenths(
  snap : @pattern.TrackedPatternSnapshot[@score.ScoreEvent],
  cycle : Int32,
) -> Array[(String, Int32)] raise {
  let sixteen = @time.Rational::from_int(16)
  let c = @time.Rational::from_int(cycle)
  snap
  .query(iter_cycle_span(cycle))
  .filter(ev => {
    ev.event().whole is Some(whole) && whole.begin == ev.event().part.begin
  })
  .map(ev => {
    let onset = (ev.event().whole.unwrap().begin - c) * sixteen
    assert_eq(onset.den, 1L)
    (iter_sound_name(ev.event().value), onset.num.to_int())
  })
}

///|
test ".iter(4) matches all Issue #606 reference cases across cycles 0..4" {
  // Reference case 1: s("bd sd cp hh").iter(4)
  let ref1 = draft_snapshot(@mini.Draft("s(\"bd sd cp hh\").iter(4)"))
  assert_eq(iter_sixteenths(ref1, 0), [
    ("bd", 0),
    ("sd", 4),
    ("cp", 8),
    ("hh", 12),
  ])
  assert_eq(iter_sixteenths(ref1, 1), [
    ("sd", 0),
    ("cp", 4),
    ("hh", 8),
    ("bd", 12),
  ])
  assert_eq(iter_sixteenths(ref1, 2), [
    ("cp", 0),
    ("hh", 4),
    ("bd", 8),
    ("sd", 12),
  ])
  assert_eq(iter_sixteenths(ref1, 3), [
    ("hh", 0),
    ("bd", 4),
    ("sd", 8),
    ("cp", 12),
  ])
  assert_eq(iter_sixteenths(ref1, 4), iter_sixteenths(ref1, 0))

  // Reference case 2: s("bd ~ [cp hh] sd").iter(4)
  let ref2 = draft_snapshot(@mini.Draft("s(\"bd ~ [cp hh] sd\").iter(4)"))
  assert_eq(iter_sixteenths(ref2, 0), [
    ("bd", 0),
    ("cp", 8),
    ("hh", 10),
    ("sd", 12),
  ])
  assert_eq(iter_sixteenths(ref2, 1), [
    ("cp", 4),
    ("hh", 6),
    ("sd", 8),
    ("bd", 12),
  ])
  assert_eq(iter_sixteenths(ref2, 2), [
    ("cp", 0),
    ("hh", 2),
    ("sd", 4),
    ("bd", 8),
  ])
  assert_eq(iter_sixteenths(ref2, 3), [
    ("sd", 0),
    ("bd", 4),
    ("cp", 12),
    ("hh", 14),
  ])
  assert_eq(iter_sixteenths(ref2, 4), iter_sixteenths(ref2, 0))

  // Reference case 3: Euclidean 5-in-16 (hh(5,16) in place of pxtick(5,16))
  let ref3 = draft_snapshot(@mini.Draft("s(\"hh(5,16)\").iter(4)"))
  assert_eq(iter_sixteenths(ref3, 0).map(p => p.1), [0, 3, 6, 9, 12])
  assert_eq(iter_sixteenths(ref3, 1).map(p => p.1), [2, 5, 8, 12, 15])
  assert_eq(iter_sixteenths(ref3, 2).map(p => p.1), [1, 4, 8, 11, 14])
  assert_eq(iter_sixteenths(ref3, 3).map(p => p.1), [0, 4, 7, 10, 13])
  assert_eq(iter_sixteenths(ref3, 4).map(p => p.1), [0, 3, 6, 9, 12])
}

///|
test ".iter(1) is identity, odd divisor .iter(3) rotates by 1/3, and invalid args fail" {
  let base = draft_snapshot(@mini.Draft("s(\"bd ~ sd [hh cp]\")")).query(
    iter_cycle_span(0),
  )
  let iter1 = draft_snapshot(@mini.Draft("s(\"bd ~ sd [hh cp]\").iter(1)")).query(
    iter_cycle_span(0),
  )
  assert_eq(
    iter1.map(ev => (ev.event().whole, ev.event().value)),
    base.map(ev => (ev.event().whole, ev.event().value)),
  )

  let odd = draft_snapshot(@mini.Draft("s(\"bd sd hh\").iter(3)"))
  let odd_names = c => {
    odd.query(iter_cycle_span(c)).map(ev => iter_sound_name(ev.event().value))
  }
  assert_eq(odd_names(0), ["bd", "sd", "hh"])
  assert_eq(odd_names(1), ["sd", "hh", "bd"])
  assert_eq(odd_names(2), ["hh", "bd", "sd"])
  assert_eq(odd_names(3), ["bd", "sd", "hh"])

  for
    (source, expected) in [
      ("s(\"bd\").iter(0)", "positive"),
      ("s(\"bd\").iter(-2)", "positive"),
      ("s(\"bd\").iter(1.5)", "integer"),
      ("s(\"bd\").every(4, iter(0))", "positive"),
    ] {
    match compile_text(source) {
      Ok(_) => fail("expected error for \{source}")
      Err(err) => assert_true(err.to_string().contains(expected), msg=source)
    }
  }
}

///|
test ".rev().iter(4) on a sliced recording keeps fixed kick unchanged and retains slices and origins" {
  let source = "s(\"bd ~ bd ~\").gain(0.9) + s(\"piano_c4\").slice(16, \"0 ~ 3 ~ 6 ~ 11 15\").rev().iter(4)"
  let draft = @mini.Draft(source)
  let pb = draft_snapshot(draft).playback()
  let placement = @pattern.Placement()

  let query_layer_cycle = cycle => {
    let kicks : Array[@time.Rational] = []
    let slices : Array[(@time.Rational, Double, Double, @mini.OriginLocation)] = []
    for entry_i in 0..<pb.entries().length() {
      let buf : Array[
        (String, @time.Rational, Double?, Double?, @mini.OriginLocation),
      ] = []
      pb.query_tracked_for_entry_into(
        entry_i,
        iter_cycle_span(cycle),
        at=placement,
        onsets_only=true,
        (ev, _, controls, tracked) => {
          (
            iter_sound_name(ev.value),
            ev.whole.unwrap().begin - @time.Rational::from_int(cycle),
            controls.value(Begin).get(),
            controls.value(End).get(),
            draft.locate_origin(tracked.origin()),
          )
        },
        buf,
      )
      for (sound, onset, begin, end_, origin) in buf {
        if sound == "bd" {
          kicks.push(onset)
        } else if sound == "piano_c4" {
          slices.push((onset, begin.unwrap(), end_.unwrap(), origin))
        }
      }
    }
    (kicks, slices)
  }

  let (k0, s0) = query_layer_cycle(0)
  let (k1, s1) = query_layer_cycle(1)
  let (k2, s2) = query_layer_cycle(2)
  let (k3, s3) = query_layer_cycle(3)
  let (k4, s4) = query_layer_cycle(4)

  // Fixed kick layer never shifts across cycles 0..4.
  let expected_kick = [@time.Rational::from_int(0), @time.Rational(1L, 2L)]
  assert_eq(k0, expected_kick)
  assert_eq(k1, expected_kick)
  assert_eq(k2, expected_kick)
  assert_eq(k3, expected_kick)
  assert_eq(k4, expected_kick)

  // Sliced layer rotates across cycles 0..3 and returns to cycle 0 on cycle 4.
  assert_eq(s0.length(), 5)
  assert_eq(s1.length(), 5)
  assert_eq(s2.length(), 5)
  assert_eq(s3.length(), 5)
  assert_eq(s4, s0)
  assert_true(s1.map(x => x.0) != s0.map(x => x.0))

  // Every rotated slice retains its (Begin, End) slice bounds and valid source origin.
  fn slice_signature(
    arr : Array[(@time.Rational, Double, Double, @mini.OriginLocation)],
  ) -> Array[(Double, Double, @mini.OriginLocation)] {
    let sigs = arr.map(x => (x.1, x.2, x.3))
    sigs.sort_by((a, b) => a.0.compare(b.0))
    sigs
  }
  for (_, begin, end_, origin) in s0 {
    assert_true(origin is Located(_, _))
    assert_true((end_ - begin - 1.0 / 16.0).abs() < 1.0e-12)
  }
  assert_eq(slice_signature(s1), slice_signature(s0))
  assert_eq(slice_signature(s2), slice_signature(s0))
  assert_eq(slice_signature(s3), slice_signature(s0))
}

///|
test ".iter(n) cycle origin follows song sections, repeats, and Live edits" {
  // Song with a 2-cycle section A and a 2-cycle section B that both use iter(4),
  // played as A then B then A (repeated).
  let song_src = "song(section(\"a\", 2, s(\"bd sd cp hh\").iter(4)), section(\"b\", 2, s(\"bd sd cp hh\").iter(4)), part(\"p1\", \"a\"), part(\"p2\", \"b\"), part(\"p3\", \"a\"))"
  let song = @mini.parse_song(song_src).song()
  // Section A starts at song cycle 0 -> local cycle 0 (bd first), local cycle 1 (sd first).
  // Section B starts at song cycle 2 -> local cycle 0 (resets to bd first).
  // Second occurrence of A starts at song cycle 4 -> local cycle 0 (resets to bd first).
  let first_sound_at = cycle => {
    let arc = iter_cycle_span(cycle)
    let out : Array[String] = []
    for entry in song.entries() {
      let entry_span = @pattern.TimeSpan(entry.start(), entry.end_())
      guard entry_span.intersect(arc) is Some(clipped) else { continue }
      let local_arc = @pattern.TimeSpan(
        clipped.begin - entry.start(),
        clipped.end_ - entry.start(),
      )
      let pb = entry.content().playback()
      pb.query_for_entry_into(
        entry.content_entry(),
        local_arc,
        at=entry.placement(),
        onsets_only=true,
        (ev, _, _, _) => iter_sound_name(ev.value),
        out,
      )
    }
    out[0]
  }
  assert_eq(first_sound_at(0), "bd")
  assert_eq(first_sound_at(1), "sd")
  assert_eq(first_sound_at(2), "bd")
  assert_eq(first_sound_at(3), "sd")
  assert_eq(first_sound_at(4), "bd")
  assert_eq(first_sound_at(5), "sd")

  // Live edit: updating iter(4) -> iter(2) via Draft preserves cycle origin at 0
  // (cycle 2 now aligns with shift 0 instead of 2/4).
  let draft = @mini.Draft("s(\"bd sd cp hh\").iter(4)")
  let before_c2 = iter_sixteenths(draft_snapshot(draft), 2)
  assert_eq(before_c2[0], ("cp", 0))
  apply_draft_edits(draft, [
    @mini.TextEdit::TextEdit(from=22, to=23, inserted="2"),
  ])
  let after_c2 = iter_sixteenths(draft_snapshot(draft), 2)
  assert_eq(after_c2[0], ("bd", 0))
}

///|
test ".iter(n) whole vs partitioned playback queries preserve order without duplicate wrap starts" {
  // Note spanning wrap point (bd@3 sd) queried over 4 cycles as whole vs 1/7-cycle chunks.
  let draft = @mini.Draft("s(\"bd@3 sd\").iter(4)")
  let pb = draft_snapshot(draft).playback()
  let placement = @pattern.Placement()

  let collect = arc => {
    let out : Array[(String, @time.Rational, @time.Rational)] = []
    for entry_i in 0..<pb.entries().length() {
      pb.query_tracked_for_entry_into(
        entry_i,
        arc,
        at=placement,
        onsets_only=true,
        (ev, _, _, _) => {
          let w = ev.whole.unwrap()
          (iter_sound_name(ev.value), w.begin, w.end_)
        },
        out,
      )
    }
    out
  }

  let full = collect(
    @pattern.TimeSpan(@time.Rational::from_int(0), @time.Rational::from_int(4)),
  )
  let step = @time.Rational(1L, 7L)
  let mut cursor = @time.Rational::from_int(0)
  let end_ = @time.Rational::from_int(4)
  let partitioned : Array[(String, @time.Rational, @time.Rational)] = []
  while cursor < end_ {
    let next = if cursor + step < end_ { cursor + step } else { end_ }
    partitioned.append(collect(@pattern.TimeSpan(cursor, next)))
    cursor = next
  }
  assert_eq(partitioned, full)
}

///|
test ".iter(n) works in callbacks and accounts for split queries in playback admission" {
  let every_snap = draft_snapshot(
    @mini.Draft("s(\"bd sd cp hh\").every(2, iter(4))"),
  )
  // Cycle 0 is every-active (iter shift 0/4), cycle 2 is every-active (iter shift 2/4 -> cp first),
  // cycle 1 is unaffected (bd first).
  assert_eq(iter_sixteenths(every_snap, 1)[0], ("bd", 0))
  assert_eq(iter_sixteenths(every_snap, 2)[0], ("cp", 0))

  let one_cycle = @pattern.QueryWindow::for_cycles(@time.CycleCount(1))
  assert_true(
    @mini.Draft("s(\"bd sd cp hh\").iter(4)").check_playback_within(one_cycle)
    is Ok(_),
  )
  // Deeply nested iter chains multiply rational denominator magnitude and are
  // rejected before playback rather than expanding n copies.
  assert_true(
    @mini.Draft(
      "s(\"bd sd cp hh\").iter(1000).iter(1000).iter(1000).iter(1000)",
    ).check_playback_within(one_cycle)
    is Err(_),
  )
}
