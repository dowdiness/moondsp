///|
fn read_serial(words : FixedArray[Int32], i : Int32) -> Int64 {
  words[i + 1].to_int64() * 4294967296L + (words[i].to_int64() & 4294967295L)
}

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
      // Epoch, n note records, optional sequence, frame, k references and stack.
      let frame = 2 + 9 * n + (if n == 1 { 0 } else { 4 + n })
      let first = frame + 9
      let stack = first + 11 * k
      let required = stack + 4 + k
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
        guard result is Ok(offsets) &&
          offsets.length() == k + 2 &&
          offsets[root.0].offset == stack &&
          writer.used == required &&
          words[stack] == 12 &&
          words[stack + 1] == k &&
          read_serial(words, 0) == input.sources.epoch.serial &&
          read_serial(words, frame + 5) == input.sources.literals[1].id.serial else {
          return false
        }
        for i in 0..<n {
          guard read_serial(words, 7 + i * 9).reinterpret_as_double() == 60.0 &&
            read_serial(words, 9 + i * 9) ==
            input.sources.atoms[i + 1].id.serial else {
            return false
          }
        }
        for i, witness in input.sources.references {
          let pos = first + 11 * i
          guard witness.binding is Bound(binding, definition) &&
            words[stack + 4 + i] == pos &&
            words[pos] == 11 &&
            words[pos + 1] == 1 &&
            words[pos + 3] == 6 &&
            words[pos + 4] == frame &&
            read_serial(words, pos + 5) == witness.id.serial &&
            read_serial(words, pos + 7) == binding.serial &&
            read_serial(words, pos + 9) == definition.serial else {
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
  let offsets = writer.write_expressions(score)
  assert_eq(offsets.length(), 4)
  assert_true(earlier.used > writer.used)
  assert_eq(words[5], 2)
  for i in 1..<=3 {
    let signal = words[offsets[i].offset + 5]
    assert_eq(words[signal], 9)
    assert_eq(words[signal + 3], if i == 2 { 2 } else { 0 })
    assert_eq(
      read_serial(words, signal + 11),
      if i == 1 {
        2L
      } else if i == 2 {
        1L
      } else {
        3L
      },
    )
    if i == 2 {
      assert_eq(
        read_serial(words, signal + 13),
        short.sources.atoms[1].id.serial,
      )
    }
  }
  let fresh : ScoreWriter = {
    words: FixedArray::make(writer.used, 0),
    used: 0,
  }
  ignore(fresh.write_expressions(score))
  for i in 0..<writer.used {
    assert_eq(words[i], fresh.words[i])
  }
}

///|
test "a serial never leaves a half-written word pair" {
  let writer : ScoreWriter = { words: FixedArray::make(3, 77), used: 0, }
  writer.pair(9007199254740991L, 0)
  assert_eq(read_serial(writer.words, 0), 9007199254740991L)
  let result = Ok(writer.pair(1L, 42)) catch { e => Err(e) }
  assert_true(result is Err(OverLimit(Exhausted(CompiledSize, 42))))
  assert_eq(writer.used, 2)
  assert_eq(writer.words[2], 77)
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
  let seen : Map[Int32, Bool] = Map([])
  for
    text in [
      "let a=note(\"60@2 [62 ~] 64\");stack(a,a.rev()).every(3,fast(2)).jux(slow(3))",
      "s(\"[bd? sd?]*2,hh(3,8,2)/3\").degradeBy(0.125)", "s(\"ping\").slice(8,\"0 3 [1 2] 7\").gain(0.75).pan(\"-1 0.125\")",
      "chord(\"C G7\").s(\"bass piano_c4\").pan(sine.range(-1,1)).fadeOut(4)", "silence()+s(\"bd(0,8)\")",
    ] {
    let tracked = PlaybackInput::text(text).resolve()
    let score = tracked.score
    let exprs = score.graph.nodes
    let words = FixedArray::make(1024, -1)
    let writer : ScoreWriter = { words, used: 0, }
    let nodes = writer.write_expressions(tracked)
    let starts : Map[Int32, Bool] = Map([])
    let mut pos = 2
    while pos < writer.used {
      seen[words[pos]] = true
      let count = words[pos + 1]
      for i in 0..<count {
        assert_true(starts.contains(words[pos + 4 + i]))
      }
      starts[pos] = true
      pos += 4 + count + words[pos + 2] + words[pos + 3]
    }
    assert_eq(pos, writer.used)
    for i, node in nodes {
      assert_true(starts.contains(node.offset))
      let expected = exprs[i].seed()
      assert_eq(node.content, expected, msg=text)
    }
  }
  for tag in 0..<=25 {
    // The numbers 1, 2, 6 and 24 name no operation.
    assert_eq(
      seen.contains(tag),
      !(tag is (1 | 2 | 6 | 24)),
      msg=tag.to_string(),
    )
  }
}

///|
test "reserve the entire Euclidean sequence before writing its first step" {
  let score = PlaybackInput::text("s(\"bd(1,128,1)\")").resolve()
  // Epoch, note, then a unary rhythm header. The enclosing frame follows it.
  let start = 2 + 9 + 5
  let short : ScoreWriter = {
    words: FixedArray::make(start + 127, -1),
    used: 0,
  }
  let result = Ok(short.write_expressions(score)) catch { e => Err(e) }
  assert_true(result is Err(OverLimit(Exhausted(CompiledSize, _))))
  assert_eq(short.used, start)
  assert_eq(short.words[start], -1)
  let exact : ScoreWriter = {
    words: FixedArray::make(start + 128 + 9, -1),
    used: 0,
  }
  ignore(exact.write_expressions(score))
  assert_eq(exact.used, exact.words.length())
  for i in 0..<128 {
    assert_eq(exact.words[start + i], if i == 127 { 1 } else { 0 })
  }
}

///|
test "zero pulses discard the operand before reserving any space" {
  let score = PlaybackInput::text("s(\"[bd sd hh]*4(0,8)\")").resolve()
  let writer : ScoreWriter = {
    words: FixedArray::make(2 + 4 + 9, -1),
    used: 0,
  }
  ignore(writer.write_expressions(score))
  assert_eq(writer.used, 15)
  assert_eq(writer.words[2], 0)
  assert_eq(writer.words[6], 10)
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
      let words = FixedArray::make(96, -1)
      let writer : ScoreWriter = { words, used: 0, }
      let nodes = writer.write_expressions(tracked)
      let drop = nodes[root.0].offset
      let pan = words[drop + 4]
      let frame = words[pan + 4]
      let seq = words[frame + 4]
      guard tracked.score.expressions[root.0 - 1].node
        is Apply(_, Control(Common(Pan), Number(value))) else {
        return false
      }
      words[seq] == 14 &&
      words[seq + 7] == a &&
      words[seq + 8] == a + 1 &&
      words[seq + 9] == a + 1 + b &&
      value < 0.0 &&
      read_serial(words, pan + 5) == value.reinterpret_as_int64() &&
      words[drop + 5] == nodes[root.0 - 1].content.rng_seed() &&
      read_serial(words, drop + 6) == 1125899906842624L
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

  let fixed_words = FixedArray::make(256, -1)
  let fixed_writer : ScoreWriter = { words: fixed_words, used: 0, }
  let fixed_nodes = fixed_writer.write_expressions(fixed_tracked)

  let pattern_words = FixedArray::make(256, -1)
  let pattern_writer : ScoreWriter = { words: pattern_words, used: 0, }
  let pattern_nodes = pattern_writer.write_expressions(pattern_tracked)

  // Exact same binary image size and non-metadata node words (1-edge inline TAG_CONTROL, 0 provider nodes)
  assert_eq(pattern_writer.used, fixed_writer.used)
  let mut pos = 2
  while pos < fixed_writer.used {
    let header_and_body = 4 + fixed_words[pos + 1] + fixed_words[pos + 2]
    for i in 0..<header_and_body {
      assert_eq(pattern_words[pos + i], fixed_words[pos + i])
    }
    assert_eq(pattern_words[pos + 3], fixed_words[pos + 3])
    pos += header_and_body + fixed_words[pos + 3]
  }
  assert_eq(pos, fixed_writer.used)

  // Verify the control node uses TAG_CONTROL with arity=1 (no provider node, no control_work)
  let drop_off = fixed_nodes[fixed_root.0].offset
  let ctrl_off = fixed_words[drop_off + 4]
  assert_eq(fixed_words[ctrl_off], @build.TAG_CONTROL)
  assert_eq(fixed_words[ctrl_off + 1], 1)
  assert_eq(fixed_words[ctrl_off + 3], 0)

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
    let (score, _) = compile_prepared_to_score(PreparedScore::from_pattern(p))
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
    let prep = PreparedScore::from_pattern(p)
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
test "compile-time ramp bit keeps follower_work non-negative and avoids linear scans (#797)" {
  let q = @build.query_buffer()
  let reader = @build.control_reader()

  // 1024-step pattern has no ramp and reads cleanly in O(log N)
  let vals = Array::makei(1024, i => if i % 2 == 0 { 0.25 } else { 0.75 })
  let stepped = @score.note(60.0).gain(@score.steps(vals))
  let (score_step, _) = compile_prepared_to_score(
    PreparedScore::from_pattern(stepped),
  )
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

  // Reversed ramp sets the compile-time ramp bit without corrupting follower_work
  let ramped = @score.note(60.0).fast(2).gain(@score.ramp().reverse())
  let (score_ramp, _) = compile_prepared_to_score(
    PreparedScore::from_pattern(ramped),
  )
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
