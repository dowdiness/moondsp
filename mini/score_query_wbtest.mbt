///|
let no_effects : @compiled.WrittenEffects = { written: [], sections: [], }

///|
fn blank_score_info() -> ScoreInfo {
  {
    layout: Loop,
    bpm: 120.0,
    delay: DelayConfig::default(),
    master: MasterConfig::default(),
    outline: [],
    sources: Composed([]),
    warnings: [],
  }
}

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
  let job = score_job(Resolve(input), input.catalog, window, hz, pools, target~)
  for result = job.advance() {
    if result is Some(score) {
      break score
    }
    continue job.advance()
  }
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
fn row_note(e : @build.FoundNote, w : FixedArray[Int32]) -> @palette.Note {
  let p = @build.note_written_as(e)
  let pitch = match w[p] {
    @build.TAG_NOTE => read_serial(w, p + 5).reinterpret_as_double()
    @build.TAG_CHORD => w[p + 5 + @build.note_tone(e)].to_double()
    _ => abort("not a sounding row")
  }
  let chooser = @build.note_played_by(e).unwrap_or(p)
  @palette.Note(@palette.Catalog::standard().sound_at(w[chooser + 4]), pitch~)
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
  program : @score.ScoreProgram,
  lo : @time.Rational,
  hi : @time.Rational,
) -> Unit raise {
  let w = score.words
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
      let pool = match note.sound.kind {
        Instrument => INSTRUMENT_BASE + note.sound.slot
        Sample => 0
      }
      @read.follow_note(binding, q, i, score_controls)
      assert_true(
        @read.follower_reads(binding) <=
        @read.most_follower_reads(score.program, pool),
      )
      let atom_serial = read_serial(
        w,
        @build.note_written_as(e) + 4 + w[@build.note_written_as(e) + 2],
      )
      let refs : Array[(Int64, Int64, Int64)] = []
      for reference in @build.note_references(e).rev() {
        let pos = reference + 5
        refs.push(
          (
            read_serial(w, pos),
            read_serial(w, pos + 2),
            read_serial(w, pos + 4),
          ),
        )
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
  let vm = @score.ScoreVM()
  let expected_events = vm.events(program, during=@time.Span(lo, hi))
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
  let w = score.words
  fn check(
    i : Int32,
    prog : @score.ScoreProgram,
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
      let prog = @score.ScoreProgram::compile_expr(
        expr,
        anchors?=parsed.anchors,
      )
      check(0, prog, one_cycle)
    }
    Arrangement(song, _) =>
      for i, occ in song.occurrences() {
        let section = occ.section
        let prog = @score.ScoreProgram::compile_expr(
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
  assert_eq(@read.word_count(score.program), w.length())
  assert_true(w.length() <= @build.PROGRAM_WORDS)
  score
}

///|
test "packed queries preserve ordered events, origins, providers and retrigger onsets" {
  for
    text in [
      "let a=note(\"[60 ~ 62]*3 65@2,67\");let b=a.s(\"bass ~ piano_c4\");stack(b,b.slow(2)).rev().gain(sine)",
      "s(\"bd sd cp hh\").every(2,rev()).iter(4)", "note(\"C4\").ply(3).s(\"bass pad piano_c4\").jux(iter(3))",
      "s(\"piano_c4\").slice(8,\"0 ~ 3\").every(4,ply(2))", "s(\"piano_c4\").ply(3).rev().slice(8,\"0 2 3\")",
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
      let prog = input.compile_program()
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
    let prog = input.compile_program()
    let score = finish_score(input, window~)
    for lo in [@time.Rational(0L, 1L), @time.Rational(1L, 7L)] {
      check_window(q, score, 0, prog, lo, lo + one_cycle)
    }
  }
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
  let prog = input.compile_program()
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
  for depth in [63, 64, 65] {
    let n = depth - 3
    let chain = Array::makei(n, i => "let a\{i+1}=a\{i};").join("")
    let input = PlaybackInput::text("let a0=note(\"60\");\{chain}a\{n}")
    let result = Ok(finish_score(input)) catch { e => Err(e) }
    if depth > 64 {
      assert_true(result is Err(OverLimit(Nesting(64))))
    } else {
      let s = result.unwrap()
      let q = @build.query_buffer()
      query_window(q, s, 0, 0, @time.Rational::from_int(0), s.window.span)
      assert_eq(@build.deepest_visit(q), depth)
      assert_eq(@build.deepest_visit(q), s.cost.depth)
    }
  }
  let rev = "note(\"60\")" + Array::make(31, ".rev()").join("")
  let max = finish_score(PlaybackInput::text(rev))
  assert_eq(max.cost.depth, 64)
  let failed = Ok(finish_score(PlaybackInput::text(rev + ".rev()"))) catch {
    e => Err(e)
  }
  assert_true(failed is Err(OverLimit(Nesting(_))))
}

///|
test "sealing depends only on the input and window, even after a cancelled dirty write" {
  let text = "song(section(\"a\",1,note(\"60 62\").rev()),part(\"x\",\"a\"),part(\"y\",\"a\")).repeat()"
  let input = PlaybackInput::text(text)
  let original = finish_score(input)
  @qc.quick_check_fn_error(
    fn(pair : (Byte, Byte)) raise {
      let batch = 1 + pair.0.to_int() % 5
      let stop = pair.1.to_int() % 7
      let old = compile_score(
        input,
        calibrated_window(),
        48000,
        uniform_pools(),
      )
      for _ in 0..<stop {
        guard old.advance() is None else { return false }
      }
      let job : ScoreJob = {
        stage: Resolve(input),
        catalog: old.catalog,
        window: calibrated_window(),
        ticks: old.ticks,
        pools: old.pools,
        buffer: old.buffer,
        target: LivePlayback,
      }
      for round = 0; round < 8; round = round + 1 {
        for _ in 0..<batch {
          if job.advance() is Some(score) {
            job.buffer.fill(-1)
            return score.words == original.words &&
              score.comparison == original.comparison &&
              job.stage is Finished
          }
        }
      }
      false
    },
    max_success=40,
  )
}

///|
test "the final pool word must fit even when reusing a dirty writer" {
  let score = finish_score(PlaybackInput::text("note(\"60\").gain(ramp)"))
  let words = FixedArray::make(@build.PROGRAM_WORDS, -1)
  let prefix = @read.playable_words(score.program)
  for i in 0..<prefix {
    words[i] = score.words[i]
  }
  for delta in [0, 1, -1] {
    let used = @build.PROGRAM_WORDS - 13 - pool_count + delta
    words[used - 1] = score.words[prefix - 1]
    let audit : ScoreAudit = {
      catalog: @palette.Catalog::standard(),
      analyzer: cost_analyzer(words),
      at: 17,
      used,
      parts: [],
      comparison: 0,
      info: blank_score_info(),
      member_origins: [],
      effects: no_effects,
    }
    assert_true(audit.measure(score.window, score.ticks, LivePlayback))
    let result = Ok(
      audit.seal(
        score.window,
        score.ticks,
        uniform_pools(keys=[Gain]),
        LivePlayback,
      ),
    ) catch {
      e => Err(e)
    }
    if delta > 0 {
      assert_true(result is Err(OverLimit(Exhausted(CompiledSize, 17))))
    } else {
      let finished = result.unwrap()
      assert_eq(
        @read.word_count(finished.program),
        @build.PROGRAM_WORDS + delta,
      )
      assert_eq(@read.most_follower_reads(finished.program, pool_count - 1), 0)
    }
  }
}

///|
test "separate image, comparison, window and event limits are inclusive" {
  let input = PlaybackInput::text("note(\"60\").fast(255)")
  let wide = @pattern.QueryWindow::from_span(one_cycle).unwrap()
  let score = finish_score(input, window=wide)
  assert_eq(score.cost.notes, 256)
  for delta in [-1, 0, 1] {
    let writer : ScoreWriter = {
      words: FixedArray::make(@read.playable_words(score.program) + delta, -1),
      used: 0,
    }
    let result = Ok(writer.write_layout(input.resolve())) catch { e => Err(e) }
    assert_eq(result is Ok(_), delta >= 0)
    let audit : ScoreAudit = {
      catalog: @palette.Catalog::standard(),
      analyzer: cost_analyzer(score.words),
      at: 12,
      used: @read.playable_words(score.program),
      parts: [],
      comparison: SCORE_COMPARE_WORDS - 7,
      info: blank_score_info(),
      member_origins: [],
      effects: no_effects,
    }
    let fit = Ok(audit.compare_words(7 + delta)) catch { e => Err(e) }
    assert_eq(fit is Ok(_), delta <= 0)
    let candidate = PlaybackInput::text("note(\"60\").fast(\{255+delta})")
    let accepted = Ok(finish_score(candidate, window=wide)) catch {
      e => Err(e)
    }
    assert_eq(accepted is Ok(_), delta <= 0)
    assert_true(finish_score(candidate).cost.notes < 256)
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
test "query budgets saturate independently before multiplication can wrap" {
  let score = finish_score(PlaybackInput::text("note(\"60\")"))
  for delta in [-1, 0, 1] {
    for
      cost in [
        {
          ..empty_cost,
          node_visits: @build.Amount::fixed(@build.Cost(3500 + delta)),
        },
        {
          ..empty_cost,
          note_visits: @build.Amount::fixed(@build.Cost(3500 + delta)),
        },
        {
          ..empty_cost,
          notes_made: @build.Amount::fixed(@build.Cost(512 + delta)),
        },
        {
          ..empty_cost,
          reads: @build.Amount::fixed(@build.Cost(8192 + delta)),
        },
      ] {
      let audit : ScoreAudit = {
        catalog: @palette.Catalog::standard(),
        analyzer: cost_analyzer(score.words),
        at: 0,
        parts: [],
        used: @read.playable_words(score.program),
        comparison: 0,
        info: blank_score_info(),
        member_origins: [],
        effects: no_effects,
      }
      assert_true(audit.measure(score.window, score.ticks, LivePlayback))
      audit.parts[0] = cost
      let accepted = Ok(
        audit.seal(score.window, score.ticks, uniform_pools(), LivePlayback),
      ) catch {
        e => Err(e)
      }
      assert_eq(accepted is Ok(_), delta <= 0)
      let cap = COST_LIMIT
      let large = cost.map(amount => amount.times(@build.Cost(cap)))
      let larger = large.map(amount => amount.times(@build.Cost(cap)))
      let spent = cost.map(amount => {
        if amount.count > @build.Cost(0) {
          cap
        } else {
          0
        }
      })
      for c in [large, larger, large + cost] {
        assert_eq(c.node_visits.count.0, spent.node_visits)
        assert_eq(c.note_visits.count.0, spent.note_visits)
        assert_eq(c.notes_made.count.0, spent.notes_made)
        assert_eq(c.reads.count.0, spent.reads)
      }
    }
  }
}

///|
test "an export over the counting cap keeps its verdict and its image" {
  // Admission counts to 16385, below the export work limit of 65536. Exact
  // diagnostic totals must not start refusing what an export accepts today.
  let score = finish_score(PlaybackInput::text("note(\"60\")"))
  for
    cost in [
      { ..empty_cost, node_visits: @build.Amount::fixed(@build.Cost(3500)), },
      { ..empty_cost, note_visits: @build.Amount::fixed(@build.Cost(3500)), },
    ] {
    let audit : ScoreAudit = {
      catalog: @palette.Catalog::standard(),
      analyzer: cost_analyzer(score.words),
      at: 0,
      parts: [cost.map(amount => amount.times(@build.Cost(20)))],
      used: @read.playable_words(score.program),
      comparison: 0,
      info: blank_score_info(),
      member_origins: [],
      effects: no_effects,
    }
    let compiled = audit.seal(
      score.window,
      score.ticks,
      uniform_pools(),
      OfflineExport(until=one_cycle),
    )
    let cap = CONSTRUCTION_LIMIT + 1
    assert_eq(
      compiled.cost.node_visits,
      if cost.node_visits.count > @build.Cost(0) {
        cap
      } else {
        0
      },
    )
    assert_eq(
      compiled.cost.note_visits,
      if cost.note_visits.count > @build.Cost(0) {
        cap
      } else {
        0
      },
    )
    let at = audit.used + 6
    assert_eq(compiled.words[at], compiled.cost.node_visits)
    assert_eq(compiled.words[at + 1], compiled.cost.note_visits)
  }
}

///|
test "a saturated cost is refused as an overflow, not as a measured total" {
  let score = finish_score(PlaybackInput::text("note(\"60\")"))
  let audit : ScoreAudit = {
    catalog: @palette.Catalog::standard(),
    analyzer: cost_analyzer(score.words),
    at: 0,
    parts: [
      { ..empty_cost, reads: @build.Amount::fixed(@build.Cost(8193)), }.map(amount => {
        amount.times(@build.Cost(COST_LIMIT))
      }),
    ],
    used: @read.playable_words(score.program),
    comparison: 0,
    info: blank_score_info(),
    member_origins: [],
    effects: no_effects,
  }
  let outcome = Ok(
    audit.seal(score.window, score.ticks, uniform_pools(), LivePlayback),
  ) catch {
    e => Err(e)
  }
  guard outcome is Err(OverLimit(Budget(detail))) else {
    fail("expected a playback budget refusal")
  }
  assert_eq(detail.usage, Overflow)
  assert_true(detail.to_string().contains("(overflow, limit 8192)"))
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
