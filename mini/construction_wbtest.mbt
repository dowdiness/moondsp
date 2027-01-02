///|
test "expansion counts each use independently of unused storage" {
  @qc.quick_check_fn_error(
    fn(pair : (Byte, Byte)) raise {
      let (width, uses) = pair
      let n = 1 + width.to_int() % 16
      let k = 2 + uses.to_int() % 12
      let values = Array::make(n, "0").join(" ")
      let refs = Array::make(k, "a").join(",")
      let defs = "let unused=note(\"\{values}\");let a=note(\"\{values}\");"
      // One literal, notation and sequence plus n notes; one stack and k
      // references. Expansion visits a separate literal for each reference.
      let expanded = 1 + k * (1 + n + 3)
      let parser = Parser(
        defs + "stack(\{refs})",
        catalog=@palette.Catalog::standard(),
      )
      parser.parse_bindings()
      ignore(parser.resolve_material())
      for delta in [-1, 0, 1] {
        let expected = if delta < 0 {
          Err(
            OverLimit(
              Song(
                Exhausted(
                  Construction,
                  at=defs.length(),
                  limit=expanded + delta,
                ),
              ),
            ),
          )
        } else {
          Ok(())
        }
        let actual = Ok(
          parser.construction.require_compilable(limit=expanded + delta),
        ) catch {
          problem => Err(problem)
        }
        guard actual == expected else { return false }
      }
      true
    },
    max_success=100,
  )
}

///|
test "construction saturates without expanding unused bindings" {
  let source = StringBuilder()
  source.write_string("let a0=silence();")
  for i in 0..<70 {
    source.write_string("let a\{i+1}=a\{i}+a\{i};")
  }
  let defs = source.to_string()
  let catalog = @palette.Catalog::standard()
  let unused = parse_source(defs + "note(\"60\")", catalog~)
  unused.construction.require_compilable()
  let used = parse_source(defs + "a70", catalog~)
  assert_true(
    (Ok(used.construction.require_compilable()) catch { e => Err(e) })
    is Err(OverLimit(Song(Exhausted(Construction, at~, ..)))) &&
    at == defs.length(),
  )
}

///|
test "shared construction allowance covers layers and sections in source order" {
  let values = Array::make(300, "0").join(" ")
  let refs = Array::make(480, "a").join(",")
  let defs = "/* 🎵 */ let a=note(\"\{values}\");"
  let body = "stack(\{refs}).slow(1024)"
  let pattern = defs + body + "\n$: "
  let song = defs + "song(section(\"s\",1,\{body}),section(\"t\",1,"
  for
    (prefix, suffix) in [
      (pattern, ""),
      (song, "),part(\"p\",\"s\"),part(\"q\",\"t\"))"),
    ] {
    let text = prefix + body + suffix
    let expected = SourceProblem::OverLimit(
      Song(
        Exhausted(Construction, at=prefix.length(), limit=CONSTRUCTION_LIMIT),
      ),
    )
    let input = PlaybackInput::text(text)
    let draft = Draft(text)
    let window = calibrated_window()
    guard draft.check_playback_within(window) is Err(diagnostic) else {
      fail("draft accepted")
    }
    assert_true(diagnostic.problem == expected)
    let result = Ok(finish_score(input, window~)) catch {
      problem => Err(problem)
    }
    assert_true(result is Err(problem) && problem == expected)
  }
}

///|
test "a resized fill reuses only its own section's expression" {
  let source = parse_source(
    "song(section(\"a\",1,note(\"60\")),section(\"b\",1,note(\"60\")),part(\"p\",\"a\",1),part(\"q\",\"a\",4),fill(\"gap\",\"b\"))",
    catalog=@palette.Catalog::standard(),
  )
  guard source.body is Arrangement(song, _) else { fail("song") }
  let exprs = song
    .occurrences()
    .iter()
    .map(o => o.section.layers()[0].content)
    .collect()
  assert_eq(exprs.length(), 4)
  assert_true(physical_equal(exprs[0], exprs[1]))
  assert_true(physical_equal(exprs[2], exprs[3]))
  assert_true(!physical_equal(exprs[0], exprs[2]))
}

///|
test "nested branch addresses stay linear in binding chain depth" {
  @qc.quick_check_fn_error(
    fn(size : Byte) raise {
      let depth = 1 + size.to_int() % 18
      let name = Array::make(256, "z").join("")
      let defs = "let \{name}=note(\"0\");"
      let chain = [
        for i in 0..<depth => {
          if i % 2 == 0 {
            ".jux(rev())"
          } else {
            ".every(2,rev())"
          }
        }
      ].join("")
      let unused = defs + "let x=\{name}\{chain};silence()"
      ignore(parse(unused))
      let (expr, _) = parse_test_expr(defs + name + chain)
      ignore(@score.ScoreReader::of_expr(expr).events())
      true
    },
    max_success=30,
  )
}

///|
test "branch identity distinguishes where the callback begins" {
  let (a, outside) = loop_keys("note(\"60\").rev().jux(rev())")
  let (b, inside) = loop_keys("note(\"60\").jux(rev().rev())")
  let (c, spaced) = loop_keys("  note(\"60\").rev().jux(rev())  ")
  assert_true(compare_member_keys(a, outside[0], b, inside[0]) != 0)
  assert_eq(compare_member_keys(a, outside[0], c, spaced[0]), 0)
}

///|
/// A binding used twice doubles the layers it plays at every level, but
/// building the expression DAG stays proportional to the source.
test "expressions of deeply shared bindings build without copying them" {
  let defs = ["let a0 = note(\"60 64\")"]
  for i in 1..<=24 {
    defs.push("let a\{i} = a\{i - 1} + a\{i - 1}.fast(2)")
  }
  let result = Ok(parse_test_expr(defs.join("; ") + "; a24")) catch {
    e => Err(e)
  }
  assert_true(result is Ok(_))
}

///|
test "expansion counts what is inside a group" {
  let visits = (content : String) => {
    NotationSyntax::parse(content, pitches(), at=0).visits(_ => 1)
  }
  // The notation, its layer and two notes.
  assert_eq(visits("60 61"), 4)
  // In place of one note, a notation with a layer and three notes.
  assert_eq(visits("60 [61 62 63]"), 8)
  assert_eq(visits("60 <61 62 63>"), 8)
}

///|
test "names of names of names are refused before they exhaust the stack" {
  let catalog = @palette.Catalog::standard()
  let chain = (link : String, count : Int32) => {
    let text = StringBuilder()
    text.write_string("let z=silence();let a0=z;")
    for i in 0..<count {
      text.write_string("let a\{i + 1}=a\{i}\{link};")
    }
    text.write_string("a\{count}")
    Ok(parse_source(text.to_string(), catalog~)) catch {
      problem => Err(problem)
    }
  }
  // `silence()`, `z` and `a0`, each name after that, and the last use.
  assert_true(chain("", 509) is Ok(_))
  assert_true(chain("", 510) is Err(OverLimit(Song(Nesting(limit=512)))))
  // A name and a stack for each.
  assert_true(chain("+z", 250) is Ok(_))
  assert_true(chain("+z", 3000) is Err(OverLimit(Song(Nesting(limit=512)))))
}
