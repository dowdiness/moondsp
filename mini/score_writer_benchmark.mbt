///|
test "bench/score_writer/bus" (b : @bench.T) {
  let text = "note(\"60\").gain(\"0.25@2 [~ 1] 0.5(2,5)\").rev().fadeOut(4).fast(3)"
  let words = FixedArray::make(1024, 0)
  let writer : ScoreWriter = { words, used: 0, }
  writer.write_layout(PlaybackInput::text(text).resolve())
  let reader = @build.bus_reader()
  let route = words[words[15] + 5]
  b.bench(name="120 weighted, mirrored fade reads", fn() {
    let mut sum = 0.0
    for i in 0..<120 {
      let g = @clock_grid.gcd(i.to_int64(), 120L)
      sum += @build.read_mixed(
        reader,
        words,
        route,
        Gain,
        1L,
        i.to_int64() / g,
        120L / g,
        1L,
        1L,
      ).unwrap_or(0.0)
    }
    b.keep(sum)
  })
}

///|
test "bench/score_writer/shared expressions" (b : @bench.T) {
  let notes = Array::make(3966, "0").join(" ")
  let uses = Array::make(114, "a").join(",")
  let text = "let a=note(\"\{notes}\");stack(\{uses})"
  let score = PlaybackInput::text(text).resolve()
  let words = FixedArray::make(
    2 + 3966 * 8 + 4 + 3966 + 9 + 114 * 11 + 4 + 114,
    0,
  )
  b.bench(name="3966 notes, 114 references", fn() {
    let writer : ScoreWriter = { words, used: 0, }
    b.keep(try! writer.write_expressions(score))
  })
}

///|
test "bench/score_writer/arrangement" (b : @bench.T) {
  let parts = Array::makei(128, i => "part(\"p\{127-i}\",\"verse\")")
  let text = "song(section(\"verse\",3/2,note(\"60 64 67\")),\{parts.join(",")}).repeat()"
  let tracked = PlaybackInput::text(text).resolve()
  let words = FixedArray::make(2048, 0)
  b.bench(name="128 parts, one section", fn() {
    let writer : ScoreWriter = { words, used: 0, }
    try! writer.write_layout(tracked)
    b.keep(writer.used)
  })
}

///|
test "bench/score_writer/joint ranks" (b : @bench.T) {
  fn compile(text : String) -> @build.RankCursor raise {
    let writer : ScoreWriter = { words: FixedArray::make(16384, 0), used: 0, }
    writer.write_layout(PlaybackInput::text(text).resolve())
    @build.rank_cursor(writer.words, writer.used)
  }
  let shared = Array::make(128, "pair").join(",")
  let flat = Array::make(128, "60,64").join(",")
  let a = compile("let pair=note(\"60,64\");stack(\{shared}).jux(rev())")
  let b_side = compile("stack(s(\"hh\"),note(\"\{flat}\").jux(rev()))")
  b.bench(name="256 operands, shared vs flat", fn() {
    @build.joint_ranks(a, b_side)
    b.keep(@build.ranks(a))
    b.keep(@build.ranks(b_side))
  })
  let parts = Array::makei(128, i => "part(\"p\{127-i}\",\"s\")").join(",")
  fn song(notes : String) -> @build.Program raise {
    let source = "song(section(\"s\",1,note(\"\{notes}\")),\{parts})"
    let window = @pattern.QueryWindow::from_span(@time.Rational(2L, 45L)).unwrap()
    let job = compile_score(
      PlaybackInput::text(source),
      window,
      48000,
      ReadOnlyArray::from_array(
        [
          for _ in 0..<pool_count => {
            @compiled.PoolProfile(
              keys=ReadOnlyArray::from_array(score_controls[:]),
              max_voices=1,
              has_body=false,
            )
          }
        ],
      ),
    )
    for step = job.advance() {
      if step is Some(score) {
        break score.program
      }
      continue job.advance()
    }
  }
  let old = song("60,64")
  let candidate = song("62,64")
  b.bench(name="128 occurrences, 256 placed members", fn() {
    b.keep(@build.compare_scores(old, candidate))
  })
}

///|
test "bench/score_writer/compiled query" (b : @bench.T) {
  let input = PlaybackInput::text(
    "let a=note(\"60 62 64\").s(\"bass pad\");a.rev().fast(3).slice(8,\"1 2 3\").jux(rev()).gain(saw)",
  )
  let window = @pattern.QueryWindow::from_span(@time.Rational(2L, 45L)).unwrap()
  fn build() -> CompiledScore {
    let job = compile_score(
      input,
      window,
      48000,
      ReadOnlyArray::from_array(
        [
          for _ in 0..<pool_count => {
            @compiled.PoolProfile(
              keys=ReadOnlyArray::from_array(score_controls[:]),
              max_voices=1,
              has_body=false,
            )
          }
        ],
      ),
    )
    for result = (try! job.advance()) {
      if result is Some(score) {
        break score
      }
      continue try! job.advance()
    }
  }
  b.bench(name="resolve, write and seal", fn() {
    let compiled = build()
    b.keep(compiled.ticks)
    b.keep(compiled.window)
    b.keep(compiled.words)
    b.keep(compiled.cost)
    b.keep(compiled.comparison)
  })
}
