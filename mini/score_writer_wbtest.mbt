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
          guard result is Err(OverLimit(ScoreCapacity(at))) &&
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
          read_serial(words, 0) == input.sources.epoch.serial() &&
          read_serial(words, frame + 5) == input.sources.literals[1].id.serial() else {
          return false
        }
        for i in 0..<n {
          guard read_serial(words, 7 + i * 9).reinterpret_as_double() == 60.0 &&
            read_serial(words, 9 + i * 9) ==
            input.sources.atoms[i + 1].id.serial() else {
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
            read_serial(words, pos + 5) == witness.id.serial() &&
            read_serial(words, pos + 7) == binding.serial() &&
            read_serial(words, pos + 9) == definition.serial() else {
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
      read_serial(words, signal + 12),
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
        read_serial(words, signal + 14),
        short.sources.atoms[1].id.serial(),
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
  assert_true(result is Err(OverLimit(ScoreCapacity(42))))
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
  assert_true(work is Err(OverLimit(ConstructionWork(_))))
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
    let (exprs, anchors) = lower_to_pattern_expr(
      score.expressions,
      score.live,
      catalog=@sound.Catalog::standard(),
      origins=tracked.origins,
    )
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
      let (_, expected) = exprs[i].to_doc_with_seed(anchors?)
      assert_eq(node.content, expected, msg=text)
    }
  }
  for tag in 0..<=25 {
    // The numbers 1, 2 and 6 name no operation.
    assert_eq(seen.contains(tag), !(tag is (1 | 2 | 6)), msg=tag.to_string())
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
  assert_true(result is Err(OverLimit(ScoreCapacity(_))))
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
        is Apply(_, Control(Pan, Number(value))) else {
        return false
      }
      words[seq] == 14 &&
      words[seq + 7] == a &&
      words[seq + 8] == a + 1 &&
      words[seq + 9] == a + 1 + b &&
      value < 0.0 &&
      read_serial(words, pan + 6) == value.reinterpret_as_int64() &&
      words[drop + 5] == nodes[root.0 - 1].content.rng_seed() &&
      read_serial(words, drop + 6) == 1125899906842624L
    },
    max_success=50,
  )
}
