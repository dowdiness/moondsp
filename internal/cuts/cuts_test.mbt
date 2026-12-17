///|
test "a series of cuts follows one transport across sample rates, take lengths and tempo edits" {
  for hz in [1.0, 2, 36001, 44100, 48000, 96000, 192000, 384000] {
    let rate = @transport.SampleRate(hz)
    let clock = @transport.Clock::at_start(@transport.Tempo(120), rate)
    let bpms = [91.0, 122, 151.625, 1000, 300.25, 94, 60, 0.999]
    let mut cycles = 0
    let mut credit = 0L
    for index in 0..<256 {
      let count = 1 + index % 7
      let tempo = @transport.Tempo(bpms[index % bpms.length()])
      clock.set_tempo(tempo)
      let cut = @cuts.measure(
        @time.Rational::from_int(count),
        rate,
        tempo,
        credit~,
      )
      cycles += count
      let end_ = @transport.reachable(@time.Rational::from_int(cycles)).unwrap()
      // A slower tempo can project an already crossed boundary into
      // the past. A recording can only consume as-yet unread samples.
      let next = if clock.has_reached(end_) {
        clock.sample()
      } else {
        clock.sample_at(end_)
      }
      assert_eq(cut.frames.to_int64() + clock.sample(), next)
      assert_true(clock.advance(cut.frames.reinterpret_as_uint()) is Completed)
      credit = cut.excess
      assert_true(credit >= 0L)
      if cut.frames > 0 {
        assert_true(credit < tempo.milli_bpm().to_int64())
      }
    }
  }
}

///|
test "measuring a take rejects invalid and unrecordable durations before allocating samples" {
  let rate = @transport.SampleRate(48000)
  let tempo = @transport.Tempo(120)
  for n in [-1, 2147483647] {
    try @cuts.measure(@time.Rational::from_int(n), rate, tempo) catch {
      Unreachable => ()
      e => raise e
    } noraise {
      _ => fail("unreachable transport position")
    }
  }
  for (n, bpm) in [(11185, 120.0), (1, 0.001)] {
    try
      @cuts.measure(@time.Rational::from_int(n), rate, @transport.Tempo(bpm))
    catch {
      @cuts.MeasureError::TooLong => ()
      e => raise e
    } noraise {
      _ => fail("recording exceeds one stereo array")
    }
  }
  assert_eq(
    @cuts.measure(@time.Rational::from_int(11184), rate, tempo).frames,
    1073664000,
  )
  assert_eq(@cuts.measure(@time.Rational(1L, 7L), rate, tempo).frames, 13715)
}
