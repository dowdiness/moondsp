///|
fn check_material_clocks(text : String) -> Unit raise {
  let input = PlaybackInput::text(text)
  let words = FixedArray::make(16384, -1)
  let writer : ScoreWriter = { words, used: 0, }
  let result = Ok(writer.write_layout(input.resolve())) catch { e => Err(e) }
  let actual : Array[@time.Rational?] = []
  fn read(material : Int32) -> Unit raise {
    let count = words[material + 1]
    assert_eq(
      words[material + 2],
      material + 4 + count + (if words[14] == 0 { count } else { 0 }),
    )
    let keys = []
    for i in 0..<words[material + 1] {
      let row = words[material + 2 + i]
      let end = words[material + 3 + i]
      let mut choice = row
      if words[14] == 0 {
        actual.push(Some(packed_time(words, row)))
        choice += 4
        assert_true(words[choice] >= words[material + 2 + count])
        assert_true(words[choice] + words[words[choice]] < writer.used)
        keys.push(choice)
        assert_true(
          words[choice + 2] >= 0 &&
          words[choice + 2] < words[words[writer.used - 1]],
        )
        choice += 3
      } else {
        actual.push(None)
      }
      let mut node = words[material]
      while true {
        match words[node] {
          12 => {
            assert_true(
              choice < end &&
              words[choice] >= 0 &&
              words[choice] < words[node + 1],
            )
            node = words[node + 4 + words[choice]]
            choice += 1
          }
          4 => {
            assert_true(
              choice < end &&
              words[choice] >= 0 &&
              words[choice] < words[node + 2] - 1,
            )
            choice += 1
            break
          }
          10 | 11 | 15 | 16 | 17 | 19 | 22 | 24 | 25 | 26 | 27 | 28 =>
            node = words[node + 4]
          _ => break
        }
      }
      assert_eq(choice, end)
    }
    for i in 1..<keys.length() {
      let index = material + 3 + count + i
      let cmp = compare_member_keys(
        words,
        keys[words[index - 1]],
        words,
        keys[words[index]],
      )
      assert_true(cmp <= 0)
    }
  }
  let parsed = parse_source(text, catalog=input.catalog)
  match parsed.body() {
    Pattern(expr) => {
      if !expr.can_loop() {
        assert_true(result is Err(OverLimit(EntryPeriod)), msg=text)
        return
      }
      result.unwrap()
      read(words[15])
      for period in actual {
        guard period is Some(t) else {
          fail("expected loop period for \{text}")
        }
        assert_true(t > @time.Rational::from_int(0), msg=text)
      }
      if actual.length() == 1 {
        assert_eq(actual[0], expr.entry_period().map(p => p.cycles()), msg=text)
      }
    }
    Arrangement(song, _) => {
      result.unwrap()
      let table = words[15]
      let n = words[table + 4]
      assert_eq(n, song.occurrences().length())
      for i in 0..<n {
        let section = words[table + 5 + n + 10 * i + 1]
        read(words[section])
      }
      for period in actual {
        assert_eq(period, None, msg=text)
      }
    }
  }
}

///|
test "projected clocks agree with document playback in authored order" {
  // Each entry fits, but their least common multiple exceeds Int64.
  let independent = "stack(" +
    [997, 991, 983, 977, 971, 967, 953]
    .map(n => "note(\"60\").slow(\{n})")
    .join(",") +
    ")"
  for
    body in [
      "silence().jux(fast(3))",
      "s(\"~ ~\") + silence() + s(\"~\")",
      "chord(\"C\").s(\"bass piano_c4\").slow(2).gain(0.75).pan(sine)",
      "chord(\"C G7\").slow(4).fadeOut(3)",
      "s(\"bd/2,hh*3,sd/5\").fast(3).rev().degradeBy(0.25)",
      "s(\"bd/2,hh*3,sd/5\").iter(3).ply(2)",
      "note(\"60\").slow(7).iter(149)",
      "s(\"bd/2,hh*3,sd/5\").every(3,fast(2))",
      "s(\"bd*2,hh*4\").jux(slow(3))",
      "s(\"[bd/2 sd/3]@2 hh/5\")",
      "s(\"[bd/3 sd](3,8)\")",
      "s(\"ping\").slow(3).slice(8,\"0/2 3 1\")",
      "s(\"ping\").slice(8,\"~\")",
      "note(\"60\").slow(1024)",
      "note(\"60\").slow(1024).slow(2)",
      independent,
      independent + ".every(2,rev())",
    ] {
    check_material_clocks(body)
    check_material_clocks(
      "song(section(\"s\",3/2,\{body}),part(\"p\",\"s\"),part(\"q\",\"s\")).repeat()",
    )
  }
}

///|
test "aliases preserve independent clocks through nested transforms" {
  @qc.quick_check_fn_error(
    fn(pair : (Byte, Byte)) raise {
      let a = 1 + pair.0.to_int() % 9
      let b = 1 + pair.1.to_int() % 11
      let defs = "let x=note(\"60\").slow(\{a});let y=stack(x,silence(),x.fast(\{b}));"
      let body = "stack(y.rev(),y,y.slow(3)).fast(2).gain(\"1 0.5\")"
      check_material_clocks(defs + body)
      true
    },
    max_success=60,
  )
}

