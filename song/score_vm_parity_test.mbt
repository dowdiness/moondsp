///|
fn canonical_song_event_row(
  whole : @time.Span,
  part : @time.Span,
  value : @score.ScoreEvent,
) -> String {
  let controls = value.controls
    .entries()
    .iter()
    .map(entry => {
      let rounded = (entry.1 * 1.0e9).round() / 1.0e9
      "\{entry.0.name()}=\{rounded}"
    })
    .collect()
  controls.sort()
  "\{whole} \{part} \{value.note.sound.name()}@\{value.note.pitch} \{controls.join(",")}"
}

///|
fn query_song_reference(
  song : @song.Song[@score.Pattern],
  during : @time.Span,
  repeat~ : Bool = false,
) -> Array[String] raise {
  let entries = song.entries_from(@score.Pattern::snapshot)
  let duration = song.duration()
  let first_pass = if repeat { (during.start / duration).floor() } else { 0L }
  let last_pass = if repeat { (during.end / duration).floor() } else { 0L }
  let rows : Array[String] = []
  for pass in first_pass..<=last_pass {
    let pass_offset = @time.Rational::from_int64(pass) * duration
    let pass_span = @time.Span(pass_offset, pass_offset + duration)
    guard pass_span.overlap(during) is Some(clipped_pass) else { continue }
    let local_pass_arc = @time.Span(
      clipped_pass.start - pass_offset,
      clipped_pass.end - pass_offset,
    )
    for entry in entries {
      guard entry.span().overlap(local_pass_arc) is Some(clipped_entry) else {
        continue
      }
      let placement = entry.placement()
      for item in entry.content().query(placement.to_local_time(clipped_entry)) {
        let placed = item.event().placed(placement)
        let whole = placed.whole.unwrap()
        let shifted_whole = @time.Span(
          whole.start + pass_offset,
          whole.end + pass_offset,
        )
        let shifted_part = @time.Span(
          placed.part.start + pass_offset,
          placed.part.end + pass_offset,
        )
        rows.push(
          canonical_song_event_row(shifted_whole, shifted_part, placed.value),
        )
      }
    }
  }
  rows.sort()
  rows
}

///|
fn compile_song_for_vm(
  song : @song.Song[@score.Pattern],
  repeat~ : Bool = false,
) -> @score.ScoreProgram raise {
  let sections : Array[@score.SongSection] = []
  for occurrence in song.occurrences() {
    let section = occurrence.section()
    for layer in section.layers() {
      sections.push(
        @score.SongSection(
          start=occurrence.start(),
          end=occurrence.end(),
          rate=section.rate(),
          pattern=layer.content(),
        ),
      )
    }
  }
  @score.ScoreProgram::compile_song(sections, duration=song.duration(), repeat~)
}

///|
fn assert_song_vm_parity(
  song : @song.Song[@score.Pattern],
  during : @time.Span,
  repeat~ : Bool = false,
) -> Unit raise {
  let expected = query_song_reference(song, during, repeat~)
  let program = compile_song_for_vm(song, repeat~)
  let actual = @score.ScoreVM()
    .events(program, during~)
    .map(ev => canonical_song_event_row(ev.whole, ev.part, ev.value))
  actual.sort()
  assert_eq(actual, expected)
}

///|
fn vm_sid(name : String) -> @identity.SectionId raise {
  @identity.SectionId::from_string(name)
}

///|
fn vm_lid(name : String) -> @identity.SectionLayerId raise {
  @identity.SectionLayerId::from_string(name)
}

///|
fn vm_oid(name : String) -> @identity.OccurrenceId raise {
  @identity.OccurrenceId::from_string(name)
}

///|
test "ScoreVM::compile_song parity: multi-section arrangement with varying rates and fractional spans" {
  let bd = @score.sound("bd")
  let sd = @score.sound("sd", pitch=64.0)
  let hh = @score.sound("hh", pitch=72.0)
  let cp = @score.sound("cp", pitch=67.0)

  let intro = @song.Section(
    id=vm_sid("sec:intro"),
    duration=@time.Rational::from_int(2),
    rate=@pattern.TimeScale(@time.Rational(1L, 1L)),
    layers=[
      @song.SectionLayer(
        id=vm_lid("layer:drums"),
        content=@score.sequence([bd, sd]).gain(0.8),
      ),
    ],
  )
  let verse = @song.Section(
    id=vm_sid("sec:verse"),
    duration=@time.Rational::from_int(3),
    rate=@pattern.TimeScale(@time.Rational(3L, 2L)),
    layers=[
      @song.SectionLayer(
        id=vm_lid("layer:kit"),
        content=@score.sequence([bd, hh, sd, hh]).pan(-0.25),
      ),
      @song.SectionLayer(
        id=vm_lid("layer:clap"),
        content=@score.sequence([@score.rest(), cp]).reverse().gain(0.6),
      ),
    ],
  )
  let bridge = @song.Section(
    id=vm_sid("sec:bridge"),
    duration=@time.Rational::from_int(2),
    rate=@pattern.TimeScale(@time.Rational(1L, 2L)),
    layers=[
      @song.SectionLayer(
        id=vm_lid("layer:lead"),
        content=@score.sequence([bd, sd, cp]).fast(2).pan(0.5),
      ),
    ],
  )

  let song = @song.arrange([intro, verse, bridge])

  assert_song_vm_parity(song, @time.Span::cycles(0, 7))
  // Partial spans straddling section boundaries
  assert_song_vm_parity(
    song,
    @time.Span(@time.Rational(3L, 2L), @time.Rational(7L, 2L)),
  )
  assert_song_vm_parity(
    song,
    @time.Span(@time.Rational(17L, 4L), @time.Rational(25L, 4L)),
  )
  // Query past song end (non-repeating must be silent past duration)
  assert_song_vm_parity(song, @time.Span::cycles(5, 10))
}

