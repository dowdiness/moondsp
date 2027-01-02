///|
fn score_refusals() -> Array[Refusal] {
  [
    "bpm(5000);\ns(\"bd\")", "bpm(1000); song(section(\"a\",1/100000,silence()),part(\"p\",\"a\")).repeat()",
  ].map(text => {
    guard (Some(check(text)) catch { _ => None }) is Some(Refused(refusal)) else {
      abort("refused")
    }
    refusal
  })
}

///|
test "the score stages refuse an off-tempo score and an inadmissible one" {
  let refusals = score_refusals()
  assert_true(
    refusals is [OffTempo(_), Uncued(Unfit(RepeatShorterThanBlock))],
    msg=@debug.to_string(refusals),
  )
}

///|
fn gen_refusal() -> @cqc.Generator[Refusal] {
  let gen_text = @cqc.elements(["", "a", "\"", "\\", "😀", ":", " "])
    .array_with_size(4)
    .map(parts => parts.join(""))
  let gen_problem = @cqc.one_of([
    gen_text.flat_map(message => {
      @cqc.int_range(0, 9000, inclusive=false).zip_with3(
        @cqc.int_range(1, 300, inclusive=false),
        @cqc.int_range(1, 300, inclusive=false),
        (at, line, column) => {
          Refusal::Unready(Mistake(at, message), Some({ at, line, column, }))
        },
      )
    }),
    @cqc.int_range(1, 64, inclusive=false).flat_map(depth => {
      let pat_detail = @song.BudgetUse(
        budget=EventsPerBlock,
        usage=Measured(512.0),
        limit=256.0,
      )
      let arr_detail = @song.BudgetUse(
        budget=BlockReads,
        usage=Measured(8212.0),
        limit=8192.0,
        window=@time.Span::cycles(0, 16),
        heaviest=[
          @song.BudgetShare(
            source=Layer(section=Some("aurora"), name="melody", line=None),
            usage=Measured(4550.0),
          ),
          @song.BudgetShare(
            source=PoolFollowers(pool="pad"),
            usage=Measured(3662.0),
          ),
        ],
      )
      let overflow_detail = @song.BudgetUse(
        budget=TimePrecision,
        usage=Overflow,
        limit=1.0e7,
      )
      @cqc.elements([
        @mini.SourceLimit::Song(Nesting(limit=depth)),
        Song(Exhausted(Construction, at=depth, limit=1000)),
        Song(Exhausted(CompiledSize, at=depth, limit=1000)),
        Song(Budget(pat_detail)),
        Song(Budget(arr_detail)),
        Song(Budget(overflow_detail)),
        EuclideanSteps,
        NotationNodes,
      ]).map(limit => Refusal::Unready(OverLimit(limit), None))
    }),
    gen_text.map(message => Refusal::Unready(Internal(message), None)),
  ])
  @cqc.one_of([gen_problem, @cqc.elements(score_refusals())])
}

///|
test "prop: a refusal names the path, and the position of its problem" {
  @qc.quick_check(
    @qc.forall(gen_refusal(), refusal => {
      let text = refusal.to_lines(path="p")
      let place = match refusal {
        Unready(_, Some(at)) => "p:\{at.line}:\{at.column}"
        _ => "p"
      }
      let refused = "\{place}: \{refusal.message()}"
      if refusal is Unready(OverLimit(Song(Budget(_)) | Song(Exhausted(_))), _) {
        text.length() > 1 &&
        text[:text.length() - 1].join("\n") == refused &&
        text[text.length() - 1].has_prefix("  To make room, ")
      } else {
        text == [refused]
      }
    }),
    max_success=300,
  )
}
