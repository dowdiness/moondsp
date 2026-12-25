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
  @debug.Repr(self.to_lines(path="report").join("\n"))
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
      let pat_detail = @mini.BudgetUse(
        budget=EventsPerBlock,
        usage=Measured(512.0),
        limit=256.0,
      )
      let arr_detail = @mini.BudgetUse(
        budget=BlockReads,
        usage=Measured(8212.0),
        limit=8192.0,
        window=@time.Span::cycles(0, 16),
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
      let overflow_detail = @mini.BudgetUse(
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
test "prop: a report names the path only to refuse a score, and the position of each problem" {
  @qc.quick_check(
    @qc.forall(gen_report(), report => {
      let text = report.to_lines(path="p")
      match report.verdict {
        Accepted(accepted) => {
          let cue = accepted.cue
          let kind = match cue.score().kind() {
            Pattern => "pattern"
            Song => "song"
          }
          let head = [
            "A \{kind} at \{cue.score().bpm()} bpm.",
            ..accepted.warnings.map(w => {
              "Warning at \{w.position.line}:\{w.position.column}: \{w.message}"
            }),
            "",
          ]
          text[:head.length()] == head &&
          text[head.length()].has_prefix("It can be played live") &&
          text[head.length()].contains(". The nearest limit is ") &&
          !text.join("\n").contains("p:")
        }
        Refused(Unready(Mistake(position, message))) =>
          text == ["p:\{position.line}:\{position.column}: \{message}"]
        Refused(refusal) =>
          text.join("\n").has_prefix("p: \{refusal.message()}") &&
          (
            text.length() == 1 ||
            (refusal is Unready(OverLimit(limit)) && limit.budget() is Some(_))
          )
      }
    }),
    max_success=300,
  )
}