///|
test "ScoreVM::compile_song parity: explicit gaps, overlapping sections, and solo" {
  let bd = @score.sound("bd")
  let sd = @score.sound("sd", pitch=62.0)
  let hh = @score.sound("hh", pitch=70.0)

  let sec_a = @song.Section(
    id=vm_sid("sec:a"),
    duration=@time.Rational::from_int(2),
    rate=@pattern.TimeScale(@time.Rational(2L, 1L)),
    layers=[
      @song.SectionLayer(
        id=vm_lid("layer:a"),
        content=@score.sequence([bd, sd]).gain(0.75),
      ),
    ],
  )
  let sec_b = @song.Section(
    id=vm_sid("sec:b"),
    duration=@time.Rational::from_int(2),
    rate=@pattern.TimeScale(@time.Rational(1L, 1L)),
    layers=[
      @song.SectionLayer(
        id=vm_lid("layer:b"),
        content=@score.sequence([hh, bd, hh]).pan(0.4),
      ),
    ],
  )

  // Gap at [0, 1) and [3, 4), plus overlap at [4, 5)
  let song = @song.Song(parts=[
    @song.SongPart::at(
      id=vm_oid("occ:a1"),
      start=@time.Rational::from_int(1),
      section=sec_a,
    ),
    @song.SongPart::at(
      id=vm_oid("occ:b1"),
      start=@time.Rational::from_int(4),
      section=sec_b,
    ),
    @song.SongPart::at(
      id=vm_oid("occ:a2"),
      start=@time.Rational::from_int(4),
      section=sec_a,
    ),
  ])

  assert_song_vm_parity(song, @time.Span::cycles(0, 7))
  assert_song_vm_parity(
    song,
    @time.Span(@time.Rational(1L, 2L), @time.Rational(9L, 2L)),
  )

  // Solo keeps full song duration and placement offset
  let soloed = song.solo(vm_oid("occ:b1")).unwrap()
  assert_song_vm_parity(soloed, @time.Span::cycles(0, 7))
  assert_song_vm_parity(soloed, @time.Span::cycles(0, 14), repeat=true)
}

///|
test "ScoreVM::compile_song parity: RepeatingSong across multiple passes and gaps" {
  let bd = @score.sound("bd")
  let sd = @score.sound("sd", pitch=65.0)
  let hh = @score.sound("hh", pitch=74.0)

  let sec_a = @song.Section(
    id=vm_sid("sec:rep_a"),
    duration=@time.Rational(3L, 2L),
    rate=@pattern.TimeScale(@time.Rational(2L, 1L)),
    layers=[
      @song.SectionLayer(
        id=vm_lid("layer:rep_a"),
        content=@score.sequence([bd, hh, sd]).gain(0.9),
      ),
    ],
  )
  let sec_b = @song.Section(
    id=vm_sid("sec:rep_b"),
    duration=@time.Rational::from_int(2),
    rate=@pattern.TimeScale(@time.Rational(1L, 1L)),
    layers=[
      @song.SectionLayer(
        id=vm_lid("layer:rep_b"),
        content=@score.stack([bd, @score.sequence([hh, sd]).slow(2)]).pan(-0.5),
      ),
    ],
  )

  // Total duration = 4 (gap at [3/2, 2))
  let song = @song.Song(parts=[
    @song.SongPart(id=vm_oid("occ:rep_a"), section=sec_a),
    @song.SongPart::at(
      id=vm_oid("occ:rep_b"),
      start=@time.Rational::from_int(2),
      section=sec_b,
    ),
  ])

  // Repeat across 3 passes, including fractional boundaries
  assert_song_vm_parity(song, @time.Span::cycles(0, 12), repeat=true)
  assert_song_vm_parity(
    song,
    @time.Span(@time.Rational(7L, 4L), @time.Rational(37L, 4L)),
    repeat=true,
  )
}
