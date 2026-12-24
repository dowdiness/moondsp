///|
fn bench_one_cycle() -> @time.Span {
  @time.Span(@time.Rational::from_int(0), @time.Rational::from_int(1))
}

///|
fn bench_jux_base_pattern() -> Pat[ControlMap] {
  sequence([
    control(Note, 60.0),
    control(Note, 64.0),
    control(Note, 67.0),
    control(Note, 72.0),
  ])
}

///|
fn bench_jux_rev_pattern() -> Pat[ControlMap] {
  bench_jux_base_pattern().jux(fn(p) { p.rev() })
}

///|
fn bench_jux_fast_pattern() -> Pat[ControlMap] {
  bench_jux_base_pattern().jux(fn(p) {
    p.fast(try! TimeScale(@time.Rational::from_int(2)))
  })
}

///|
test "bench/jux/query" (b : @bench.T) {
  let arc = bench_one_cycle()
  let rev = bench_jux_rev_pattern()
  let fast = bench_jux_fast_pattern()
  b.bench(name="rev_4step", fn() {
    let events = try! rev.query(arc)
    b.keep(events)
  })
  b.bench(name="fast_4step", fn() {
    let events = try! fast.query(arc)
    b.keep(events)
  })
}
