///|
fn bench_origin_draft_expr(
  text : String,
) -> (@score.PatternExpr, @score.SourceAnchors?) {
  let draft = try! Draft(text)
  guard draft.analysis is Unchecked(Parsed({ source, .. })) else {
    abort("benchmark source does not parse")
  }
  match source.body() {
    Pattern(expr) => (expr, source.anchors)
    Arrangement(_, _) => abort("expected pattern source")
  }
}

///|
fn bench_origin_arc(index : Int32) -> @time.Span {
  let starts = [0, 1, 2, 3]
  let start = @time.Rational::from_int(starts[index % starts.length()])
  @time.Span(start, start + @time.Rational(3L, 2L))
}

///|
fn bench_origin_rows(
  events : Array[@score.EvaluatedEvent],
) -> Array[
  (@time.Span, @time.Span, @palette.Note, Map[@control.Control, Double]),
] {
  events.map(event => {
    (event.whole, event.part, event.value.note, event.value.controls.entries())
  })
}

///|
fn bench_origin_check_parity(
  expr : @score.PatternExpr,
  anchors : @score.SourceAnchors?,
  arcs : Array[@time.Span],
  require_bindings : Bool,
) -> (@score.ScoreProgram, @score.ScoreProgram) raise {
  let ordinary = try! @score.ScoreProgram::compile_expr(expr)
  let exact = try! @score.ScoreProgram::compile_expr(expr, anchors?)
  let vm = @score.ScoreVM()
  for arc in arcs {
    let ord_events = try! vm.events(ordinary, during=arc)
    let exact_events = try! vm.events(exact, during=arc)
    assert_true(
      bench_origin_rows(ord_events) == bench_origin_rows(exact_events),
    )
    if require_bindings {
      assert_true(exact_events.length() > 0)
      for event in exact_events {
        assert_true(event.atom is Some(_))
        assert_true(event.references.length() > 0)
      }
    }
  }
  (ordinary, exact)
}

///|
test "bench/exact_origin/query" (b : @bench.T) {
  let arcs = [
    bench_origin_arc(0),
    bench_origin_arc(1),
    bench_origin_arc(2),
    bench_origin_arc(3),
  ]
  let (direct_expr, direct_anchors) = bench_origin_draft_expr(
    "note(\"60 62 64 67\")",
  )
  let direct = bench_origin_check_parity(
    direct_expr, direct_anchors, arcs, false,
  )
  let (nested_expr, nested_anchors) = bench_origin_draft_expr(
    "let motif = note(\"60 62 64 67\"); let phrase = stack(motif, motif.slow(2)); stack(phrase, phrase.slow(3))",
  )
  let nested = bench_origin_check_parity(
    nested_expr, nested_anchors, arcs, true,
  )
  let vm = @score.ScoreVM()
  let direct_index = Ref(0)
  let nested_index = Ref(0)
  b.bench(name="direct/untracked", fn() {
    let events = try! vm.events(direct.0, during=arcs[direct_index.val])
    direct_index.val = (direct_index.val + 1) % arcs.length()
    b.keep(events)
  })
  b.bench(name="direct/exact_origin", fn() {
    let events = try! vm.events(direct.1, during=arcs[direct_index.val])
    direct_index.val = (direct_index.val + 1) % arcs.length()
    b.keep(events)
  })
  b.bench(name="nested_reused/untracked", fn() {
    let events = try! vm.events(nested.0, during=arcs[nested_index.val])
    nested_index.val = (nested_index.val + 1) % arcs.length()
    b.keep(events)
  })
  b.bench(name="nested_reused/exact_origin", fn() {
    let events = try! vm.events(nested.1, during=arcs[nested_index.val])
    nested_index.val = (nested_index.val + 1) % arcs.length()
    b.keep(events)
  })
}

///|
test "bench/exact_origin/prepare" (b : @bench.T) {
  let cases = [
    ("direct", bench_origin_draft_expr("note(\"60 62 64 67\")")),
    (
      "nested_reused",
      bench_origin_draft_expr(
        "let motif = note(\"60 62 64 67\"); let phrase = stack(motif, motif.slow(2)); stack(phrase, phrase.slow(3))",
      ),
    ),
    (
      "shared_32_paths",
      bench_origin_draft_expr(
        "let a = note(\"60\"); let b = stack(a, a); let c = stack(b, b); let d = stack(c, c); let e = stack(d, d); stack(e, e)",
      ),
    ),
  ]
  for entry in cases {
    let (name, (expr, anchors)) = entry
    b.bench(name="\{name}/cold_exact", fn() {
      b.keep(try! @score.ScoreProgram::compile_expr(expr, anchors?))
    })
  }
}
