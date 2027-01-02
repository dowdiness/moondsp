///|
fn uniform_pools(
  keys~ : ReadOnlyArray[@control.Control] = ReadOnlyArray::from_array(
    score_controls[:],
  ),
  max_voices~ : Int32 = 1,
) -> ReadOnlyArray[@compiled.PoolProfile] {
  ReadOnlyArray::from_array(
    [
      for _ in 0..<pool_count => {
        @compiled.PoolProfile(keys~, max_voices~, has_body=false)
      }
    ],
  )
}

///|
fn finish_score(
  input : PlaybackInput,
  window~ : @pattern.QueryWindow = calibrated_window(),
  hz~ : Int32 = 48000,
  keys~ : FixedArray[ReadOnlyArray[@control.Control]] = FixedArray::make(
    pool_count, score_controls,
  ),
  target~ : CompileTarget = LivePlayback,
) -> CompiledScore raise SourceProblem {
  let pools = ReadOnlyArray::from_array(
    [
      for ks in keys => {
        @compiled.PoolProfile(keys=ks, max_voices=1, has_body=false)
      }
    ],
  )
  let song = input.to_song()
  compile_song_for_test(song, window, hz, pools, target~)
}

///|
fn query_window(
  query : @build.ScoreQuery,
  score : CompiledScore,
  part : Int32,
  index : Int32,
  lo : @time.Rational,
  hi : @time.Rational,
) -> Unit {
  let a = @build.position(lo.numerator, lo.denominator)
  let b = @build.position(hi.numerator, hi.denominator)
  @fixture.find_member_notes(
    query,
    @build.part_content(score.program, part),
    index,
    a,
    b,
    0L,
  )
}

///|
fn row_note(e : @build.FoundNote, image : @layout.ScoreImage) -> @palette.Note {
  let node = @build.note_written_as(e)
  let pitch = match node.operation(image) {
    Note => node.pitch(image)
    Chord => node.chord_pitch(image, @build.note_tone(e))
    _ => abort("not a sounding row")
  }
  let chooser = @build.note_played_by(e).unwrap_or(node)
  let sound = @palette.Catalog::standard().sound_at(chooser.sound(image))
  @palette.Note(sound, pitch~)
}

///|
#derive(Eq, Debug)
priv struct QueryRowSnapshot {
  whole_start : (Int64, Int64, Int64)
  whole_end : (Int64, Int64, Int64)
  part_start : (Int64, Int64, Int64)
  part_end : (Int64, Int64, Int64)
  note : @palette.Note
  atom_serial : Int64
  refs : Array[(Int64, Int64, Int64)]
  controls : Array[Double?]
}

///|
fn rational_components(t : @time.Rational) -> (Int64, Int64, Int64) {
  (
    t.floor(),
    t.numerator % t.denominator +
    (if t.numerator % t.denominator < 0L { t.denominator } else { 0L }),
    t.denominator,
  )
}

///|
fn compare_components(
  a : (Int64, Int64, Int64),
  b : (Int64, Int64, Int64),
) -> Int32 {
  let c0 = Compare::compare(a.0, b.0)
  if c0 != 0 {
    return c0
  }
  // Compare fractional parts a.1/a.2 vs b.1/b.2 via Rational.
  Compare::compare(@time.Rational(a.1, a.2), @time.Rational(b.1, b.2))
}

///|
fn compare_row_snapshots(a : QueryRowSnapshot, b : QueryRowSnapshot) -> Int32 {
  let c1 = compare_components(a.part_start, b.part_start)
  if c1 != 0 {
    return c1
  }
  let c2 = compare_components(a.part_end, b.part_end)
  if c2 != 0 {
    return c2
  }
  let c3 = compare_components(a.whole_start, b.whole_start)
  if c3 != 0 {
    return c3
  }
  let c4 = compare_components(a.whole_end, b.whole_end)
  if c4 != 0 {
    return c4
  }
  let c5 = Compare::compare(a.atom_serial, b.atom_serial)
  if c5 != 0 {
    return c5
  }
  let c6 = Compare::compare(a.note.pitch, b.note.pitch)
  if c6 != 0 {
    return c6
  }
  let c7 = Compare::compare(a.note.sound.slot, b.note.sound.slot)
  if c7 != 0 {
    return c7
  }
  let c8 = Compare::compare(a.refs.length(), b.refs.length())
  if c8 != 0 {
    return c8
  }
  // The two sides of `.jux` can differ in pan alone.
  Compare::compare(a.controls, b.controls)
}

