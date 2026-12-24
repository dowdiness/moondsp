///|
test "bench/time/whole-cycles" (b : @bench.T) {
  let arcs = Array::makei(128, index => {
    let begin = @time.Rational((index * 13 - 512).to_int64(), 12L)
    @time.Span(begin, begin + @time.Rational(7L, 4L))
  })
  b.bench(name="whole_cycles_varied", fn() {
    for arc in arcs {
      b.keep(arc.whole_cycles())
    }
  })
}

///|
test "bench/pattern/sequence-slots" (b : @bench.T) {
  let pat = sequence(Array::makei(16, index => Pat::pure(index)))
  let width = @time.Rational(1L, 600L)
  let arcs = Array::makei(600, index => {
    let begin = @time.Rational(index.to_int64(), 300L)
    @time.Span(begin, begin + width)
  })
  b.bench(name="sequence_600_varied_arcs", fn() {
    for arc in arcs {
      b.keep(try! pat.query(arc))
    }
  })
}
