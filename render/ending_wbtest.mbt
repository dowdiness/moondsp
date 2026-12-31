///|
test "extending a musical cut spends the fraction of a frame already rendered" {
  for hz in [1.0, 36001, 44100, 48000, 96000, 192000] {
    let rate = @meter.SampleRate(hz)
    for bpm in [60.0, 99.5, 122, 136.777, 999.999, 1000] {
      let tempo = @meter.Tempo(bpm)
      for (num, den) in [(0L, 1L), (1L, 1L), (1L, 7L), (29L, 8L), (64L, 1L)] {
        let body = @cuts.measure(@time.Rational(num, den), rate, tempo)
        for n in [0, 1, 2, 5] {
          let end_ = @time.Rational(num + n.to_int64() * den, den)
          let total = @cuts.measure(end_, rate, tempo)
          let ring = Ending::window(LetRing(Cycles(n)), body, rate, tempo)
          let next = Ending::window(KeepPlaying(Cycles(n)), body, rate, tempo)
          assert_eq(ring.span.frames, total.frames)
          assert_eq(ring.until, body.frames)
          assert_eq(next.span.frames, total.frames)
          assert_eq(next.until, total.frames)
        }
      }
    }
  }
}

///|
test "seconds and frame extensions are independent of the musical remainder" {
  let rate = @meter.SampleRate(48000)
  let tempo = @meter.Tempo(122)
  let body = @cuts.measure(@time.Rational(1L, 1L), rate, tempo)
  for
    (seconds, frames) in [
      (0.0, 0L),
      (0.49 / 48000, 0L),
      (0.5 / 48000, 1L),
      (0.25, 12000L),
    ] {
    let ring = Ending::window(LetRing(Seconds(seconds)), body, rate, tempo)
    let exact = Ending::window(LetRing(Frames(frames)), body, rate, tempo)
    assert_eq(ring.span.frames, exact.span.frames)
    assert_eq((ring.span.frames - ring.until).to_int64(), frames)
  }
}