///|
fn check_window(
  q : @build.ScoreQuery,
  score : CompiledScore,
  part : Int32,
  program : @score.ScoreReader,
  lo : @time.Rational,
  hi : @time.Rational,
) -> Unit raise {
  let w = @layout.ScoreImage(score.words)
  let reader = @build.control_reader()
  let binding = @read.follower()
  let member_count = @read.member_count(
    @build.part_content(score.program, part),
  )
  let mut calls = 0
  let mut passes = 0
  let mut events = 0
  let mut emitted = 0
  let actual_rows : Array[QueryRowSnapshot] = []
  for index in 0..<member_count {
    query_window(q, score, part, index, lo, hi)
    calls += @build.node_visits(q)
    passes += @build.note_visits(q)
    emitted += @build.notes_made(q)
    events += @build.note_count(q)
    assert_true(@build.deepest_visit(q) <= score.cost.depth)
    for i in 0..<@build.note_count(q) {
      let e = @build.note(q, i)
      let note = row_note(e, w)
      let pool = note.sound.pool()
      @read.follow_note(binding, q, i, score_controls)
      assert_true(
        @read.follower_reads(binding) <=
        @read.most_follower_reads(score.program, pool),
      )
      let atom_serial = @build.note_written_as(e).source_atom(w)
      let refs : Array[(Int64, Int64, Int64)] = []
      for reference in @build.note_references(e).rev() {
        let serial = i => reference.reference_serial(w, i)
        refs.push((serial(0), serial(1), serial(2)))
      }
      let onset_controls = @read.Controls()
      onset_controls.read_onset(reader, q, i)
      let controls : Array[Double?] = [
        for key in score_controls => onset_controls[key].get()
      ]
      actual_rows.push({
        whole_start: @build.components(@build.note_starts(e)),
        whole_end: @build.components(@build.note_ends(e)),
        part_start: @build.components(@build.note_seen_from(e)),
        part_end: @build.components(@build.note_seen_until(e)),
        note,
        atom_serial,
        refs,
        controls,
      })
    }
  }
  let expected_events = program.events(during=@time.Span(lo, hi))
  let expected_rows : Array[QueryRowSnapshot] = []
  for item in expected_events {
    let refs : Array[(Int64, Int64, Int64)] = []
    for r in item.references {
      match r.binding {
        Some(b) =>
          refs.push((b.reference.serial, b.binding.serial, b.definition.serial))
        None => ()
      }
    }
    let controls : Array[Double?] = [
      for key in score_controls => item.value.controls.get(key)
    ]
    expected_rows.push({
      whole_start: rational_components(item.whole.start),
      whole_end: rational_components(item.whole.end),
      part_start: rational_components(item.part.start),
      part_end: rational_components(item.part.end),
      note: item.value.note,
      atom_serial: item.atom.unwrap().serial,
      refs,
      controls,
    })
  }
  actual_rows.sort_by(compare_row_snapshots)
  expected_rows.sort_by(compare_row_snapshots)
  assert_eq(
    actual_rows.length(),
    expected_rows.length(),
    msg="part \{part} at \{lo}",
  )
  for i in 0..<actual_rows.length() {
    assert_eq(
      actual_rows[i],
      expected_rows[i],
      msg="part \{part} row \{i} at \{lo}",
    )
  }
  assert_true(
    calls <= score.cost.node_visits &&
    passes <= score.cost.note_visits &&
    events <= score.cost.notes &&
    emitted <= score.cost.notes_made,
  )
  assert_true(@build.control_visits(reader) <= score.cost.reads)
}

