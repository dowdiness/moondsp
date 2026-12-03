///|
test "prop: a position's line and UTF-16 column are those of the line it falls in" {
  let gen_line = @cqc.elements(["a", " ", "😀", "é", "\""]).flat_map(c => {
    @cqc.int_range(0, 6).map(n => [ for _ in 0..<n => c ].join(""))
  })
  let gen = @cqc.int_range(1, 5)
    .flat_map(count => gen_line.array_with_size(count))
    .flat_map(lines => {
      @cqc.int_range(0, lines.length() - 1).flat_map(line => {
        @cqc.int_range(0, lines[line].length()).map(column => {
          (lines, line, column)
        })
      })
    })
  @qc.quick_check(
    @qc.forall(gen, t => {
      let (lines, line, column) = t
      let mut at = column
      for i in 0..<line {
        at += lines[i].length() + 1
      }
      position(lines.join("\n"), at) ==
      { at, line: line + 1, column: column + 1, }
    }),
    max_success=500,
  )
}

///|
fn gen_report() -> @cqc.Generator[Report] raise {
  guard check("s(\"bd\")", sample_rate=48000, block_size=128).verdict
    is Accepted(kind=pattern, ..) &&
    check(
      "song(section(\"a\",1,s(\"bd\")),part(\"p\",\"a\"))",
      sample_rate=48000,
      block_size=128,
    ).verdict
    is Accepted(kind=song, ..) else {
    fail("expected a pattern and a song")
  }
  let gen_text = @cqc.elements(["", "a", "\"", "\\", "😀", ":", " "])
    .array_with_size(4)
    .map(parts => parts.join(""))
  let gen_problem = @cqc.one_of([
    gen_text.flat_map(message => {
      @cqc.int_range(0, 9000).zip_with3(
        @cqc.int_range(1, 300),
        @cqc.int_range(1, 300),
        (at, line, column) => Problem::Mistake({ at, line, column, }, message),
      )
    }),
    @cqc.int_range(1, 64).flat_map(depth => {
      @cqc.elements([
        @mini.SourceLimit::Length,
        Nesting(depth),
        PatternExpansion,
        ArrangementExpansion,
        Occurrences,
        EuclideanSteps,
        NotationNodes,
      ]).map(limit => Problem::OverLimit(limit))
    }),
    gen_text.map(message => Problem::Internal(message)),
    gen_text.map(message => Problem::Tempo(message)),
    gen_text.map(message => Problem::Admission(message)),
  ])
  let gen_verdict = @cqc.one_of([
    @cqc.elements([pattern, song]).zip_with(@cqc.int_range(1, 1000000), (
      kind,
      n,
    ) => Verdict::Accepted(kind~, bpm=n.to_double() / 1000.0)),
    @cqc.elements([Stage::Draft, Compile, Admission]).zip_with(gen_problem, (
      stage,
      problem,
    ) => Verdict::Refused(stage, problem)),
  ])
  @cqc.int_range(1, 200000).zip_with3(@cqc.int_range(1, 65536), gen_verdict, (
    sample_rate,
    block_size,
    verdict,
  ) => { sample_rate, block_size, verdict, })
}

///|
fn keys(json : Json) -> Array[String] {
  guard json is Object(fields) else { return [] }
  fields.keys().collect()
}

///|
test "prop: the JSON report states the verdict in a fixed key order and parses back" {
  let gen_path = @cqc.elements(["-", "song.mini", "a b/\"q\"\\😀.mini"])
  @qc.quick_check(
    @qc.forall(gen_report().zip(gen_path), t => {
      let (report, path) = t
      let json = @json.parse(report.to_json(path~).stringify()) catch {
        _ => return false
      }
      let head = ["schema", "command", "path", "accepted", "format"]
      let common = json
        is {
          "schema": Number(1.0, ..),
          "command": String("check"),
          "path": String(p),
          "accepted": accepted,
          "format": {
            "sample_rate": Number(rate, ..),
            "block_size": Number(block, ..),
            ..
          } as format,
          ..
        } &&
        p == path &&
        (accepted is True) == (report.verdict is Accepted(..)) &&
        rate == report.sample_rate.to_double() &&
        block == report.block_size.to_double() &&
        keys(format) == ["sample_rate", "block_size"]
      common &&
      (match report.verdict {
        Accepted(kind~, bpm~) =>
          keys(json) == [..head, "kind", "bpm"] &&
          json is { "kind": String(name), "bpm": Number(b, ..), .. } &&
          name == kind_name(kind) &&
          b == bpm
        Refused(stage, problem) =>
          keys(json) == [..head, "stage", "problem"] &&
          json is { "stage": String(s), "problem": p, .. } &&
          s == stage.name() &&
          p is { "kind": String(kind), "message": String(message), .. } &&
          message == problem.message() &&
          (match problem {
            Mistake(position, _) =>
              keys(p) == ["kind", "at", "line", "column", "message"] &&
              kind == "mistake" &&
              p
              is {
                "at": Number(at, ..),
                "line": Number(line, ..),
                "column": Number(column, ..),
                ..
              } &&
              at == position.at.to_double() &&
              line == position.line.to_double() &&
              column == position.column.to_double()
            OverLimit(Nesting(depth)) =>
              keys(p) == ["kind", "limit", "depth", "message"] &&
              kind == "over-limit" &&
              p is { "limit": String("nesting"), "depth": Number(d, ..), .. } &&
              d == depth.to_double()
            OverLimit(_) =>
              keys(p) == ["kind", "limit", "message"] && kind == "over-limit"
            Internal(_) => keys(p) == ["kind", "message"] && kind == "internal"
            Tempo(_) => keys(p) == ["kind", "message"] && kind == "tempo"
            Admission(_) =>
              keys(p) == ["kind", "message"] && kind == "admission"
          })
      })
    }),
    max_success=500,
  )
}

///|
test "prop: over-limit reports name each limit differently" {
  let limits = [
    @mini.SourceLimit::Length,
    Nesting(1),
    PatternExpansion,
    ArrangementExpansion,
    Occurrences,
    EuclideanSteps,
    NotationNodes,
  ]
  let names = @set.Set::from_iter(limits.iter().map(limit_name))
  assert_eq(names.length(), limits.length())
}

///|
test "prop: the text report is one line naming the path, and the position of a mistake" {
  @qc.quick_check(
    @qc.forall(gen_report(), report => {
      let text = report.to_text(path="p")
      match report.verdict {
        Accepted(kind~, bpm~) =>
          text == "p: ok (\{kind_name(kind)}, \{bpm} bpm)"
        Refused(_, Mistake(position, message)) =>
          text == "p:\{position.line}:\{position.column}: \{message}"
        Refused(_, problem) => text == "p: \{problem.message()}"
      }
    }),
    max_success=300,
  )
}
