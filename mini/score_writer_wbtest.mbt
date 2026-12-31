///|
test "link capacity counts a shared literal once and each ordered reference separately" {
  @qc.quick_check_fn_error(
    fn(pair : (Byte, Byte)) raise {
      let n = 1 + pair.0.to_int() % 32
      let k = 2 + pair.1.to_int() % 15
      let notes = Array::make(n, "60").join(" ")
      let refs = Array::make(k, "a").join(",")
      let prefix = "/* 🎵 */let unused=s(\"bd\");let a=note(\"\{notes}\");"
      let input = PlaybackInput::text(prefix + "stack(\{refs})")
      let tracked = input.resolve()
      guard tracked.score.body is Pattern(root) else { return false }
      // Nothing at 0, n notes, a sequence of several, the frame, k references and the stack.
      let sequence = if n == 1 { 0 } else { 4 + n }
      let required = 2 + 9 * n + sequence + 9 + 11 * k + 4 + k
      for delta in [-1, 0, 1] {
        let words = FixedArray::make(required + delta, -1)
        let writer : ScoreWriter = { words, used: 0, }
        let result = Ok(writer.write_expressions(tracked)) catch { e => Err(e) }
        if delta < 0 {
          guard result is Err(OverLimit(Exhausted(CompiledSize, at))) &&
            at == prefix.length() else {
            return false
          }
          continue
        }
        guard result is Ok(nodes) &&
          nodes.length() == k + 2 &&
          writer.used == required else {
          return false
        }
        let image = writer.image()
        let stack = nodes[root.0].node
        let frame = stack.child(image, 0).child(image, 0)
        guard stack.operation(image) is Stack &&
          stack.child_count(image) == k &&
          frame.source_frame(image) == input.sources.literals[1].id.serial else {
          return false
        }
        let written = frame.child(image, 0)
        for i in 0..<n {
          let note = if n == 1 { written } else { written.child(image, i) }
          guard note.pitch(image) == 60.0 &&
            note.source_atom(image) == input.sources.atoms[i + 1].id.serial else {
            return false
          }
        }
        for i, witness in input.sources.references {
          let reference = stack.child(image, i)
          guard witness.binding is Bound(binding, definition) &&
            reference.operation(image) is Reference &&
            reference.child(image, 0) == frame &&
            reference.reference_serial(image, 0) == witness.id.serial &&
            reference.reference_serial(image, 1) == binding.serial &&
            reference.reference_serial(image, 2) == definition.serial else {
            return false
          }
        }
        if delta > 0 && words[required] != -1 {
          return false
        }
      }
      true
    },
    max_success=80,
  )
}

///|
test "shorter rewrite preserves only authored signals and one origin per chord" {
  let long = PlaybackInput::text("let a=s(\"bd sd\");stack(a,a,a,a,a,a)").resolve()
  let short = PlaybackInput::text("chord(\"C\").fadeIn(2).pan(ramp).fadeOut(3)")
  let score = short.resolve()
  let words = FixedArray::make(128, -1)
  let earlier : ScoreWriter = { words, used: 0, }
  ignore(earlier.write_expressions(long))
  let writer : ScoreWriter = { words, used: 0, }
  let nodes = writer.write_expressions(score)
  assert_eq(nodes.length(), 4)
  assert_true(earlier.used > writer.used)
  let image = writer.image()
  let chord = nodes[0].node.child(image, 0)
  assert_true(chord.operation(image) is Chord)
  assert_eq(chord.source_atom(image), short.sources.atoms[0].id.serial)
  for i, cycles in [2L, 1L, 3L] {
    let signal = nodes[i + 1].node.provider(image)
    assert_true(signal.operation(image) is Signal)
    assert_eq(signal.signal_rate_den(image), cycles)
    // Only the ramp of `.pan` is written in the text.
    assert_eq(signal.has_source(image), i == 1)
    if i == 1 {
      assert_eq(signal.source_atom(image), short.sources.atoms[1].id.serial)
    }
  }
  let fresh : ScoreWriter = {
    words: FixedArray::make(writer.used, 0),
    used: 0,
  }
  ignore(fresh.write_expressions(score))
  for i in 2..<writer.used {
    assert_eq(words[i], fresh.words[i])
  }
}