///|
fn check_program(text : String) -> CompiledScore raise {
  let input = PlaybackInput::text(text)
  let score = finish_score(input)
  let q = @build.query_buffer()
  let w = @layout.ScoreImage(score.words)
  fn check(
    i : Int32,
    prog : @score.ScoreReader,
    rate : @time.Rational,
  ) -> Unit raise {
    for
      n in [
        -121L, -1L, 0L, 1L, 19L, 39L, 59L, 83L, 119L, 240L, 359L, 480L, 120000001L,
      ] {
      let start = @time.Rational(n, 120L) * rate
      check_window(q, score, i, prog, start, start + score.window.span * rate)
    }
  }
  let parsed = parse_source(text, origins=input.sources, catalog=input.catalog)
  match parsed.body() {
    Pattern(expr) => {
      let prog = @score.ScoreReader::of_expr(expr, anchors?=parsed.anchors)
      check(0, prog, one_cycle)
    }
    Arrangement(song, _) =>
      for i, occ in song.occurrences() {
        let section = occ.section
        let prog = @score.ScoreReader::of_expr(
          section.layers()[0].content,
          anchors?=parsed.anchors,
        )
        check(i, prog, section.rate().factor)
      }
  }
  assert_true(
    score.comparison <= SCORE_COMPARE_WORDS &&
    @read.playable_words(score.program) <= SCORE_WORDS,
  )
  assert_eq(@read.word_count(score.program), w.0.length())
  assert_true(w.0.length() <= @build.PROGRAM_WORDS)
  score
}

///|
test "packed queries preserve ordered events, origins, providers and retrigger onsets" {
  for
    text in [
      "let a=note(\"[60 ~ 62]*3 65@2,67\");let b=a.s(\"bass ~ piano_c4\");stack(b,b.slow(2)).rev().gain(sine)",
      "s(\"bd sd cp hh\").every(2,rev()).iter(4)", "note(\"C4\").ply(3).s(\"bass pad piano_c4\").jux(iter(3))",
      "s(\"piano_c4\").slice(8,\"0 ~ 3\").every(4,ply(2))", "s(\"piano_c4\").ply(3).rev().slice(8,\"0 2 3\")",
      "s(\"piano_c4\").slice(4,\"0 1 2 3\").struct(\"t ~ t -\")", "note(\"C4 E4 G4\").struct(\"t(3,8)\").every(2,ply(2))",
      "s(\"bd sd\").iter(3).ply(3).degradeBy(0.5)", "song(section(\"a\",3,note(\"C4 E4\").iter(3).ply(2)),part(\"p\",\"a\"),part(\"q\",\"a\")).repeat()",
      "stack(silence(),chord(\"C G7\").jux(rev()),chord(\"C\"),s(\"bd hh\").pan(-0.5))",
      "s(\"ping burst,hh\").rev().slice(8,\"0 1 7 2\").gain(0.5)", "note(\"60? 62(3,8,1) ~ 64@3\").degradeBy(0.3).every(3,rev()).fast(3)",
      "note(\"60 61\").s(\"bass,~ pad\").jux(fast(2)).pan(saw).gain(\"1 ~\")", "song(section(\"a\",1,note(\"60 64\")),part(\"z\",\"a\"),part(\"x\",\"a\")).repeat()",
      "silence()",
    ] {
    ignore(check_program(text))
  }
}

///|
test "rotation and subdivision preserve whole events across arbitrary cuts" {
  let q = @build.query_buffer()
  @qc.quick_check_fn_error(
    fn(v : (Byte, Byte, Byte, Byte)) raise {
      let n = 2 + v.0.to_int() % 7
      let m = 2 + v.1.to_int() % 7
      let lo = @time.Rational(v.2.to_int64() - 100L, 13L)
      let input = PlaybackInput::text(
        "let x=note(\"C4@3 D4\");x.slow(2).iter(\{n}).ply(\{m}).rev()",
      )
      let s = finish_score(input)
      let prog = input.reader()
      let span = s.window.span
      let cut = lo + span * @time.Rational(v.3.to_int64() + 1L, 257L)
      check_window(q, s, 0, prog, lo, lo + span)
      check_window(q, s, 0, prog, lo, cut)
      check_window(q, s, 0, prog, cut, lo + span)
      true
    },
    max_success=100,
  )
}

