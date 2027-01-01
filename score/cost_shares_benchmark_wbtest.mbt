///|
/// Naming what is heavy in patterns that share a part at many speeds, and in a long sequence.
test "bench/cost shares" (b : @bench.T) {
  let pair = test_seq([named("a", test_play("bd")), named("b", test_play("sd"))])
  let shared = (part : PatternExpr, speeds : ArrayView[Int64]) => {
    let mut expr = part
    for speed in speeds {
      let fast = PatternExpr(Combine(Fast(expr, test_scale(speed, 1L))))
      expr = PatternExpr(Combine(Every(expr, fast, @time.CycleCount(2))))
    }
    expr
  }
  let primes = [
    2L, 3L, 5L, 7L, 11L, 13L, 17L, 19L, 23L, 29L, 31L, 37L, 41L, 43L, 47L, 53L, 59L,
    61L, 67L, 71L, 73L, 79L, 83L, 89L,
  ]
  let stack = (count : Int32) => {
    test_stack(Array::makei(count, i => named("s\{i}", test_play("bd"))))
  }
  let sequences = test_stack(Array::makei(512, i => named("q\{i}", pair)))
  let wide = Array::makei(40, i => 1L << (i.min(7) * 8))
  let long = test_seq(Array::makei(2000, i => named("\{i}", test_play("bd"))))
  for
    each in [
      ("41 speeds", shared(pair, Array::make(40, 2L))),
      ("2^24 speeds", shared(pair, primes)),
      ("2000 slots", long),
      ("2000 slots at 2^24 speeds", shared(long, primes)),
      ("64 at once at wide speeds", shared(stack(64), wide)),
      ("512 sequences at once at 2^24 speeds", shared(sequences, primes)),
      (
        "512 at once in 512 slots at 2^24 speeds",
        shared(test_seq(Array::make(512, stack(512))), primes),
      ),
    ] {
    let (name, expr) = each
    b.bench(name~, fn() { b.keep(expr.cost_shares(Work, 2.0 / 45.0)) })
  }
}