///|
test "repeated song sections retain a linear doubling DAG even beyond the work budget" {
  let source = StringBuilder()
  source.write_string("let a0=note(\"60\");")
  for i in 0..<30 {
    source.write_string("let a\{i+1}=a\{i}+a\{i};")
  }
  source.write_string(
    "song(section(\"s\",1,a30),part(\"p\",\"s\"),part(\"q\",\"s\")).repeat()",
  )
  let tracked = PlaybackInput::text(source.to_string()).resolve()
  let required = 2 + 9 + 9 + 30 * (11 + 11 + 6) + 11
  let writer : ScoreWriter = { words: FixedArray::make(required, -1), used: 0, }
  let offsets = writer.write_expressions(tracked)
  assert_eq(offsets.length(), 92)
  assert_eq(writer.used, required)
  let layout : ScoreWriter = { words: writer.words, used: 0, }
  let work = Ok(layout.write_layout(tracked)) catch { e => Err(e) }
  assert_true(work is Err(OverLimit(Exhausted(Construction, _))))
  assert_eq(layout.used, 0)
}

///|
test "each expression has the document's musical seed and only backward edges" {
  let seen : Array[@layout.Operation] = []
  for
    text in [
      "let a=note(\"60@2 [62 ~] 64\");stack(a,a.rev()).every(3,fast(2)).jux(slow(3))",
      "s(\"[bd? sd?]*2,hh(3,8,2)/3\").degradeBy(0.125)", "s(\"ping\").slice(8,\"0 3 [1 2] 7\").gain(0.75).pan(\"-1 0.125\")",
      "chord(\"C G7\").s(\"bass piano_c4\").struct(\"t ~ t [t f]\").pan(sine.range(-1,1)).fadeOut(4)",
      "silence()+s(\"bd(0,8)\")",
    ] {
    let tracked = PlaybackInput::text(text).resolve()
    let score = tracked.score
    let exprs = score.graph.nodes
    let words = FixedArray::make(1024, -1)
    let writer : ScoreWriter = { words, used: 0, }
    let nodes = writer.write_expressions(tracked)
    let image = writer.image()
    fn visit(node : @layout.Node) -> Unit raise {
      let operation = node.operation(image)
      if !seen.contains(operation) {
        seen.push(operation)
      }
      for i in 0..<node.child_count(image) {
        let child = node.child(image, i)
        assert_true(child.0 < node.0, msg=text)
        visit(child)
      }
    }
    for i, node in nodes {
      visit(node.node)
      assert_eq(node.content, exprs[i].seed(), msg=text)
    }
  }
  for
    operation in [
      @layout.Operation::Silence,
      Note,
      Chord,
      Voice,
      Number,
      SliceIndex,
      Pulse,
      Signal,
      Frame,
      Reference,
      Stack,
      Sequence,
      Weighted,
      Fast,
      Rev,
      Euclid,
      Degrade,
      Every,
      Jux,
      Instruments,
      Slice,
      Struct,
      Control,
    ] {
    assert_true(seen.contains(operation), msg="\{Repr(operation)}")
  }
}

///|
test "a Euclidean rhythm is written whole or not at all" {
  let score = PlaybackInput::text("s(\"bd(1,128,1)\")").resolve()
  // Nothing at 0, and the note. Then the rhythm, with one child, and the frame.
  let start = 2 + 9
  let whole = start + 5 + 128 + 9
  let short : ScoreWriter = {
    words: FixedArray::make(start + 5 + 127, -1),
    used: 0,
  }
  let result = Ok(short.write_expressions(score)) catch { e => Err(e) }
  assert_true(result is Err(OverLimit(Exhausted(CompiledSize, _))))
  assert_eq(short.used, start)
  assert_eq(short.words[start], -1)
  let exact : ScoreWriter = { words: FixedArray::make(whole, -1), used: 0, }
  let nodes = exact.write_expressions(score)
  assert_eq(exact.used, whole)
  let image = exact.image()
  let rhythm = nodes[0].node.child(image, 0)
  for i in 0..<rhythm.step_count(image) {
    assert_eq(rhythm.child_at_step(image, i) is Some(_), i == 127)
  }
}

