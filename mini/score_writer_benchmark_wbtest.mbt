///|
test "bench/score_writer/compiled window" (b : @bench.T) {
  let input = PlaybackInput::text(
    "let a=note(\"60 62 64\").s(\"bass pad\");a.rev().fast(3).slice(8,\"1 2 3\").jux(rev()).gain(saw)",
  )
  let window = @pattern.QueryWindow::from_span(@time.Rational(2L, 45L)).unwrap()
  fn build() -> CompiledScore {
    let job = compile_score(input, window, 48000, uniform_pools())
    for result = (try! job.advance()) {
      if result is Some(score) {
        break score
      }
      continue try! job.advance()
    }
  }
  let compiled = build()
  let q = @build.query_buffer()
  let reader = @build.control_reader()
  let lo = @build.position(119L, 120L)
  let end = @time.Rational(119L, 120L) + compiled.window.span
  let hi = @build.position(end.numerator, end.denominator)
  b.bench(name="cross-cycle retrigger, origins and gain", fn() {
    @fixture.find_member_notes(
      q,
      @build.part_content(compiled.program, 0),
      0,
      lo,
      hi,
      compiled.ticks,
    )
    let mut sum = 0.0
    for i in 0..<@build.note_count(q) {
      let e = @build.note(q, i)
      let gain = test_read_control(q, i, reader, Gain)
      sum += gain.unwrap_or(1.0) +
        @build.note_source_start(e) +
        (@build.note_tone(e) +
        @build.note_played_by(e).unwrap_or(0) +
        @build.note_slice(e).unwrap_or(0) +
        @build.note_pan(e) +
        @build.note_frame(e).unwrap_or(0)).to_double()
    }
    b.keep(sum)
    b.keep(@build.node_visits(q))
    b.keep(@build.note_visits(q))
    b.keep(@build.notes_made(q))
    b.keep(@build.control_visits(reader))
  })
}
