///|
test "prop: a position's line and UTF-16 column are those of the line it falls in" {
  let gen_line = @cqc.elements(["a", " ", "😀", "é", "\""]).flat_map(c => {
    @cqc.int_range(0, 6, inclusive=false).map(n => {
      [ for _ in 0..<n => c ].join("")
    })
  })
  let gen = @cqc.int_range(1, 5, inclusive=false)
    .flat_map(count => gen_line.array_with_size(count))
    .flat_map(lines => {
      @cqc.int_range(0, lines.length(), inclusive=false).flat_map(line => {
        @cqc.int_range(0, lines[line].length() + 1, inclusive=false).map(column => {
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
impl @debug.Debug for Report with fn to_repr(self) {
  @debug.Repr(self.to_json(path="report").stringify())
}

///|
fn score_refusals() -> Array[Refusal] {
  [
    "bpm(5000);\ns(\"bd\")", "bpm(1000); song(section(\"a\",1/100000,silence()),part(\"p\",\"a\")).repeat()",
  ].map(text => {
    let player = player(sample_rate=48000, block_size=128) catch {
      _ => abort("48000 Hz in 128-frame blocks")
    }
    guard (Some(check(text, player)) catch { _ => None })
      is Some(Refused(refusal)) else {
      abort("refused")
    }
    refusal
  })
}

///|
test "the score stages refuse an off-tempo score and an inadmissible one" {
  let refusals = score_refusals()
  assert_true(
    refusals is [OffTempo(_), Uncued(_)],
    msg=@debug.to_string(refusals),
  )
}

///|
fn gen_report() -> @cqc.Generator[Report] {
  let gen_text = @cqc.elements(["", "a", "\"", "\\", "😀", ":", " "])
    .array_with_size(4)
    .map(parts => parts.join(""))
  let gen_problem = @cqc.one_of([
    gen_text.flat_map(message => {
      @cqc.int_range(0, 9000, inclusive=false).zip_with3(
        @cqc.int_range(1, 300, inclusive=false),
        @cqc.int_range(1, 300, inclusive=false),
        (at, line, column) => Problem::Mistake({ at, line, column, }, message),
      )
    }),
    @cqc.int_range(1, 64, inclusive=false).flat_map(depth => {
      let pat_detail = @mini.BudgetExceeded(
        budget=EventsPerBlock,
        usage=Measured(512.0),
        limit=256.0,
      )
      let arr_detail = @mini.BudgetExceeded(
        budget=BlockReads,
        usage=Measured(8212.0),
        limit=8192.0,
        window=@mini.CycleWindow::cycles(0, 16),
        heaviest=[
          @mini.BudgetShare(
            source=Layer(section=Some("aurora"), name="melody"),
            usage=Measured(4550.0),
          ),
          @mini.BudgetShare(
            source=PoolFollowers(pool="pad"),
            usage=Measured(3662.0),
          ),
        ],
      )
      let overflow_detail = @mini.BudgetExceeded(
        budget=TimePrecision,
        usage=Overflow,
        limit=1.0e7,
      )
      @cqc.elements([
        @mini.SourceLimit::Length,
        Nesting(depth),
        ConstructionWork(depth),
        ScoreCapacity(depth),
        PlaybackBudget(pat_detail),
        PlaybackBudget(arr_detail),
        PlaybackBudget(overflow_detail),
        Occurrences,
        EuclideanSteps,
        NotationNodes,
      ]).map(limit => Problem::OverLimit(limit))
    }),
    gen_text.map(message => Problem::Internal(message)),
  ])
  let gen_refusal = @cqc.one_of([
    gen_problem.map(problem => Refusal::Unready(problem)),
    @cqc.elements(score_refusals()),
  ])
  let gen_verdict = @cqc.one_of([
    @cqc.elements([false, true]).zip_with3(
      @cqc.elements([false, true]),
      @cqc.int_range(1, 1000000, inclusive=false),
      (as_song, with_warning, n) => {
        let leaf = if with_warning {
          "s(\"bd\").gain(1.5)"
        } else {
          "s(\"bd\")"
        }
        let body = if as_song {
          "song(section(\"a\",1,\{leaf}),part(\"p\",\"a\"))"
        } else {
          leaf
        }
        let bpm = "\{n / 1000}.\{(n % 1000 + 1000).to_string()[1:]}"
        check(
          "bpm(\{bpm});\n\{body}",
          player(sample_rate=48000, block_size=128),
        ) catch {
          _ => abort("a valid score")
        }
      },
    ),
    gen_refusal.map(refusal => Verdict::Refused(refusal)),
  ])
  @cqc.int_range(1, 200000, inclusive=false).zip_with3(
    @cqc.int_range(1, 65536, inclusive=false),
    gen_verdict,
    (sample_rate, block_size, verdict) => { sample_rate, block_size, verdict, },
  )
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
        (accepted is True) == (report.verdict is Accepted(_)) &&
        rate == report.sample_rate.to_double() &&
        block == report.block_size.to_double() &&
        keys(format) == ["sample_rate", "block_size"]
      common &&
      (match report.verdict {
        Accepted(accepted) => {
          let cue = accepted.cue
          let warnings = accepted.warnings
          keys(json) == [..head, "kind", "bpm", "warnings"] &&
          json
          is {
            "kind": String(name),
            "bpm": Number(b, ..),
            "warnings": Array(ws),
            ..
          } &&
          name == kind_name(cue.score().kind()) &&
          b == cue.score().bpm() &&
          ws.length() == warnings.length() &&
          (for i, item in ws {
            let w = warnings[i]
            guard keys(item) == ["at", "line", "column", "message"] &&
              item
              is {
                "at": Number(at, ..),
                "line": Number(line, ..),
                "column": Number(column, ..),
                "message": String(msg),
                ..
              } &&
              at == w.position.at.to_double() &&
              line == w.position.line.to_double() &&
              column == w.position.column.to_double() &&
              msg == w.message else {
              break false
            }
          } nobreak {
            true
          })
        }
        Refused(refusal) =>
          keys(json) == [..head, "stage", "problem"] &&
          json is { "stage": String(stage), "problem": p, .. } &&
          p is { "kind": String(kind), "message": String(message), .. } &&
          message == refusal.message() &&
          (match refusal {
            Unready(_) => stage == "draft"
            OffTempo(_) => stage == "compile"
            Uncued(_) => stage == "admission"
          }) &&
          (match refusal {
            OffTempo(_) => keys(p) == ["kind", "message"] && kind == "tempo"
            Uncued(_) => keys(p) == ["kind", "message"] && kind == "admission"
            Unready(problem) =>
              match problem {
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
                OverLimit(ConstructionWork(offset) as limit)
                | OverLimit(ScoreCapacity(offset) as limit) =>
                  keys(p) == ["kind", "limit", "at", "message"] &&
                  kind == "over-limit" &&
                  p is { "limit": String(name), "at": Number(at, ..), .. } &&
                  name == limit_name(limit) &&
                  at == offset.to_double()
                OverLimit(Nesting(depth)) =>
                  keys(p) == ["kind", "limit", "depth", "message"] &&
                  kind == "over-limit" &&
                  p
                  is { "limit": String("nesting"), "depth": Number(d, ..), .. } &&
                  d == depth.to_double()
                OverLimit(PlaybackBudget(detail) as limit) => {
                  let expected_keys = ["kind", "limit", "budget"]
                  if detail.usage is Measured(m) && !m.is_inf() && !m.is_nan() {
                    expected_keys.push("used")
                  }
                  expected_keys.push("maximum")
                  if detail.window is Some(_) {
                    expected_keys.push("window")
                  }
                  if !detail.heaviest.is_empty() {
                    expected_keys.push("heaviest")
                  }
                  expected_keys.push("message")
                  keys(p) == expected_keys &&
                  kind == "over-limit" &&
                  p
                  is {
                    "limit": String(name),
                    "budget": String(budget),
                    "maximum": Number(max, ..),
                    ..
                  } &&
                  name == limit_name(limit) &&
                  budget == detail.budget.slug() &&
                  max == detail.limit
                }
                OverLimit(_) =>
                  keys(p) == ["kind", "limit", "message"] &&
                  kind == "over-limit"
                Internal(_) =>
                  keys(p) == ["kind", "message"] && kind == "internal"
              }
          })
      })
    }),
    max_success=500,
  )
}

///|
test "prop: over-limit reports name each limit differently" {
  let detail = @mini.BudgetExceeded(
    budget=QueryCalls,
    usage=Measured(4000.0),
    limit=3500.0,
  )
  let limits = [
    @mini.SourceLimit::Length,
    Nesting(1),
    ConstructionWork(0),
    ScoreCapacity(0),
    PlaybackBudget(detail),
    Occurrences,
    EuclideanSteps,
    NotationNodes,
  ]
  let names = @set.Set::from_iter(limits.iter().map(limit_name))
  assert_eq(names.length(), limits.length())
}

///|
test "prop: a text report names the path and the position of a mistake, a line for each fact" {
  @qc.quick_check(
    @qc.forall(gen_report(), report => {
      let text = report.to_lines(path="p")
      match report.verdict {
        Accepted(accepted) => {
          let cue = accepted.cue
          let expected = [
            "p: ok (\{kind_name(cue.score().kind())}, \{cue.score().bpm()} bpm)",
          ]
          for w in accepted.warnings {
            expected.push(
              "p:\{w.position.line}:\{w.position.column}: warning: \{w.message}",
            )
          }
          text == expected
        }
        Refused(Unready(Mistake(position, message))) =>
          text == ["p:\{position.line}:\{position.column}: \{message}"]
        Refused(refusal) =>
          text.join("\n") == "p: \{refusal.message()}" &&
          (
            text.length() == 1 ||
            refusal is Unready(OverLimit(PlaybackBudget(_)))
          )
      }
    }),
    max_success=300,
  )
}