///|
test "zero pulses discard the operand before reserving any space" {
  let score = PlaybackInput::text("s(\"[bd sd hh]*4(0,8)\")").resolve()
  let writer : ScoreWriter = {
    words: FixedArray::make(2 + 4 + 9, -1),
    used: 0,
  }
  let nodes = writer.write_expressions(score)
  assert_eq(writer.used, 15)
  let image = writer.image()
  assert_true(nodes[0].node.operation(image) is Frame)
  assert_true(nodes[0].node.child(image, 0).operation(image) is Silence)
}

///|
test "weighted ends, signed values and drop thresholds survive packing" {
  @qc.quick_check_fn_error(
    fn(pair : (Byte, Byte)) raise {
      let a = 2 + pair.0.to_int() % 15
      let b = 1 + pair.1.to_int() % 16
      let text = "note(\"60@\{a} ~ 62@\{b}\").pan(-0.375).degradeBy(0.125)"
      let tracked = PlaybackInput::text(text).resolve()
      guard tracked.score.body is Pattern(root) else { return false }
      let writer : ScoreWriter = { words: FixedArray::make(96, -1), used: 0, }
      let nodes = writer.write_expressions(tracked)
      let image = writer.image()
      let degrade = nodes[root.0].node
      let pan = degrade.child(image, 0)
      let steps = pan.child(image, 0).child(image, 0)
      let ends = steps.step_ends(image)
      guard tracked.score.expressions[root.0 - 1].node
        is Apply(_, Control(Common(Pan), Number(value))) else {
        return false
      }
      steps.operation(image) is Weighted &&
      ends.end(image, 0) == a &&
      ends.end(image, 1) == a + 1 &&
      ends.end(image, 2) == a + 1 + b &&
      value < 0.0 &&
      pan.fixed_value(image) == value &&
      degrade.degrade_seed(image) == nodes[root.0 - 1].content.rng_seed() &&
      degrade.degrade_threshold(image) == 1125899906842624UL
    },
    max_success=50,
  )
}

///|
test "fixed control and single-value control pattern emit identical image, seed, and drops (#758)" {
  let fixed_text = "note(\"60*8\").gain(0.5).degradeBy(0.5)"
  let pattern_text = "note(\"60*8\").gain(\"0.5\").degradeBy(0.5)"

  let fixed_tracked = PlaybackInput::text(fixed_text).resolve()
  let pattern_tracked = PlaybackInput::text(pattern_text).resolve()
  guard fixed_tracked.score.body is Pattern(fixed_root) else {
    abort("expected pattern")
  }
  guard pattern_tracked.score.body is Pattern(pattern_root) else {
    abort("expected pattern")
  }

  let fixed_writer : ScoreWriter = {
    words: FixedArray::make(256, -1),
    used: 0,
  }
  let fixed_nodes = fixed_writer.write_expressions(fixed_tracked)

  let pattern_writer : ScoreWriter = {
    words: FixedArray::make(256, -1),
    used: 0,
  }
  let pattern_nodes = pattern_writer.write_expressions(pattern_tracked)

  // The nodes are the same but for where they are written.
  assert_eq(pattern_writer.used, fixed_writer.used)
  let fixed_image = fixed_writer.image()
  let pattern_image = pattern_writer.image()
  fn check_same(a : @layout.Node, b : @layout.Node) -> Unit raise {
    assert_eq(a.operation(pattern_image), b.operation(fixed_image))
    assert_eq(a.value_words(pattern_image), b.value_words(fixed_image))
    assert_eq(a.child_count(pattern_image), b.child_count(fixed_image))
    for i in 0..<a.child_count(pattern_image) {
      check_same(a.child(pattern_image, i), b.child(fixed_image, i))
    }
  }
  let fixed_node = fixed_nodes[fixed_root.0].node
  check_same(pattern_nodes[pattern_root.0].node, fixed_node)
  let gain = fixed_node.child(fixed_image, 0)
  assert_true(gain.operation(fixed_image) is Control)
  assert_false(gain.has_provider(fixed_image))

  // Identical musical seed and identical kept event count under the unified Control seed
  assert_eq(
    pattern_nodes[pattern_root.0].content,
    fixed_nodes[fixed_root.0].content,
  )
  let fixed_events = @score.ScoreVM().events(
    @score.ScoreProgram::compile_expr(
      fixed_tracked.score.graph.nodes[fixed_root.0],
    ),
    during=@time.Span(@time.Rational::from_int(0), @time.Rational::from_int(1)),
  )
  let pattern_events = @score.ScoreVM().events(
    @score.ScoreProgram::compile_expr(
      pattern_tracked.score.graph.nodes[pattern_root.0],
    ),
    during=@time.Span(@time.Rational::from_int(0), @time.Rational::from_int(1)),
  )
  assert_eq(fixed_events.length(), 2)
  assert_eq(pattern_events.length(), 2)
  assert_eq(pattern_events, fixed_events)
}