///|
test "backward subdivision preserves simultaneous rows, references and point selections" {
  let q = @build.query_buffer()
  let window = @pattern.QueryWindow::for_cycles(@time.CycleCount(1))
  for
    text in [
      "let x=chord(\"Cm7\");let y=x;y.every(2,rev()).ply(8)",
      "note(\"60\").s(\"bass,pad\")" + Array::make(7, ".ply(2)").join(""),
      "note(\"60\").ply(3).s(\"bass pad piano_c4\")",
      "s(\"piano_c4\").ply(3).rev().slice(8,\"0 2 3\")",
    ] {
    let input = PlaybackInput::text(text)
    let prog = input.reader()
    let score = finish_score(input, window~)
    for lo in [@time.Rational(0L, 1L), @time.Rational(1L, 7L)] {
      check_window(q, score, 0, prog, lo, lo + one_cycle)
    }
  }
}

///|
test "a struck note keeps its slice while another pattern of an every plays" {
  for
    text in [
      "s(\"piano_c4\").slice(4,\"3\").every(2,rev()).struct(\"t/2\").rev()", "s(\"ping(3,8)\").every(3,slice(4,\"3 1\")).loopCycle(2,3).struct(\"t/3 t\")",
    ] {
    ignore(check_program(text))
  }
}

///|
test "property: a player finds the events that a reader tells" {
  let mut compared = 0
  @qc.quick_check_fn_error(
    fn(case : ParityPatternCase) raise {
      let source = case.to_source()
      // A player has limits that a reader does not have.
      let is_playable = try finish_score(PlaybackInput::text(source)) catch {
        OverLimit(_) => false
        problem => raise problem
      } noraise {
        _ => true
      }
      if is_playable {
        ignore(check_program(source))
        compared += 1
      }
      true |> @qc.counterexample(source)
    },
    max_success=200,
  )
  assert_true(compared >= 150)
}

///|
test "slice replaces inner boundaries and an outer bus can still override them" {
  ignore(
    check_program(
      "s(\"ping\").begin(0.9).end(0.95).slice(4,\"0 2\").begin(\"~ 0.75\")",
    ),
  )
}

///|
test "partitioned windows at 3x preserve integer draws and 120 exact subdivisions" {
  let notes = Array::makei(120, i => "\{30+i%60}?").join(" ")
  let input = PlaybackInput::text("note(\"\{notes}\").fast(3).gain(saw)")
  let score = finish_score(input)
  let prog = input.reader()
  let q = @build.query_buffer()
  @qc.quick_check_fn_error(
    fn(data : (UInt32, Byte, Byte)) raise {
      let cycle = data.0.reinterpret_as_int().to_int64() % 100080000L
      let start = @time.Rational(cycle * 360L + data.1.to_int64(), 360L)
      let cut = start + @time.Rational(1L + data.2.to_int64() % 30L, 720L)
      let end = start + score.window.span
      check_window(q, score, 0, prog, start, end)
      check_window(q, score, 0, prog, start, cut)
      check_window(q, score, 0, prog, cut, end)
      true
    },
    max_success=60,
  )
}

