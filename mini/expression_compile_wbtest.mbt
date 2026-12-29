///|
fn parse_test_expr(
  input : String,
  catalog~ : @palette.Catalog = @palette.Catalog::standard(),
) -> (@score.PatternExpr, @score.SourceAnchors?) raise SourceProblem {
  let (_, _, sources) = try! fresh_sources(
    input,
    try! next_text_epoch(),
    catalog,
  )
  let parsed = parse_source(input, origins=sources, catalog~)
  match parsed.body {
    Pattern(expr) => (expr, parsed.anchors)
    Arrangement(_) => raise Mistake(0, "expected a pattern, not a song")
  }
}

///|
test "doubling definitions share bodies but keep each reference span" {
  @qc.quick_check_fn_error(
    fn(size : Byte) raise {
      let depth = 1 + size.to_int() % 24
      let source = StringBuilder()
      source.write_string("let a0=note(\"60\");")
      for i in 0..<depth {
        source.write_string("let a\{i+1}=a\{i}+a\{i};")
      }
      let parser = Parser(
        source.to_string(),
        catalog=@palette.Catalog::standard(),
      )
      parser.parse_bindings()
      let nodes = parser.expressions
      guard nodes.length() == 1 + 3 * depth else { return false }
      for i in 0..<depth {
        guard parser.bindings["a\{i}"].body is Compiled(earlier) &&
          parser.bindings["a\{i+1}"].body is Compiled(later) &&
          nodes[later.0].node is Stack([a, b], ..) else {
          return false
        }
        guard nodes[a.0].node is Reference(_, x) &&
          nodes[b.0].node is Reference(_, y) &&
          x.body.0 == earlier.0 &&
          y.body.0 == earlier.0 &&
          x.body.0 < a.0 &&
          a.0 < b.0 &&
          b.0 < later.0 &&
          nodes[a.0].span.end < nodes[b.0].span.start else {
          return false
        }
      }
      true
    },
    max_success=50,
  )
}

///|
test "every and jux share the base with their transformed branch" {
  let parser = Parser(
    "let a=note(\"60\");let b=a; b.every(3, rev()).jux(fast(2))",
    catalog=@palette.Catalog::standard(),
  )
  parser.parse_bindings()
  let root = parser.resolve(parser.parse_syntax_expr())
  let nodes = parser.expressions
  assert_eq(nodes.length(), 7)
  guard nodes[root.0].node is Apply(every, Jux(right)) else { fail("jux") }
  guard nodes[right.0].node is Apply(base, Timing(Fast(_))) else {
    fail("fast")
  }
  assert_eq(base.0, every.0)
  guard nodes[every.0].node is Apply(receiver, Every(_, changed)) else {
    fail("every")
  }
  guard nodes[changed.0].node is Apply(original, Timing(Rev)) else {
    fail("rev")
  }
  assert_eq(original.0, receiver.0)
  guard nodes[receiver.0].node is Reference("b", b) &&
    nodes[b.body.0].node is Reference("a", a) else {
    fail("alias")
  }
  assert_eq(a.body.0, 0)
  let live = reachable_expressions(nodes, Pattern(root))
  let exprs = build_pattern_expr_graph(nodes[:], live).nodes
  assert_eq(exprs.length(), nodes.length())
}

///|
test "only dependencies of played roots build documents, once in source order" {
  @qc.quick_check_fn_error(
    fn(choices : (Byte, Byte)) raise {
      let (mask, selected) = choices
      let source = StringBuilder()
      source.write_string("let a0=note(\"60\");")
      let parents = [0]
      for i in 1..<=8 {
        let parent = if (mask.to_int() & (1 << (i - 1))) == 0 {
          i - 1
        } else {
          i / 2
        }
        parents.push(parent)
        source.write_string("let a\{i}=a\{parent}.jux(rev());")
      }
      let picked = selected.to_int() % 9
      let defs = source.to_string()
      // Follow the generated chain independently of the resolved graph.
      let mut ancestors = 0
      let mut cursor = picked
      while cursor > 0 {
        ancestors += 1
        cursor = parents[cursor]
      }
      let song = "song(section(\"unused\",1,a8),section(\"s\",2,a\{picked}),part(\"one\",\"s\"),part(\"two\",\"s\")).repeat()"
      for body in ["a\{picked}", song] {
        let score = resolve_score(
          defs + body,
          catalog=@palette.Catalog::standard(),
        )
        let exprs = score.graph.nodes
        // One literal, three nodes per step (reference, rev, jux), one use.
        guard exprs.length() == 2 + 3 * ancestors &&
          score.construction.roots.length() == 1 else {
          return false
        }
      }
      true
    },
    max_success=60,
  )
}

///|
test "unplayed declarations are still checked" {
  let prefix = "let d=s(\"bd\");let mix=stack(note(\"60\"),d.rev());let bad=mix.s(\""
  let text = prefix + "bas\");silence()"
  let result = Ok(resolve_score(text, catalog=@palette.Catalog::standard())) catch {
    e => Err(e)
  }
  assert_true(
    result is Err(Answered(at, _, AmongSounds(_))) && at == prefix.length(),
  )
  assert_true(methods_after(text).is_empty())
}

///|
test "unused declarations cannot shift the authored addresses of played atoms" {
  let played = "note(\"60\")\n$: note(\"60\").rev()"
  let extra = "let unused=note(\"60\");"
  let a : ScoreWriter = { words: FixedArray::make(4096, -1), used: 0, }
  let b : ScoreWriter = { words: FixedArray::make(4096, -1), used: 0, }
  a.write_layout(PlaybackInput::text(extra + played).resolve())
  b.write_layout(PlaybackInput::text(played).resolve())
  let count_a = a.words[a.words[15] + 1]
  let count_b = b.words[b.words[15] + 1]
  assert_eq(count_a, count_b)
  for i in 0..<count_a {
    let left = a.words[a.words[15] + 2 + i] + 4
    let right = b.words[b.words[15] + 2 + i] + 4
    assert_eq(compare_member_keys(a.words, left, b.words, right), 0)
  }
}