///|
test "reversed ControlPattern variants match ScoreVM in compiled score (#797)" {
  let q = @build.query_buffer()
  let reader = @build.control_reader()
  let during = @time.Span(
    @time.Rational::from_int(0),
    @time.Rational::from_int(2),
  )
  let cases : Array[(String, @score.ControlPattern)] = [
    ("steps_rev", @score.steps([0.25, 0.75]).reverse()),
    ("saw_rev", @score.saw().reverse()),
    ("steps_fast_rev", @score.steps([0.25, 0.75]).fast(2).reverse()),
    ("steps_rev_slow", @score.steps([0.25, 0.75]).reverse().slow(2)),
    ("ramp_rev", @score.ramp().reverse()),
    ("ramp_rev_slow", @score.ramp().reverse().slow(2)),
  ]
  for entry in cases {
    let (label, ctl) = entry
    let p = @score.note(60.0).fast(4).gain(ctl)
    let vm_events = p.events(during~)
    let (score, _) = compile_prepared_to_score(@song.from_pattern(p))
    query_window(
      q,
      score,
      0,
      0,
      @time.Rational::from_int(0),
      @time.Rational::from_int(2),
    )
    assert_eq(@build.note_count(q), vm_events.length(), msg=label)
    for i in 0..<vm_events.length() {
      let expected = vm_events[i].value.controls.get(Gain)
      let actual = test_read_control(q, i, reader, Gain).get()
      match (expected, actual) {
        (Some(e), Some(a)) =>
          assert_true(
            (e - a).abs() < 1.0e-9,
            msg="\{label}[i=\{i}]: expected \{e}, got \{a}",
          )
        _ => assert_eq(actual, expected, msg="\{label}[i=\{i}]")
      }
    }
  }
}

///|
test "fixed control does not add construction visits in PreparedScore::from_pattern (#797)" {
  let step = @score.note(60.0).gain(0.5)
  let phrase = @score.sequence(Array::make(32, step))
  for n in [168, 169, 175] {
    let p = @score.sequence(Array::make(n, phrase)).slow(128)
    let prep = @song.from_pattern(p)
    let (score, _) = compile_prepared_to_score(prep)
    let q = @build.query_buffer()
    query_window(
      q,
      score,
      0,
      0,
      @time.Rational::from_int(0),
      @time.Rational(1L, 6000L),
    )
    assert_eq(@build.note_count(q), 1, msg="n=\{n}")
  }
}

///|
test "compile-time ramp bit keeps follower_reads non-negative and avoids linear scans (#797)" {
  let q = @build.query_buffer()
  let reader = @build.control_reader()

  // 1024-step pattern has no ramp and reads cleanly in O(log N)
  let vals = Array::makei(1024, i => if i % 2 == 0 { 0.25 } else { 0.75 })
  let stepped = @score.note(60.0).gain(@score.steps(vals))
  let (score_step, _) = compile_prepared_to_score(@song.from_pattern(stepped))
  query_window(
    q,
    score_step,
    0,
    0,
    @time.Rational::from_int(0),
    @time.Rational::from_int(1),
  )
  assert_eq(@build.note_count(q), 1)
  assert_eq(test_read_control(q, 0, reader, Gain).get(), Some(0.25))

  // Reversed ramp sets the compile-time ramp bit without corrupting follower_reads
  let ramped = @score.note(60.0).fast(2).gain(@score.ramp().reverse())
  let (score_ramp, _) = compile_prepared_to_score(@song.from_pattern(ramped))
  query_window(
    q,
    score_ramp,
    0,
    0,
    @time.Rational::from_int(0),
    @time.Rational::from_int(1),
  )
  assert_eq(@build.note_count(q), 2)
  assert_eq(test_read_control(q, 0, reader, Gain).get(), Some(0.0))
  assert_eq(test_read_control(q, 1, reader, Gain).get(), Some(0.5))
}