///|
test "member capacity counts shared sections per occurrence before writing the directory" {
  let parts = Array::makei(85, i => "part(\"p\{i}\",\"s\")")
  let prefix = "song(section(\"s\",1,chord(\"C\")),section(\"t\",1,"
  for extra in 0..<=2 {
    let tail = Array::makei(extra, i => ",part(\"x\{i}\",\"t\")").join("")
    let text = prefix + "note(\"60\")),\{parts.join(",")}\{tail})"
    let tracked = PlaybackInput::text(text).resolve()
    let writer : ScoreWriter = { words: FixedArray::make(2048, -1), used: 0, }
    let result = Ok(writer.write_layout(tracked)) catch { e => Err(e) }
    if extra == 2 {
      assert_eq(
        result,
        Err(OverLimit(Exhausted(CompiledSize, prefix.length()))),
      )
      let expr : ScoreWriter = { words: FixedArray::make(2048, -1), used: 16, }
      ignore(expr.write_expressions(tracked))
      assert_eq(writer.used, expr.used)
    } else {
      assert_true(result is Ok(_))
      check_material_clocks(text)
    }
  }
}

///|
test "depth counts reference paths and placement, but stops at a single material" {
  for depth in [63, 64, 65] {
    let defs = Array::makei(depth - 3, i => "let x\{i+1}=x\{i};").join("")
    let prefix = "let x0=note(\"60\");" + defs
    let root = "x\{depth-3}"
    for
      (body, height) in [
        (root, depth),
        ("song(section(\"s\",1,\{root}),part(\"p\",\"s\"))", depth + 1),
        (root + ".every(2,rev())", 1),
      ] {
      let tracked = PlaybackInput::text(prefix + body).resolve()
      let writer : ScoreWriter = { words: FixedArray::make(2048, -1), used: 0, }
      let result = Ok(writer.write_layout(tracked)) catch { e => Err(e) }
      if height <= 64 {
        assert_true(result is Ok(_))
      } else {
        assert_eq(result, Err(OverLimit(Nesting(64))))
      }
    }
  }
}

///|
test "projection keeps raw stack positions, duplicates, and individual chord tones" {
  @qc.quick_check_fn_error(
    fn(size : Byte) raise {
      let n = 2 + size.to_int() % 12
      let layers = Array::make(n, "stack(silence(),a)").join(",")
      let text = "let a=chord(\"C\");stack(\{layers}).fast(2).gain(0.5)"
      let tracked = PlaybackInput::text(text).resolve()
      let writer : ScoreWriter = { words: FixedArray::make(2048, -1), used: 0, }
      writer.write_layout(tracked)
      let words = writer.words
      let mat = words[15]
      guard words[mat + 1] == 3 * n &&
        words[mat + 2 + 3 * n] == words[words[mat + 2] + 4] else {
        return false
      }
      for i in 0..<(3 * n) {
        let row = words[mat + 2 + i]
        guard words[mat + 3 + i] == row + 10 &&
          packed_time(words, row) == @time.Rational(1L, 2L) &&
          words[row + 4] == words[words[mat + 2 + i - i % 3] + 4] &&
          words[row + 5] == i % 3 &&
          words[row + 7] == i / 3 &&
          words[row + 8] == 1 &&
          words[row + 9] == i % 3 else {
          return false
        }
      }
      let short : ScoreWriter = {
        words: FixedArray::make(writer.used - 1, -1),
        used: 0,
      }
      (Ok(short.write_layout(tracked)) catch { e => Err(e) })
      is Err(OverLimit(Exhausted(CompiledSize, _)))
    },
    max_success=40,
  )
}

///|
test "frame span uses the unprojected literal before outer transforms" {
  let input = PlaybackInput::text("s(\"bd/2,hh/3\").fast(2)")
  let words = FixedArray::make(256, -1)
  let writer : ScoreWriter = { words, used: 0, }
  writer.write_layout(input.resolve())
  let table = words[15]
  let frame = words[words[table] + 4]
  assert_eq(words[frame], 10)
  assert_eq(read_serial(words, frame + 7), 6L)
  assert_eq(packed_time(words, words[table + 2]), @time.Rational(1L, 1L))
  assert_eq(packed_time(words, words[table + 3]), @time.Rational(3L, 2L))
}

///|
test "multi-layer projected loop periods match authored order" {
  let loop_periods = (text : String) => {
    let words = FixedArray::make(4096, -1)
    let writer : ScoreWriter = { words, used: 0, }
    writer.write_layout(PlaybackInput::text(text).resolve())
    let material = words[15]
    let count = words[material + 1]
    Array::makei(count, i => {
      let row = words[material + 2 + i]
      packed_time(words, row)
    })
  }
  assert_eq(loop_periods("stack(note(\"60\").slow(2), note(\"64\").slow(3))"), [
    @time.Rational::from_int(2),
    @time.Rational::from_int(3),
  ])
  assert_eq(loop_periods("stack(note(\"60\").slow(3), note(\"64\").slow(2))"), [
    @time.Rational::from_int(3),
    @time.Rational::from_int(2),
  ])
  assert_eq(loop_periods("stack(s(\"bd/2\"), s(\"hh*3\"), s(\"sd/5\"))"), [
    @time.Rational::from_int(2),
    @time.Rational(1L, 3L),
    @time.Rational::from_int(5),
  ])
}