///|
test "depth is the maximum simultaneous evaluator path, including mapped calls" {
  for depth in [255, 256, 257] {
    let n = depth - 3
    let chain = Array::makei(n, i => "let a\{i+1}=a\{i};").join("")
    let input = PlaybackInput::text("let a0=note(\"60\");\{chain}a\{n}")
    let result = Ok(finish_score(input)) catch { e => Err(e) }
    if depth > 256 {
      assert_true(result is Err(OverLimit(Nesting(256))))
    } else {
      let s = result.unwrap()
      let q = @build.query_buffer()
      query_window(q, s, 0, 0, @time.Rational::from_int(0), s.window.span)
      assert_eq(@build.deepest_visit(q), depth)
      assert_eq(@build.deepest_visit(q), s.cost.depth)
    }
  }
  let rev = "note(\"60\")" + Array::make(127, ".rev()").join("")
  let max = finish_score(PlaybackInput::text(rev))
  assert_eq(max.cost.depth, 256)
  let failed = Ok(finish_score(PlaybackInput::text(rev + ".rev()"))) catch {
    e => Err(e)
  }
  assert_true(failed is Err(OverLimit(Nesting(_))))
}

///|
test "separate image, comparison, window and event limits are inclusive" {
  let input = PlaybackInput::text("note(\"60\").fast(2047)")
  let wide = @pattern.QueryWindow::from_span(one_cycle).unwrap()
  let score = finish_score(input, window=wide)
  assert_eq(score.cost.notes, 2048)
  for delta in [-1, 0, 1] {
    let writer : ScoreWriter = {
      words: FixedArray::make(@read.playable_words(score.program) + delta, -1),
      used: 0,
    }
    let result = Ok(writer.write_layout(input.resolve())) catch { e => Err(e) }
    assert_eq(result is Ok(_), delta >= 0)
    let candidate = PlaybackInput::text("note(\"60\").fast(\{2047+delta})")
    let accepted = Ok(finish_score(candidate, window=wide)) catch {
      e => Err(e)
    }
    assert_eq(accepted is Ok(_), delta <= 0)
    assert_true(finish_score(candidate).cost.notes < 2048)
  }
}

///|
test "repeating windows charge the last and first occurrences together" {
  let body = "song(section(\"a\",1,note(\"60,62\")),section(\"b\",1,silence()),part(\"x\",\"a\"),part(\"y\",\"b\"),part(\"z\",\"a\"))"
  let once = finish_score(PlaybackInput::text(body))
  let looping = finish_score(PlaybackInput::text(body + ".repeat()"))
  assert_eq(once.cost.notes, 4)
  assert_eq(looping.cost.notes, 8)
  let wide = @pattern.QueryWindow::from_span(@time.Rational::from_int(6)).unwrap()
  let repeated = finish_score(
    PlaybackInput::text(body + ".repeat()"),
    window=wide,
  )
  // Four full sounding sections and one split section, never two splits. Two
  // notes sound together for at most six cycles, and each of the five clips
  // both of its notes at both ends.
  assert_eq(repeated.cost.notes, 2 * 6 + 5 * 2 * 2)
}

///|
/// Why exact totals cannot change a verdict: capping every step, as admission
/// used to, and capping only the result give the same figure.
test "prop: capping a cost commutes with adding, scaling and choosing" {
  let near = @cqc.one_of([
    @cqc.int_range(0, 5, inclusive=false),
    @cqc.int_range(16380, 16390, inclusive=false),
    @cqc.int_range(0, COST_LIMIT, inclusive=true),
  ])
  @qc.quick_check(
    @qc.forall(near.zip(near), pair => {
      let (a, b) = pair
      let (x, y) = (@build.Cost(a), @build.Cost(b))
      let (p, q) = (
        @build.Cost(x.admitted(CONSTRUCTION_LIMIT)),
        @build.Cost(y.admitted(CONSTRUCTION_LIMIT)),
      )
      (x + y).admitted(CONSTRUCTION_LIMIT) ==
      (p + q).admitted(CONSTRUCTION_LIMIT) &&
      (x * y).admitted(CONSTRUCTION_LIMIT) ==
      (p * q).admitted(CONSTRUCTION_LIMIT) &&
      x.min(y).admitted(CONSTRUCTION_LIMIT) ==
      p.min(q).admitted(CONSTRUCTION_LIMIT) &&
      x.max(y).admitted(CONSTRUCTION_LIMIT) ==
      p.max(q).admitted(CONSTRUCTION_LIMIT)
    }),
    max_success=1000,
  )
}
