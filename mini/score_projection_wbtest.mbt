///|
fn check_material_clocks(text : String) -> Unit raise {
  let input = PlaybackInput::text(text)
  let writer : ScoreWriter = { words: FixedArray::make(16384, -1), used: 0, }
  let result = Ok(writer.write_layout(input.resolve())) catch { e => Err(e) }
  let actual : Array[@time.Rational?] = []
  let image = writer.image()
  let is_pattern = () => image.kind() is Pattern
  fn read(table : @layout.PatternTable) -> Unit raise {
    let rows = Array::makei(table.member_count(image), i => {
      table.member_row(image, i)
    })
    for i, row in rows {
      if is_pattern() {
        actual.push(Some(period_of(image, row)))
        let address = row.key().address(image)
        assert_true(address.0 > rows[rows.length() - 1].0)
        assert_true(address.0 + address.size(image) <= writer.used)
        assert_true(
          row.rank_row(image) >= 0 &&
          row.rank_row(image) < image.rank_table(writer.used).row_count(image),
        )
      } else {
        actual.push(None)
      }
      let mut layers = row.layers(image)
      let mut node = table.root(image)
      while true {
        match node.operation(image) {
          Stack => {
            let layer = layers.layer(image)
            assert_true(layer >= 0 && layer < node.child_count(image))
            node = node.child(image, layer)
            layers = layers.below()
          }
          Chord => {
            let tone = layers.layer(image)
            assert_true(tone >= 0 && tone < node.tone_count(image))
            layers = layers.below()
            break
          }
          Frame
          | Reference
          | Fast
          | Rev
          | Degrade
          | Instruments
          | Control
          | Iter
          | Ply
          | LoopCycle => node = node.child(image, 0)
          _ => break
        }
      }
      // The next member is written right after its layers.
      if i + 1 < rows.length() {
        assert_eq(layers.0, rows[i + 1].0)
      }
    }
    if is_pattern() {
      let by_key = Array::makei(rows.length(), i => {
        rows[table.member_by_key(image, i)].key()
      })
      for i in 1..<by_key.length() {
        assert_true(
          compare_member_keys(image, by_key[i - 1], image, by_key[i]) <= 0,
        )
      }
    }
  }
  let parsed = parse_source(text, catalog=input.catalog)
  match parsed.body() {
    Pattern(expr) => {
      if !expr.can_loop() {
        assert_true(result is Err(OverLimit(Song(EntryPeriod))), msg=text)
        return
      }
      result.unwrap()
      read(PatternTable(image.body()))
      for period in actual {
        guard period is Some(t) else {
          fail("expected loop period for \{text}")
        }
        assert_true(t > @time.Rational::from_int(0), msg=text)
      }
      if actual.length() == 1 {
        assert_eq(actual[0], expr.entry_period().map(p => p.cycles), msg=text)
      }
    }
    Arrangement(song, _) => {
      result.unwrap()
      let n = image.part_count()
      assert_eq(n, song.occurrences().length())
      for i in 0..<n {
        read(image.part(i).section(image).pattern(image))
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
      "note(\"C4 E4\").slow(3).struct(\"t/2 ~ t\")",
      "note(\"C4 E4\").struct(\"~\")",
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
  let parts = Array::makei(682, i => "part(\"p\{i}\",\"s\")")
  let prefix = "song(section(\"s\",1,chord(\"C\")),section(\"t\",1,"
  for extra in 1..<=3 {
    let tail = Array::makei(extra, i => ",part(\"x\{i}\",\"t\")").join("")
    let text = prefix + "note(\"60\")),\{parts.join(",")}\{tail})"
    let tracked = PlaybackInput::text(text).resolve()
    let writer : ScoreWriter = { words: FixedArray::make(65536, -1), used: 0, }
    let result = Ok(writer.write_layout(tracked)) catch { e => Err(e) }
    if extra == 3 {
      assert_eq(
        result,
        Err(
          OverLimit(
            Song(
              Exhausted(Members, at=prefix.length(), limit=@build.MEMBER_LIMIT),
            ),
          ),
        ),
      )
      let expr : ScoreWriter = { words: FixedArray::make(65536, -1), used: 15, }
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
  for depth in [255, 256, 257] {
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
      let writer : ScoreWriter = {
        words: FixedArray::make(65536, -1),
        used: 0,
      }
      let result = Ok(writer.write_layout(tracked)) catch { e => Err(e) }
      if height <= 256 {
        assert_true(result is Ok(_))
      } else {
        assert_eq(result, Err(OverLimit(Song(Nesting(limit=256)))))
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
      let writer : ScoreWriter = {
        words: FixedArray::make(65536, -1),
        used: 0,
      }
      writer.write_layout(tracked)
      let image = writer.image()
      let rows = member_rows(image)
      guard rows.length() == 3 * n else { return false }
      for i, row in rows {
        let key = row.key()
        let first_tone = rows[i - i % 3].key()
        let layers = row.layers(image)
        guard period_of(image, row) == @time.Rational(1L, 2L) &&
          key.address(image).0 == first_tone.address(image).0 &&
          key.number(image) == i % 3 &&
          layers.layer(image) == i / 3 &&
          layers.below().layer(image) == 1 &&
          layers.below().below().layer(image) == i % 3 else {
          return false
        }
      }
      let short : ScoreWriter = {
        words: FixedArray::make(writer.used - 1, -1),
        used: 0,
      }
      (Ok(short.write_layout(tracked)) catch { e => Err(e) })
      is Err(OverLimit(Song(Exhausted(CompiledSize, ..))))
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
  let image = writer.image()
  let frame = @layout.PatternTable(image.body()).root(image).child(image, 0)
  assert_true(frame.operation(image) is Frame)
  assert_eq(frame.source_period(image), 6L)
  assert_eq(member_rows(image).map(row => period_of(image, row)), [
    @time.Rational(1L, 1L),
    @time.Rational(3L, 2L),
  ])
}

///|
test "multi-layer projected loop periods match authored order" {
  let loop_periods = (text : String) => {
    let writer : ScoreWriter = { words: FixedArray::make(4096, -1), used: 0, }
    writer.write_layout(PlaybackInput::text(text).resolve())
    let image = writer.image()
    member_rows(image).map(row => period_of(image, row))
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
  // Parts in turn repeat when each has played a whole number of its own periods.
  for
    row in [
      ("cat(note(\"c4\"), note(\"d4\"))", 2),
      ("cat(3, note(\"<c4 d4>\"), note(\"g4\"))", 8),
      ("cat(2, note(\"<c4 d4>\"), note(\"g4\"))", 3),
      ("cat(note(\"c4*3\").slow(2), note(\"<c4 d4 e4>\"))", 12),
    ] {
    let (text, cycles) = row
    assert_eq(loop_periods(text), [@time.Rational::from_int(cycles)], msg=text)
  }
}
