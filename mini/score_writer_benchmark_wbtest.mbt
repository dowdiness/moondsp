///|
test "bench/score_writer/compiled window" (b : @bench.T) {
  let input = PlaybackInput::text(
    "let a=note(\"60 62 64\").s(\"bass pad\");a.rev().fast(3).slice(8,\"1 2 3\").jux(rev()).gain(saw)",
  )
  let window = @pattern.QueryWindow::from_span(@time.Rational(2L, 45L)).unwrap()
  fn build() -> CompiledScore {
    let job = compile_score(
      input,
      window,
      48000,
      FixedArray::make(pool_count, score_controls),
      pool_voices=FixedArray::make(pool_count, 1),
    )
    for result = (try! job.advance()) {
      if result is Some(score) {
        break score
      }
      continue try! job.advance()
    }
  }
  let compiled = build()
  let q = @build.query_buffer()
  let bus = @build.bus_reader()
  let lo = @build.position(119L, 120L)
  let end = @time.Rational(119L, 120L) + compiled.window.span()
  let hi = @build.position(end.num, end.den)
  b.bench(name="cross-cycle retrigger, origins and gain", fn() {
    @fixture.query_entry(
      q,
      @build.material(compiled.program, 0),
      0,
      lo,
      hi,
      compiled.ticks,
    )
    let mut sum = 0.0
    for i in 0..<@build.row_count(q) {
      let e = @build.row(q, i)
      let gain = @build.control(q, i, bus, Gain)
      sum += gain.unwrap_or(1.0) +
        @build.row_source_start(e) +
        (@build.row_tone(e) +
        @build.row_voice(e) +
        @build.row_slice(e) +
        @build.row_pan(e) +
        @build.row_frame(e)).to_double()
    }
    b.keep(sum)
    b.keep(@build.calls(q))
    b.keep(@build.passes(q))
    b.keep(@build.emitted(q))
    b.keep(@build.visits(bus))
  })
}
